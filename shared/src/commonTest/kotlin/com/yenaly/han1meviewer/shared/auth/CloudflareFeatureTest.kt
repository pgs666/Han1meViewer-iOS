package com.yenaly.han1meviewer.shared.auth

import com.yenaly.han1meviewer.shared.model.SessionCookie
import com.yenaly.han1meviewer.shared.session.CookieHeaderProvider
import com.yenaly.han1meviewer.shared.session.MemorySessionStore
import com.yenaly.han1meviewer.shared.util.currentEpochMillis
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class CloudflareFeatureTest {
    @Test
    fun jsonImportScopesStrictlyToClearanceAndPreservesLoginCookies() = runTest {
        val store = MemorySessionStore(
            listOf(
                SessionCookie(name = "hanime1_session", value = "app-session", domain = "hanime1.me"),
                SessionCookie(name = "XSRF-TOKEN", value = "app-xsrf", domain = "hanime1.me"),
            )
        )
        val feature = CloudflareFeature(store)
        val futureMillis = currentEpochMillis() + 3_600_000L
        val json = """
            [
              {"name":"hanime1_session","value":"webview-guest","domain":"hanime1.me","path":"/"},
              {"name":"XSRF-TOKEN","value":"webview-xsrf","domain":"hanime1.me","path":"/"},
              {"name":"cf_clearance","value":"fresh-clearance","domain":".hanime1.me","path":"/","expiresAtEpochMillis":$futureMillis,"secure":true,"httpOnly":true}
            ]
        """.trimIndent()

        val snapshot = feature.importChallengeCookiesJson(json, fallbackDomain = "hanime1.me")

        assertTrue(snapshot.hasClearance)
        assertEquals(1, snapshot.importedCookieCount)
        val cookies = store.loadCookies()
        assertEquals("app-session", cookies.single { it.name == "hanime1_session" }.value)
        assertEquals("app-xsrf", cookies.single { it.name == "XSRF-TOKEN" }.value)
        val clearance = cookies.single { it.name == "cf_clearance" }
        assertEquals("fresh-clearance", clearance.value)
        assertEquals("hanime1.me", clearance.domain)
    }

    @Test
    fun dottedClearanceImportReplacesStaleHostOnlyClearanceCookie() = runTest {
        val store = MemorySessionStore(
            listOf(
                SessionCookie(name = "cf_clearance", value = "stale-host-only", domain = "hanime1.me"),
                SessionCookie(name = "cf_clearance", value = "other-site", domain = "hanime1.com"),
            )
        )
        val feature = CloudflareFeature(store)
        val futureMillis = currentEpochMillis() + 3_600_000L
        val json = """
            [
              {"name":"cf_clearance","value":"new-dotted-clearance","domain":".hanime1.me","path":"/","expiresAtEpochMillis":$futureMillis,"secure":true,"httpOnly":true}
            ]
        """.trimIndent()

        val snapshot = feature.importChallengeCookiesJson(json, fallbackDomain = "hanime1.me")

        assertTrue(snapshot.hasClearance)
        val header = CookieHeaderProvider(store).buildCookieHeader(domain = "hanime1.me")
        assertTrue(header.orEmpty().contains("cf_clearance=new-dotted-clearance"), "header was: $header")
        assertFalse(header.orEmpty().contains("stale-host-only"), "stale clearance shadowed new cookie: $header")
        assertEquals(
            "other-site",
            store.loadCookies().single { it.domain == "hanime1.com" && it.name == "cf_clearance" }.value,
        )
    }

    @Test
    fun jsonImportPicksNewestUnexpiredClearanceAndRejectsForeignOrExpired() = runTest {
        val store = MemorySessionStore()
        val feature = CloudflareFeature(store)
        val now = currentEpochMillis()
        val expiredJson = """
            [
              {"name":"cf_clearance","value":"expired","domain":".hanime1.me","expiresAtEpochMillis":${now - 10_000L}},
              {"name":"cf_clearance","value":"foreign","domain":".other.invalid","expiresAtEpochMillis":${now + 60_000L}}
            ]
        """.trimIndent()

        val emptySnapshot = feature.importChallengeCookiesJson(expiredJson, fallbackDomain = "hanime1.me")
        assertFalse(emptySnapshot.hasClearance)
        assertEquals(0, emptySnapshot.importedCookieCount)
        assertTrue(store.loadCookies().isEmpty())

        val multipleJson = """
            [
              {"name":"cf_clearance","value":"older","domain":".hanime1.me","expiresAtEpochMillis":${now + 60_000L}},
              {"name":"cf_clearance","value":"newer","domain":"hanime1.me","expiresAtEpochMillis":${now + 360_000L}}
            ]
        """.trimIndent()

        val picked = feature.importChallengeCookiesJson(multipleJson, fallbackDomain = "hanime1.me")
        assertTrue(picked.hasClearance)
        assertEquals("newer", store.loadCookies().single { it.name == "cf_clearance" }.value)
    }

    @Test
    fun headerImportScopesStrictlyToClearance() = runTest {
        val store = MemorySessionStore(
            listOf(SessionCookie(name = "hanime1_session", value = "existing", domain = "hanime1.me"))
        )
        val feature = CloudflareFeature(store)

        val snapshot = feature.importChallengeCookieHeader(
            cookieHeader = "hanime1_session=guest; cf_clearance=header-cf",
            domain = ".hanime1.me",
        )

        assertTrue(snapshot.hasClearance)
        assertEquals(1, snapshot.importedCookieCount)
        val cookies = store.loadCookies()
        assertEquals("existing", cookies.single { it.name == "hanime1_session" }.value)
        assertEquals("header-cf", cookies.single { it.name == "cf_clearance" }.value)
        assertEquals("hanime1.me", cookies.single { it.name == "cf_clearance" }.domain)
    }
}
