package com.yenaly.han1meviewer.shared.home

import com.yenaly.han1meviewer.shared.auth.LoginSessionMarker
import com.yenaly.han1meviewer.shared.model.DomainError
import com.yenaly.han1meviewer.shared.model.DomainException
import com.yenaly.han1meviewer.shared.model.HanimeInfo
import com.yenaly.han1meviewer.shared.model.HomePage
import com.yenaly.han1meviewer.shared.model.HomeSection
import com.yenaly.han1meviewer.shared.model.PageResult
import com.yenaly.han1meviewer.shared.model.SearchParams
import com.yenaly.han1meviewer.shared.repository.HomeRepository
import com.yenaly.han1meviewer.shared.repository.SearchRepository
import com.yenaly.han1meviewer.shared.session.MemorySessionStore
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertTrue

class HomeFeatureTest {
    @Test
    fun loadHomeClearsExpiredConfirmedLoginSession() = runTest {
        val store = MemorySessionStore(listOf(LoginSessionMarker.cookie()))
        var didClearSession = false
        val feature = HomeFeature(
            repository = FakeHomeRepository(homePage(userId = null, username = null)),
            sessionStore = store,
            onSessionCleared = { didClearSession = true },
        )

        val error = assertFailsWith<DomainException> {
            feature.loadHome()
        }

        assertTrue(error.error is DomainError.Auth)
        assertTrue(store.loadCookies().isEmpty())
        assertEquals(true, didClearSession)
    }

    @Test
    fun loadHomeAllowsLoggedOutHomeWithoutConfirmedLoginSession() = runTest {
        val feature = HomeFeature(
            repository = FakeHomeRepository(homePage(userId = null, username = null)),
            sessionStore = MemorySessionStore(),
        )

        val snapshot = feature.loadHome()

        assertEquals(null, snapshot.username)
        assertEquals(0, snapshot.sectionCount)
    }

    @Test
    fun loadHomeKeepsConfirmedLoginWhenUserIsPresent() = runTest {
        val store = MemorySessionStore(listOf(LoginSessionMarker.cookie()))
        val feature = HomeFeature(
            repository = FakeHomeRepository(homePage(userId = "42", username = "Alice")),
            sessionStore = store,
        )

        val snapshot = feature.loadHome()

        assertEquals("Alice", snapshot.username)
        assertTrue(store.loadCookies().isNotEmpty())
    }

    @Test
    fun trailerTimeoutDoesNotPreventTheRestOfTheHomeFeed() = runTest {
        val feature = HomeFeature(
            repository = FakeHomeRepository(homePage(null, null).copy(sections = listOf(
                HomeSection("cosplay", "cosplay", listOf(HanimeInfo("Cosplay", "42", null, null))),
            ))),
            searchRepository = object : SearchRepository {
                override suspend fun search(params: SearchParams, page: Int): PageResult<HanimeInfo> =
                    awaitCancellation()
            },
        )

        val snapshot = feature.loadHome()
        assertEquals(1, snapshot.homeSectionCount())
        assertEquals("cosplay", snapshot.homeSectionAt(0)?.key)
    }

    @Test
    fun avSiteDoesNotRequestAnimeTrailers() = runTest {
        var requested = false
        val feature = HomeFeature(
            repository = FakeHomeRepository(homePage(null, null)),
            siteDomain = "www.javchu.com",
            searchRepository = object : SearchRepository {
                override suspend fun search(params: SearchParams, page: Int): PageResult<HanimeInfo> {
                    requested = true
                    return PageResult(emptyList(), page, hasNext = false)
                }
            },
        )

        feature.loadHome()
        assertEquals(false, requested)
    }

    private class FakeHomeRepository(
        private val homePage: HomePage,
    ) : HomeRepository {
        override suspend fun getHomePage(): HomePage = homePage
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
