package com.yenaly.han1meviewer.shared.session

import com.yenaly.han1meviewer.shared.db.DatabaseDriverFactory
import com.yenaly.han1meviewer.shared.db.createDatabase
import com.yenaly.han1meviewer.shared.model.SessionCookie
import com.yenaly.han1meviewer.shared.test.runTest
import kotlin.test.Test
import kotlin.test.assertTrue

class SqlDelightSessionStoreTest {
    @Test
    fun clearingLoginCookiesOnlyAffectsRequestedDomain() = runTest {
        val store = SqlDelightSessionStore(createDatabase(DatabaseDriverFactory()))
        store.saveCookies(
            listOf(
                SessionCookie(name = "hanime1_session", value = "dot-me", domain = ".hanime1.me"),
                SessionCookie(name = "cf_clearance", value = "dot-me-cf", domain = "hanime1.me"),
                SessionCookie(name = "hanime1_session", value = "dot-com", domain = "hanime1.com"),
                SessionCookie(name = "han1me_ios_web_login_confirmed", value = "true", domain = "hanime1.com"),
            )
        )

        store.clearLoginCookies("hanime1.me")

        val cookies = store.loadCookies()
        assertTrue(cookies.none { it.value == "dot-me" })
        assertTrue(cookies.any { it.value == "dot-me-cf" })
        assertTrue(cookies.any { it.value == "dot-com" })
        assertTrue(cookies.any { it.domain == "hanime1.com" && it.name == "han1me_ios_web_login_confirmed" })
    }

    @Test
    fun clearingCookiesByNameRemovesBothHostAndDottedEntriesForTargetDomainOnly() = runTest {
        val store = SqlDelightSessionStore(createDatabase(DatabaseDriverFactory()))
        store.saveCookies(
            listOf(
                SessionCookie(name = "cf_clearance", value = "host-me", domain = "hanime1.me"),
                SessionCookie(name = "cf_clearance", value = "dotted-me", domain = ".hanime1.me"),
                SessionCookie(name = "hanime1_session", value = "session-me", domain = "hanime1.me"),
                SessionCookie(name = "cf_clearance", value = "host-com", domain = "hanime1.com"),
            )
        )

        store.clearCookiesByName("hanime1.me", "cf_clearance")

        val cookies = store.loadCookies()
        assertTrue(cookies.none { it.name == "cf_clearance" && it.matchesDomain("hanime1.me") })
        assertTrue(cookies.any { it.value == "session-me" })
        assertTrue(cookies.any { it.value == "host-com" })
    }

    @Test
    fun inMemoryCacheReflectsSavesUpdatesAndExpiry() = runTest {
        val store = SqlDelightSessionStore(createDatabase(DatabaseDriverFactory()))
        store.saveCookies(
            listOf(
                SessionCookie(name = "a", value = "1", domain = "hanime1.me"),
                SessionCookie(name = "expired", value = "old", domain = "hanime1.me", expiresAtEpochMillis = 1L),
            )
        )

        val firstLoad = store.loadCookies()
        assertTrue(firstLoad.any { it.name == "a" && it.value == "1" })
        assertTrue(firstLoad.none { it.name == "expired" })

        // Saving identical cookie is a no-op; updating value refreshes cache.
        store.saveCookies(listOf(SessionCookie(name = "a", value = "1", domain = "hanime1.me")))
        store.saveCookies(listOf(SessionCookie(name = "a", value = "2", domain = "hanime1.me")))
        val secondLoad = store.loadCookies()
        assertTrue(secondLoad.single { it.name == "a" }.value == "2")

        // Batch containing duplicate keys follows last-wins semantics even when final entry equals cached value.
        store.saveCookies(
            listOf(
                SessionCookie(name = "a", value = "intermediate", domain = "hanime1.me"),
                SessionCookie(name = "a", value = "2", domain = "hanime1.me"),
            )
        )
        val thirdLoad = store.loadCookies()
        assertTrue(thirdLoad.single { it.name == "a" }.value == "2")

        store.clear()
        assertTrue(store.loadCookies().isEmpty())
    }
}
