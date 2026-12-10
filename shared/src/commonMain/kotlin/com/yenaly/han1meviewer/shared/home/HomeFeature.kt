package com.yenaly.han1meviewer.shared.home

import com.yenaly.han1meviewer.shared.auth.LoginSessionMarker.hasConfirmedLogin
import com.yenaly.han1meviewer.shared.model.DomainError
import com.yenaly.han1meviewer.shared.model.DomainException
import com.yenaly.han1meviewer.shared.model.HomeSection
import com.yenaly.han1meviewer.shared.model.SearchParams
import com.yenaly.han1meviewer.shared.repository.HomeRepository
import com.yenaly.han1meviewer.shared.repository.SearchRepository
import com.yenaly.han1meviewer.shared.session.SessionStore
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable

class HomeFeature(
    private val repository: HomeRepository,
    private val sessionStore: SessionStore? = null,
    private val onSessionCleared: () -> Unit = {},
    private val siteDomain: String = "hanime1.me",
    private val searchRepository: SearchRepository? = null,
    private val captureUserIdToken: () -> Any = { Unit },
    private val onUserIdResolved: (String, Any) -> Unit = { _, _ -> },
) {
    @Throws(Exception::class)
    suspend fun loadHome(): HomeFeedSnapshot {
        val userIdToken = captureUserIdToken()
        val confirmed = sessionStore?.loadCookies()?.hasConfirmedLogin(siteDomain) == true
        val homePage = repository.getHomePage(requireSession = confirmed)
        if (confirmed &&
            homePage.userId.isNullOrBlank() &&
            homePage.username.isNullOrBlank()
        ) {
            sessionStore.clearLoginCookies(siteDomain)
            onSessionCleared()
            throw DomainException(DomainError.Auth("Login session expired. Please sign in again."))
        }
        homePage.userId?.takeIf { it.isNotBlank() }?.let { userId ->
            onUserIdResolved(userId, userIdToken)
        }
        val sections = homePage.sections.mapNotNull { it.toSnapshot() }
        return HomeFeedSnapshot(
            username = homePage.username,
            avatarUrl = homePage.avatarUrl,
            bannerTitle = homePage.banner?.title,
            bannerDescription = homePage.banner?.description,
            bannerImageUrl = homePage.banner?.imageUrl,
            bannerVideoCode = homePage.banner?.videoCode,
            sectionCount = sections.size,
            itemCount = sections.sumOf { section -> section.videoCount() },
            capturedAtEpochMillis = homePage.capturedAtEpochMillis,
            sections = sections,
        )
    }

    /** Best-effort second phase; a slow or unavailable search does not delay the primary feed. */
    @Throws(Exception::class)
    suspend fun loadTrailers(): HomeSectionSnapshot? {
        val repository = searchRepository ?: return null
        if (siteDomain.equals("javchu.com", ignoreCase = true) ||
            siteDomain.endsWith(".javchu.com", ignoreCase = true)
        ) return null

        // The website moved trailers out of the homepage HTML. Use the same
        // search category as the More screen rather than guessing by row index.
        val items = try {
            withTimeoutOrNull(TRAILER_LOAD_TIMEOUT_MILLIS) {
                repository.search(SearchParams(keyword = "", genre = TRAILER_GENRE), page = 1)
                    .items.distinctBy { it.videoCode }
            } ?: return null
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
            // A missing/unavailable trailer feed must not take down the homepage.
            return null
        }
        return HomeSection(TRAILER_SECTION, TRAILER_SECTION, items).toSnapshot()
    }

    private fun HomeSection.toSnapshot(): HomeSectionSnapshot? {
        if (items.isEmpty()) return null
        return HomeSectionSnapshot(
            key = key,
            title = key,
            videos = items.take(MAX_SECTION_VIDEOS).map { item ->
                HomeVideoSnapshot(
                    videoCode = item.videoCode,
                    title = item.title,
                    coverUrl = item.coverUrl,
                    duration = item.duration,
                    views = item.views,
                    uploadTime = item.uploadTime,
                    artist = item.currentArtist,
                    reviews = item.reviews,
                )
            },
        )
    }

    private companion object {
        const val MAX_SECTION_VIDEOS = 12
        const val TRAILER_SECTION = "newAnimeTrailer"
        const val TRAILER_GENRE = "新番預告"
        const val TRAILER_LOAD_TIMEOUT_MILLIS = 5_000L
    }
}

@Serializable
data class HomeFeedSnapshot(
    val username: String?,
    val avatarUrl: String?,
    val bannerTitle: String?,
    val bannerDescription: String?,
    val bannerImageUrl: String?,
    val bannerVideoCode: String?,
    val sectionCount: Int,
    val itemCount: Int,
    val capturedAtEpochMillis: Long = 0L,
    private val sections: List<HomeSectionSnapshot>,
) {
    fun homeSectionCount(): Int = sections.size

    fun homeSectionAt(index: Int): HomeSectionSnapshot? = sections.getOrNull(index)
}

@Serializable
data class HomeSectionSnapshot(
    val key: String,
    val title: String,
    private val videos: List<HomeVideoSnapshot>,
) {
    fun videoCount(): Int = videos.size

    fun videoAt(index: Int): HomeVideoSnapshot? = videos.getOrNull(index)
}

@Serializable
data class HomeVideoSnapshot(
    val videoCode: String,
    val title: String,
    val coverUrl: String?,
    val duration: String?,
    val views: String?,
    val uploadTime: String?,
    val artist: String?,
    val reviews: String?,
)
