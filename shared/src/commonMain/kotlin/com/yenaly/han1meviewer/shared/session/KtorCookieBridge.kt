package com.yenaly.han1meviewer.shared.session

import com.yenaly.han1meviewer.shared.auth.LoginSessionMarker.hasConfirmedLogin
import com.yenaly.han1meviewer.shared.auth.LoginSessionMarker
import com.yenaly.han1meviewer.shared.network.AllowAnonymousFallback
import com.yenaly.han1meviewer.shared.network.ConfirmedLogin
import com.yenaly.han1meviewer.shared.network.CookiesSavedByClient
import com.yenaly.han1meviewer.shared.network.setCookieHeaders
import io.ktor.client.request.HttpRequestBuilder
import io.ktor.client.request.header
import io.ktor.client.statement.HttpResponse
import io.ktor.http.HttpHeaders

internal class KtorCookieBridge(
    private val sessionStore: SessionStore,
    private val videoLanguageProvider: () -> String = { "zht" },
) {
    private val cookieHeaderProvider = CookieHeaderProvider(sessionStore)

    suspend fun applyStoredCookies(builder: HttpRequestBuilder, requireSession: Boolean = false) {
        val url = builder.url.build()
        val cookies = sessionStore.loadCookies()
        val confirmed = cookies.hasConfirmedLogin(url.host)
        builder.attributes.put(ConfirmedLogin, confirmed)
        builder.attributes.put(AllowAnonymousFallback, !requireSession && !confirmed)
        cookieHeaderProvider.buildCookieHeader(
            cookies, url.host, url.encodedPath, url.protocol.name == "https", videoLanguageProvider(),
        )?.let { builder.header(HttpHeaders.Cookie, it) }
    }

    suspend fun saveResponseCookies(response: HttpResponse) {
        val url = response.call.request.url
        val cookies = SetCookieParser.parseAll(
            headers = response.headers.setCookieHeaders(),
            fallbackDomain = url.host,
            defaultPath = url.encodedPath.substringBeforeLast('/').ifEmpty { "/" },
        ).filter { cookie ->
            // Each site owns its own session, even on custom mirrors with sibling subdomains.
            cookie.domain.removePrefix(".").equals(url.host, ignoreCase = true) &&
                cookie.name != LoginSessionMarker.cookieName && (!cookie.secure || url.protocol.name == "https")
        }.map { it.copy(domain = url.host) }
        cookieHeaderProvider.saveResponseCookies(cookies)
    }

    // Injected clients may not have the shared client's synchronous response hook.
    suspend fun saveUnobservedCookies(response: HttpResponse) {
        if (!response.call.client.attributes.contains(CookiesSavedByClient)) saveResponseCookies(response)
    }
}
