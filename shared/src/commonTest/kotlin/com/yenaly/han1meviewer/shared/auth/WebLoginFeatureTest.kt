package com.yenaly.han1meviewer.shared.auth

import com.yenaly.han1meviewer.shared.model.DomainError
import com.yenaly.han1meviewer.shared.model.DomainException
import com.yenaly.han1meviewer.shared.model.HomePage
import com.yenaly.han1meviewer.shared.model.SessionCookie
import com.yenaly.han1meviewer.shared.repository.HomeRepository
import com.yenaly.han1meviewer.shared.session.MemorySessionStore
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue

class WebLoginFeatureTest {
    @Test
    fun importsCookieHeaderIntoSessionStore() = runTest {
        val store = MemorySessionStore()
        val feature = WebLoginFeature(store, FakeHomeRepository.loggedIn())

        val snapshot = feature.importCookieHeader(
            cookieHeader = "XSRF-TOKEN=token; hanime1_session=session-value; cf_clearance=clearance",
            domain = "hanime1.me",
        )

        val cookies = store.loadCookies()
        assertEquals(true, snapshot.isLoggedIn)
        assertEquals(3, cookies.size)
        assertTrue(cookies.any { it.name == "hanime1_session" && it.value == "session-value" })
    }

    @Test
    fun reportsCurrentLoginSession() = runTest {
        val store = MemorySessionStore()
        val feature = WebLoginFeature(store, FakeHomeRepository.loggedIn())

        assertEquals(false, feature.currentSessionSnapshot().isLoggedIn)

        feature.importConfirmedLoginCookieHeader(
            cookieHeader = "hanime1_session=session-value",
            domain = "hanime1.me",
        )

        assertEquals(true, feature.currentSessionSnapshot().isLoggedIn)
    }

    @Test
    fun logoutClearsCurrentLoginSession() = runTest {
        val store = MemorySessionStore()
        val feature = WebLoginFeature(store, FakeHomeRepository.loggedIn())

        feature.importConfirmedLoginCookieHeader(
            cookieHeader = "hanime1_session=session-value",
            domain = "hanime1.me",
        )

        val snapshot = feature.logout()

        assertEquals(false, snapshot.isLoggedIn)
        assertEquals(false, feature.currentSessionSnapshot().isLoggedIn)
        assertTrue(store.loadCookies().isEmpty())
    }

    @Test
    fun importCookieHeaderRejectsInvalidSession() = runTest {
        val store = MemorySessionStore()
        val feature = WebLoginFeature(store, FakeHomeRepository.loggedOut())

        var threw = false
        try {
            feature.importCookieHeader(
                cookieHeader = "hanime1_session=anonymous-session",
                domain = "hanime1.me",
            )
        } catch (_: Exception) {
            threw = true
        }
        assertTrue(threw)
        // Cookies are preserved even on failed import; caller decides cleanup.
        assertTrue(store.loadCookies().isNotEmpty())
    }

    @Test
    fun confirmedImportDoesNotMarkLoggedInWhenHomeVerificationFails() = runTest {
        val store = MemorySessionStore()
        val feature = WebLoginFeature(store, FakeHomeRepository.loggedOut())

        val snapshot = feature.importConfirmedLoginCookieHeader(
            cookieHeader = "hanime1_session=session-value",
            domain = "hanime1.me",
        )

        assertEquals(false, snapshot.isLoggedIn)
        assertTrue(store.loadCookies().isEmpty())
    }

    @Test
    fun currentSessionClearsExpiredConfirmedMarker() = runTest {
        val store = MemorySessionStore()
        val repository = FakeHomeRepository.loggedIn()
        val feature = WebLoginFeature(store, repository)

        feature.importConfirmedLoginCookieHeader(
            cookieHeader = "hanime1_session=session-value",
            domain = "hanime1.me",
        )
        repository.homePage = homePage(userId = null, username = null)

        assertEquals(false, feature.currentSessionSnapshot().isLoggedIn)
        assertTrue(store.loadCookies().isEmpty())
    }

    @Test
    fun currentSessionKeepsCookiesAndRethrowsWhenVerificationHasTransientError() = runTest {
        val store = MemorySessionStore()
        val repository = FakeHomeRepository.loggedIn()
        val feature = WebLoginFeature(store, repository)

        feature.importConfirmedLoginCookieHeader(
            cookieHeader = "hanime1_session=session-value",
            domain = "hanime1.me",
        )
        repository.error = RuntimeException("timeout")

        assertFailsWith<RuntimeException> { feature.currentSessionSnapshot() }
        assertTrue(store.loadCookies().isNotEmpty())
    }

    @Test
    fun currentSessionRethrowsCloudflareBlockedAndPreservesCookies() = runTest {
        val store = MemorySessionStore()
        val repository = FakeHomeRepository.loggedIn()
        val feature = WebLoginFeature(store, repository)

        feature.importConfirmedLoginCookieHeader(
            cookieHeader = "hanime1_session=session-value",
            domain = "hanime1.me",
        )
        repository.error = DomainException(DomainError.CloudflareBlocked("blocked"))

        val error = assertFailsWith<DomainException> { feature.currentSessionSnapshot() }
        assertTrue(error.error is DomainError.CloudflareBlocked)
        assertTrue(store.loadCookies().isNotEmpty())
    }

