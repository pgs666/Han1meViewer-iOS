package com.yenaly.han1meviewer.shared.network

import com.yenaly.han1meviewer.shared.model.DomainError
import com.yenaly.han1meviewer.shared.model.DomainException
import com.yenaly.han1meviewer.shared.repository.HanimeNetworkDefaults
import io.ktor.client.HttpClient
import io.ktor.client.engine.HttpClientEngine
import io.ktor.client.HttpClientConfig
import io.ktor.client.plugins.HttpRequestRetry
import io.ktor.http.HttpMethod
import io.ktor.client.plugins.HttpResponseValidator
import io.ktor.client.plugins.HttpTimeout
import io.ktor.client.plugins.contentnegotiation.ContentNegotiation
import io.ktor.client.plugins.logging.LogLevel
import io.ktor.client.plugins.logging.Logging
import io.ktor.client.statement.bodyAsText
import io.ktor.client.plugins.api.createClientPlugin
import io.ktor.client.plugins.api.SendingRequest
import io.ktor.client.request.HttpRequestBuilder
import io.ktor.http.Url
import io.ktor.util.AttributeKey
import kotlinx.coroutines.CancellationException
import io.ktor.http.Headers
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpStatusCode
import io.ktor.serialization.kotlinx.json.json
import kotlinx.serialization.json.Json

internal val ConfirmedLogin = AttributeKey<Boolean>("ConfirmedLogin")
internal val AllowAnonymousFallback = AttributeKey<Boolean>("AllowAnonymousFallback")
internal val CookiesSavedByClient = AttributeKey<Unit>("CookiesSavedByClient")
internal val AnonymousMirror = AttributeKey<Unit>("AnonymousMirror")
private val RequestOrigin = AttributeKey<Url>("SiteRequestOrigin")

private val SiteOriginGuard = createClientPlugin("SiteOriginGuard") {
    onRequest { request, _ ->
        request.attributes.put(RequestOrigin, request.url.build())
        request.attributes.put(AllowAnonymousFallback, request.canUseAnonymousFallback())
    }
    onResponse { response ->
        // Ktor resolves a retry's redirects against the original request builder, which
        // can replay the primary session on a path supplied by an anonymous mirror.
        if (response.call.request.attributes.contains(AnonymousMirror) &&
            response.status.value in 300..399 && response.headers.contains(HttpHeaders.Location)
        ) {
            throw DomainException(DomainError.Network("Backup site redirected this request."))
        }
    }
    on(SendingRequest) { request, _ ->
        val expected = request.attributes[RequestOrigin]
        val actual = request.url.build()
        if (expected.host != actual.host || expected.protocol != actual.protocol || expected.port != actual.port) {
            throw DomainException(DomainError.Network("Cross-origin redirect blocked."))
        }
    }
}

private fun HttpRequestBuilder.canUseAnonymousFallback(): Boolean {
    if (method != HttpMethod.Get && method != HttpMethod.Head) return false
    if (url.host !in HanimeNetworkDefaults.ANIME_BACKUP_HOSTNAMES) return false
    if (headers.contains(HttpHeaders.Authorization) || headers.contains("X-CSRF-TOKEN") ||
        headers.contains("X-XSRF-TOKEN") || url.user != null || url.password != null
    ) return false
    return attributes.getOrNull(AllowAnonymousFallback) ?: !headers.contains(HttpHeaders.Cookie)
}

