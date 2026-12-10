package com.yenaly.han1meviewer.shared.auth

import com.yenaly.han1meviewer.shared.model.SessionCookie
import com.yenaly.han1meviewer.shared.session.SessionStore
import com.yenaly.han1meviewer.shared.session.matchesDomain
import com.yenaly.han1meviewer.shared.util.currentEpochMillis
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

class CloudflareFeature(
    private val sessionStore: SessionStore,
) {
    @Throws(Exception::class)
    suspend fun importChallengeCookieHeader(cookieHeader: String, domain: String): CloudflareChallengeSnapshot {
        val normalizedDomain = domain.normalizedHost()
        val clearance = parseCookieHeader(cookieHeader, normalizedDomain)
            .let { selectClearanceCookies(it, normalizedDomain) }
        return persistClearanceCookies(clearance, normalizedDomain)
    }

    @Throws(Exception::class)
    suspend fun importChallengeCookiesJson(cookieJson: String, fallbackDomain: String): CloudflareChallengeSnapshot {
        val normalizedDomain = fallbackDomain.normalizedHost()
        val clearance = Json.decodeFromString<List<WebCookiePayload>>(cookieJson)
            .mapNotNull { it.toSessionCookie(normalizedDomain) }
            .let { selectClearanceCookies(it, normalizedDomain) }
        return persistClearanceCookies(clearance, normalizedDomain)
    }

    private suspend fun persistClearanceCookies(
        clearanceCookies: List<SessionCookie>,
        normalizedDomain: String,
    ): CloudflareChallengeSnapshot {
        if (clearanceCookies.isEmpty() || normalizedDomain.isEmpty()) {
            return CloudflareChallengeSnapshot(
                hasClearance = false,
                importedCookieCount = 0,
            )
        }
        // Clear any prior cf_clearance for this host (whether stored as ".host" or "host")
        // so an older host-only cookie cannot shadow the freshly imported clearance cookie.
        sessionStore.clearCookiesByName(normalizedDomain, CLOUDFLARE_CLEARANCE_COOKIE)
        sessionStore.saveCookies(clearanceCookies)

        return CloudflareChallengeSnapshot(
            hasClearance = true,
            importedCookieCount = clearanceCookies.size,
        )
    }

    private fun selectClearanceCookies(
        cookies: List<SessionCookie>,
        normalizedDomain: String,
    ): List<SessionCookie> {
        if (normalizedDomain.isEmpty()) return emptyList()
        val now = currentEpochMillis()
        val newest = cookies
            .filter { cookie ->
                cookie.name == CLOUDFLARE_CLEARANCE_COOKIE &&
                    cookie.value.isNotBlank() &&
                    cookie.matchesDomain(normalizedDomain) &&
                    (cookie.expiresAtEpochMillis == null || cookie.expiresAtEpochMillis > now)
            }
            .maxByOrNull { it.expiresAtEpochMillis ?: Long.MAX_VALUE }
            ?: return emptyList()
        return listOf(
            newest.copy(
                domain = normalizedDomain,
                path = newest.path.ifBlank { "/" },
            )
        )
    }

    private fun parseCookieHeader(cookieHeader: String, domain: String): List<SessionCookie> {
        return cookieHeader.split(";")
            .mapNotNull { rawCookie ->
                val parts = rawCookie.trim().split("=", limit = 2)
                val name = parts.getOrNull(0)?.trim().orEmpty()
                val value = parts.getOrNull(1)?.trim().orEmpty()
                if (name.isBlank() || value.isBlank()) {
                    null
                } else {
                    SessionCookie(
                        name = name,
                        value = value,
                        domain = domain,
                        secure = true,
                    )
                }
            }
    }

    private fun String.normalizedHost(): String = trim().removePrefix(".").lowercase()

    private companion object {
        const val CLOUDFLARE_CLEARANCE_COOKIE = "cf_clearance"
    }
}

@Serializable
data class CloudflareChallengeSnapshot(
    val hasClearance: Boolean,
    val importedCookieCount: Int,
)
