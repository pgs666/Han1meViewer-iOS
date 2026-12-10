package com.yenaly.han1meviewer.shared.network

import com.yenaly.han1meviewer.shared.auth.LoginSessionMarker
import com.yenaly.han1meviewer.shared.auth.WebLoginFeature
import com.yenaly.han1meviewer.shared.model.DomainException
import com.yenaly.han1meviewer.shared.model.SessionCookie
import com.yenaly.han1meviewer.shared.repository.KtorFollowingRepository
import com.yenaly.han1meviewer.shared.repository.KtorVideoRepository
import com.yenaly.han1meviewer.shared.repository.KtorHomeRepository
import com.yenaly.han1meviewer.shared.session.CookieHeaderProvider
import com.yenaly.han1meviewer.shared.session.KtorCookieBridge
import com.yenaly.han1meviewer.shared.session.MemorySessionStore
import com.yenaly.han1meviewer.shared.test.runTest
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.client.request.get
import io.ktor.client.request.header
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpStatusCode
import io.ktor.http.headersOf
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class SiteCookieFallbackTest {
    private val primary = "hanime1.me"
    private val backup = "hanime1.com"

    @Test
    fun guestFallbackIsAnonymousAndPersistsOnlyCookiesOwnedByTheRespondingHost() = runTest {
        val store = MemorySessionStore(listOf(
            SessionCookie("session", "primary", primary),
            SessionCookie("session", "mirror", backup),
            LoginSessionMarker.cookie(backup),
        ))
        val bridge = KtorCookieBridge(store)
        val requests = mutableListOf<Pair<String, String?>>()
        val engine = MockEngine { request ->
            requests += request.url.host to request.headers[HttpHeaders.Cookie]
            if (request.url.host == primary) {
                respond("blocked", HttpStatusCode.ServiceUnavailable, headersOf(HttpHeaders.SetCookie, "challenge=origin"))
            } else {
                respond(
                    """<a id="user-modal-trigger" href="/user/999"></a><input name="_token" value="foreign">""",
                    headers = headersOf(HttpHeaders.SetCookie, listOf(
                        "guest=local; Secure", "session=foreign; Domain=$primary",
                        "broad=forbidden; Domain=com", "${LoginSessionMarker.cookieName}=false",
                    )),
                )
            }
        }
        val client = createHan1meHttpClient(bridge::saveResponseCookies, engine)
        val page = KtorHomeRepository(store, "https://$primary/site/home", client).getHomePage()

        assertEquals(listOf(primary to "user_lang=zht; session=primary", backup to null), requests)
        assertNull(page.userId)
        assertNull(page.csrfToken)
        assertEquals(primary, store.loadCookies().single { it.name == "challenge" }.domain)
        assertEquals(SessionCookie("guest", "local", backup, path = "/site", secure = true),
            store.loadCookies().single { it.name == "guest" })
        assertFalse(store.loadCookies().any { it.value == "foreign" || it.name == "broad" })
        assertTrue(LoginSessionMarker.cookie(backup) in store.loadCookies())
        assertFalse(CookieHeaderProvider(store).buildCookieHeader("sub.$backup", "/site/home").orEmpty().contains("guest="))
        client.close()
    }

    @Test
    fun mirrorRedirectCannotReplayThePrimarySession() = runTest {
        val store = MemorySessionStore(listOf(SessionCookie("session", "primary", primary)))
        val cookiesByHost = mutableListOf<Pair<String, String?>>()
        val engine = MockEngine { request ->
            cookiesByHost += request.url.host to request.headers[HttpHeaders.Cookie]
            when {
                request.url.host == primary -> respond("blocked", HttpStatusCode.ServiceUnavailable)
                request.url.encodedPath != "/home" -> respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "/home"))
                else -> respond("home")
            }
        }
        val client = createHan1meHttpClient(engine = engine)
        assertFailsWith<DomainException> { KtorHomeRepository(store, client = client).getHomePage() }
        assertEquals(listOf(primary to "user_lang=zht; session=primary", backup to null), cookiesByHost)
        client.close()
    }

    @Test
    fun loginVerificationStaysOnOriginEvenBeforeConfirmation() = runTest {
        val store = MemorySessionStore()
        val hosts = mutableListOf<String>()
        val engine = MockEngine { request ->
            hosts += request.url.host
            if (request.url.host == primary) respond("blocked", HttpStatusCode.ServiceUnavailable)
            else respond("""<a id="user-modal-trigger" href="/user/999"></a>""")
        }
        val client = createHan1meHttpClient(engine = engine)
        val login = WebLoginFeature(store, KtorHomeRepository(store, client = client))
        assertFailsWith<DomainException> { login.importConfirmedLoginCookieHeader("session=imported", primary) }
        assertEquals(listOf(primary), hosts)
        assertFalse(LoginSessionMarker.cookie(primary) in store.loadCookies())
        assertTrue(store.loadCookies().any { it.name == "session" && it.value == "imported" })
        client.close()
    }

    @Test
    fun confirmedSessionAndExplicitCredentialHeadersPinPublicReads() = runTest {
        val store = MemorySessionStore(listOf(LoginSessionMarker.cookie(primary), SessionCookie("session", "local", primary)))
        val hosts = mutableListOf<String>()
        val engine = MockEngine { request ->
            hosts += request.url.host
            assertFalse(request.headers[HttpHeaders.Cookie].orEmpty().contains(LoginSessionMarker.cookieName))
            respond("blocked", HttpStatusCode.ServiceUnavailable)
        }
        val client = createHan1meHttpClient(engine = engine)
        assertFailsWith<DomainException> { KtorHomeRepository(store, client = client).getHomePage() }
        for (name in listOf(HttpHeaders.Cookie, HttpHeaders.Authorization, "X-CSRF-TOKEN")) {
            assertFailsWith<DomainException> { client.get("https://$primary/") { header(name, "explicit") } }
        }
        assertEquals(List(4) { primary }, hosts)
        client.close()
    }

    @Test
    fun accountReadsAndMutationTokenRefreshStayOnOriginWithoutLoginMarker() = runTest {
        val store = MemorySessionStore(listOf(SessionCookie("like_cookie", "local", primary, path = "/like")))
        val paths = mutableListOf<String>()
        val engine = MockEngine { request ->
            assertEquals(primary, request.url.host)
            paths += request.url.encodedPath
            if (request.url.encodedPath == "/like") {
                assertTrue(request.headers[HttpHeaders.Cookie].orEmpty().contains("like_cookie=local"))
                respond("expired", HttpStatusCode(419, "Page expired"))
            } else {
                assertFalse(request.headers[HttpHeaders.Cookie].orEmpty().contains("like_cookie="))
                respond("blocked", HttpStatusCode.ServiceUnavailable)
            }
        }
        val client = createHan1meHttpClient(engine = engine)
        assertFailsWith<DomainException> { KtorFollowingRepository(store, client = client).getSubscriptions(1) }
        assertFailsWith<DomainException> {
            KtorVideoRepository(store, client = client).setFavorite("123", "1", "old", true)
        }
        assertEquals(listOf("/subscriptions", "/like", "/watch"), paths)
        client.close()
    }

    @Test
    fun redirectCannotForwardCredentialsToAnotherOrigin() = runTest {
        val hosts = mutableListOf<String>()
        val engine = MockEngine { request ->
            hosts += request.url.host
            if (request.url.host == primary) {
                respond("", HttpStatusCode.Found, headersOf(HttpHeaders.Location, "https://$backup/path"))
            } else respond("redirected")
        }
        val client = createHan1meHttpClient(engine = engine)
        assertFailsWith<DomainException> {
            client.get("https://$primary/") { header(HttpHeaders.Cookie, "session=local") }
        }
        assertEquals(listOf(primary), hosts)
        client.close()
    }
}