internal fun createHan1meHttpClient(
    saveCookies: (suspend (io.ktor.client.statement.HttpResponse) -> Unit)? = null,
    engine: HttpClientEngine? = null,
): HttpClient {
    val config: HttpClientConfig<*>.() -> Unit = {
        install(ContentNegotiation) {
            json(
                Json {
                    ignoreUnknownKeys = true
                    explicitNulls = false
                }
            )
        }
        install(SiteOriginGuard)
        if (saveCookies != null) {
            install(createClientPlugin("SiteResponseCookies") {
                onResponse { response -> saveCookies(response) }
            })
        }
        install(HttpTimeout) {
            requestTimeoutMillis = 30_000
            connectTimeoutMillis = 15_000
            socketTimeoutMillis = 30_000
        }
        install(HttpRequestRetry) {
            // Read-only GET/HEAD requests fall back across the backup
            // domains (matching Android HANIME_URL) when the primary is
            // Cloudflare-blocked or unreachable. POST mutations are never
            // rotated cross-domain — CSRF token / session cookies are bound
            // to the domain the page was loaded from.
            retryIf(maxRetries = HanimeNetworkDefaults.ANIME_BACKUP_HOSTNAMES.size - 1) { request, response ->
                request.attributes.getOrNull(AllowAnonymousFallback) == true &&
                    (response.status.value >= 500 || response.status == HttpStatusCode.Forbidden)
            }
            retryOnExceptionIf(maxRetries = HanimeNetworkDefaults.ANIME_BACKUP_HOSTNAMES.size - 1) { request, cause ->
                if (!request.canUseAnonymousFallback() || cause is CancellationException) return@retryOnExceptionIf false
                when (cause) {
                    is DomainException -> cause.error is DomainError.CloudflareBlocked ||
                        cause.error is DomainError.IpBlocked
                    else -> true // transient IO / connection failures
                }
            }
            modifyRequest { request ->
                val backups = HanimeNetworkDefaults.ANIME_BACKUP_HOSTNAMES.filter { it != request.url.host }
                val nextHost = backups.getOrNull(retryCount - 1) ?: return@modifyRequest
                request.url.host = nextHost
                request.headers.remove(HttpHeaders.Cookie)
                request.attributes.put(RequestOrigin, request.url.build())
                request.attributes.put(AnonymousMirror, Unit)
            }
            exponentialDelay()
        }
        install(Logging) {
            level = LogLevel.NONE
        }
        HttpResponseValidator {
            validateResponse { response ->
                when (response.status) {
                    HttpStatusCode.Forbidden -> {
                        val bodyText = runCatching { response.bodyAsText() }.getOrDefault("")
                        if (bodyText.hasCloudflareIpBlockBody()) {
                            throw DomainException(
                                DomainError.IpBlocked(
                                    "Cloudflare has blocked this network address. Change networks or use another site domain."
                                )
                            )
                        }
                        if (response.headers.hasCloudflareMitigationHeader() || bodyText.hasCloudflareChallengeBody()) {
                            throw DomainException(
                                DomainError.CloudflareBlocked(
                                    "Cloudflare blocked this request. Open the site in the login browser and try again."
                                )
                            )
                        }
                        throw DomainException(
                            DomainError.Network("Access denied. This may be an IP or region block.", response.status.value)
                        )
                    }
                    HttpStatusCode.ServiceUnavailable -> {
                        if (response.headers.hasCloudflareMitigationHeader() ||
                            runCatching { response.bodyAsText() }.getOrDefault("").hasCloudflareChallengeBody()
                        ) {
                            throw DomainException(
                                DomainError.CloudflareBlocked(
                                    "Cloudflare blocked this request. Open the site in the login browser and try again."
                                )
                            )
                        }
                        throw DomainException(
                            DomainError.Network("Server error. Please try again later.", response.status.value)
                        )
                    }
                    HttpStatusCode.Unauthorized -> {
                        if (response.call.request.attributes.contains(AnonymousMirror)) {
                            throw DomainException(DomainError.Network("Backup site requires login.", response.status.value))
                        }
                        throw DomainException(DomainError.Auth("Login session expired. Please sign in again."))
                    }
                    HttpStatusCode.NotFound -> {
                        if (!response.call.request.attributes.contains(AnonymousMirror) &&
                            response.call.request.attributes.getOrNull(ConfirmedLogin) == false
                        ) {
                            throw DomainException(DomainError.Auth("Not logged in. Please sign in first."))
                        }
                        throw DomainException(
                            DomainError.Network("Requested content was not found.", response.status.value)
                        )
                    }
                    HttpStatusCode.TooManyRequests -> throw DomainException(
                        DomainError.Network("Too many requests. Please try again later.", response.status.value)
                    )
                    else -> {
                        if (response.status.value >= 500) {
                            throw DomainException(
                                DomainError.Network("Server error. Please try again later.", response.status.value)
                            )
                        }
                    }
                }
            }
        }
    }
    val client = if (engine != null) HttpClient(engine, config) else HttpClient(config)
    if (saveCookies != null) client.attributes.put(CookiesSavedByClient, Unit)
    return client
}

internal fun Headers.setCookieHeaders(): List<String> = getAll(HttpHeaders.SetCookie).orEmpty()

internal fun String.hasCloudflareIpBlockBody(): Boolean {
    return contains("data-translate=\"block_headline\"", ignoreCase = true) ||
        contains("Sorry, you have been blocked", ignoreCase = true) ||
        (contains("Attention Required!", ignoreCase = true) &&
            contains("Cloudflare Ray ID", ignoreCase = true))
}

internal fun String.hasCloudflareChallengeBody(): Boolean {
    return contains("cf-browser-verification", ignoreCase = true) ||
        contains("cf-challenge", ignoreCase = true) ||
        contains("challenge-platform", ignoreCase = true) ||
        contains("cf_chl_opt", ignoreCase = true) ||
        contains("/cdn-cgi/challenge-platform/", ignoreCase = true)
}

private fun Headers.hasCloudflareMitigationHeader(): Boolean {
    val value = this["cf-mitigated"] ?: return false
    return value.equals("challenge", ignoreCase = true) ||
        value.equals("true", ignoreCase = true)
}