    @Test
    fun currentSessionClearsCookiesOnAuthFailure() = runTest {
        val store = MemorySessionStore()
        val repository = FakeHomeRepository.loggedIn()
        val feature = WebLoginFeature(store, repository)

        feature.importConfirmedLoginCookieHeader(
            cookieHeader = "hanime1_session=session-value",
            domain = "hanime1.me",
        )
        repository.error = DomainException(DomainError.Auth("expired"))

        assertEquals(false, feature.currentSessionSnapshot().isLoggedIn)
        assertTrue(store.loadCookies().isEmpty())
    }


    @Test
    fun confirmedImportReplacesOldLoginCookiesAndPreservesCloudflareCookie() = runTest {
        val store = MemorySessionStore(
            listOf(
                SessionCookie(name = "hanime1_session", value = "old", domain = "hanime1.me"),
                SessionCookie(name = "XSRF-TOKEN", value = "old-token", domain = "hanime1.me"),
                SessionCookie(name = "cf_clearance", value = "cf", domain = "hanime1.me"),
            )
        )
        val feature = WebLoginFeature(store, FakeHomeRepository.loggedIn())

        feature.importConfirmedLoginCookieHeader(
            cookieHeader = "hanime1_session=new-session; XSRF-TOKEN=new-token",
            domain = "hanime1.me",
        )

        val cookies = store.loadCookies()
        assertTrue(cookies.any { it.name == "cf_clearance" && it.value == "cf" })
        assertTrue(cookies.any { it.name == "hanime1_session" && it.value == "new-session" })
        assertTrue(cookies.any { it.name == "XSRF-TOKEN" && it.value == "new-token" })
        assertTrue(cookies.none { it.value == "old" || it.value == "old-token" })
    }

    @Test
    fun confirmedImportReplacesStaleHostOnlyClearanceWithNormalizedFreshClearance() = runTest {
        val store = MemorySessionStore(
            listOf(
                SessionCookie(name = "cf_clearance", value = "stale-host-cf", domain = "hanime1.me"),
            )
        )
        val feature = WebLoginFeature(store, FakeHomeRepository.loggedIn())

        feature.importConfirmedLoginCookiesJson(
            cookieJson = """
                [
                  {"name":"hanime1_session","value":"new-session","domain":".hanime1.me","path":"/"},
                  {"name":"cf_clearance","value":"fresh-dotted-cf","domain":".hanime1.me","path":"/"}
                ]
            """.trimIndent(),
            fallbackDomain = "hanime1.me",
        )

        val clearances = store.loadCookies().filter { it.name == "cf_clearance" }
        assertEquals(1, clearances.size)
        assertEquals("fresh-dotted-cf", clearances.single().value)
        assertEquals("hanime1.me", clearances.single().domain)
    }

    @Test
    fun loginStateIsIsolatedByMirrorDomain() = runTest {
        val store = MemorySessionStore(
            listOf(
                SessionCookie(name = "hanime1_session", value = "dot-com-session", domain = "hanime1.com"),
                LoginSessionMarker.cookie("hanime1.com"),
            )
        )
        val dotMeFeature = WebLoginFeature(
            sessionStore = store,
            homeRepository = FakeHomeRepository.loggedIn(),
            siteDomain = "hanime1.me",
        )

        assertEquals(false, dotMeFeature.currentSessionSnapshot().isLoggedIn)
    }

    @Test
    fun loginAndLogoutOnlyChangeCurrentMirrorCookies() = runTest {
        val store = MemorySessionStore(
            listOf(
                SessionCookie(name = "hanime1_session", value = "dot-com-session", domain = "hanime1.com"),
                LoginSessionMarker.cookie("hanime1.com"),
                SessionCookie(name = "cf_clearance", value = "dot-com-clearance", domain = "hanime1.com"),
            )
        )
        val dotMeFeature = WebLoginFeature(
            sessionStore = store,
            homeRepository = FakeHomeRepository.loggedIn(),
            siteDomain = "hanime1.me",
        )

        dotMeFeature.importConfirmedLoginCookieHeader(
            cookieHeader = "hanime1_session=dot-me-session",
            domain = "hanime1.me",
        )
        dotMeFeature.logout()

        val cookies = store.loadCookies()
        assertTrue(cookies.any { it.value == "dot-com-session" })
        assertTrue(cookies.any { it.value == "dot-com-clearance" })
        assertTrue(cookies.any { it == LoginSessionMarker.cookie("hanime1.com") })
        assertTrue(cookies.none { it.domain == "hanime1.me" && it.name != "cf_clearance" })
    }

    private class FakeHomeRepository(
        var homePage: HomePage,
    ) : HomeRepository {
        var error: Exception? = null

        override suspend fun getHomePage(requireSession: Boolean): HomePage {
            error?.let { throw it }
            return homePage
        }

        companion object {
            fun loggedIn(): FakeHomeRepository = FakeHomeRepository(homePage(userId = "123", username = "pgs"))

            fun loggedOut(): FakeHomeRepository = FakeHomeRepository(homePage(userId = null, username = null))
        }
    }

    private companion object {
        fun homePage(userId: String?, username: String?): HomePage {
            return HomePage(
                csrfToken = null,
                avatarUrl = null,
                username = username,
                banner = null,
                sections = emptyList(),
                userId = userId,
            )
        }
    }
}
