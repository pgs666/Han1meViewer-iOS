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
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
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
    fun loadHomeReturnsPrimarySectionsWithoutRequestingTrailers() = runTest {
        val feature = HomeFeature(
            repository = FakeHomeRepository(homePage(null, null).copy(sections = listOf(
                HomeSection("cosplay", "cosplay", listOf(HanimeInfo("Cosplay", "42", null, null))),
            ))),
            searchRepository = trailerSearch { throw AssertionError("Unexpected trailer search") },
        )

        val snapshot = feature.loadHome()
        assertEquals(1, snapshot.homeSectionCount())
        assertEquals(1, snapshot.itemCount)
        assertEquals("cosplay", snapshot.homeSectionAt(0)?.key)
        assertEquals("42", snapshot.homeSectionAt(0)?.videoAt(0)?.videoCode)
    }

    @Test
    @OptIn(ExperimentalCoroutinesApi::class)
    fun trailerTimeoutOmitsSectionAndCancelsSearch() = runTest {
        var searchStopped = false
        val feature = trailerFeature {
            try {
                awaitCancellation()
            } finally {
                searchStopped = true
            }
        }

        assertNull(feature.loadTrailers())
        assertTrue(searchStopped)
        assertEquals(5_000L, testScheduler.currentTime)
    }

    @Test
    fun avSiteDoesNotRequestAnimeTrailers() = runTest {
        for (domain in listOf("javchu.com", "www.javchu.com")) {
            val feature = trailerFeature(domain) { throw AssertionError("Unexpected AV trailer search") }
            assertNull(feature.loadTrailers())
        }
    }

    @Test
    fun trailersKeepFirstVideoPerCodeBeforeApplyingSectionLimit() = runTest {
        val originals = (1..15).map { HanimeInfo("Trailer $it", "$it", null, null) }
        val feature = trailerFeature {
            listOf(originals.first(), originals.first().copy(title = "Duplicate")) + originals.drop(1)
        }

        val section = assertNotNull(feature.loadTrailers())
        assertEquals("newAnimeTrailer", section.key)
        val titles = (0 until section.videoCount()).map { section.videoAt(it)?.title }
        assertEquals(originals.take(12).map { it.title }, titles)
    }

    @Test
    fun cancellingTrailerLoadDoesNotReturnAnEmptyResult() = runTest {
        val started = CompletableDeferred<Unit>()
        val feature = trailerFeature {
            started.complete(Unit)
            awaitCancellation()
        }
        var returned = false
        val load = launch {
            feature.loadTrailers()
            returned = true
        }

        started.await()
        load.cancelAndJoin()
        assertFalse(returned)
    }

    private fun trailerFeature(domain: String = "hanime1.me", search: suspend () -> List<HanimeInfo>) = HomeFeature(
        repository = FakeHomeRepository(homePage(null, null)),
        siteDomain = domain,
        searchRepository = trailerSearch(search),
    )

    private fun trailerSearch(items: suspend () -> List<HanimeInfo>) = object : SearchRepository {
        override suspend fun search(params: SearchParams, page: Int) = PageResult(items(), page, hasNext = false)
    }

    private class FakeHomeRepository(
        private val homePage: HomePage,
    ) : HomeRepository {
        override suspend fun getHomePage(requireSession: Boolean): HomePage = homePage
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
