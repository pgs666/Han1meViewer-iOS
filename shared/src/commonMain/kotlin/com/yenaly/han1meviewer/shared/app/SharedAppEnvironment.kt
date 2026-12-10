package com.yenaly.han1meviewer.shared.app

import com.yenaly.han1meviewer.shared.auth.CloudflareFeature
import com.yenaly.han1meviewer.shared.auth.WebLoginFeature
import com.yenaly.han1meviewer.shared.comment.CommentFeature
import com.yenaly.han1meviewer.shared.db.DatabaseDriverFactory
import com.yenaly.han1meviewer.shared.db.createDatabase
import com.yenaly.han1meviewer.shared.following.FollowingFeature
import com.yenaly.han1meviewer.shared.history.WatchHistoryFeature
import com.yenaly.han1meviewer.shared.history.WatchHistoryStore
import com.yenaly.han1meviewer.shared.history.OnlineWatchHistoryFeature
import com.yenaly.han1meviewer.shared.download.DownloadStore
import com.yenaly.han1meviewer.shared.home.HomeFeature
import com.yenaly.han1meviewer.shared.network.createHan1meHttpClient
import com.yenaly.han1meviewer.shared.parser.KsoupHtmlParser
import com.yenaly.han1meviewer.shared.repository.HanimeNetworkDefaults
import com.yenaly.han1meviewer.shared.session.KtorCookieBridge
import com.yenaly.han1meviewer.shared.repository.KtorFollowingRepository
import com.yenaly.han1meviewer.shared.repository.KtorCommentRepository
import com.yenaly.han1meviewer.shared.repository.KtorHomeRepository
import com.yenaly.han1meviewer.shared.repository.KtorOnlineWatchHistoryRepository
import com.yenaly.han1meviewer.shared.repository.KtorSearchRepository
import com.yenaly.han1meviewer.shared.repository.KtorUserPlaylistRepository
import com.yenaly.han1meviewer.shared.repository.KtorUserVideoListRepository
import com.yenaly.han1meviewer.shared.repository.KtorVideoRepository
import com.yenaly.han1meviewer.shared.search.SearchFeature
import com.yenaly.han1meviewer.shared.search.SearchHistoryStore
import com.yenaly.han1meviewer.shared.session.SessionStore
import com.yenaly.han1meviewer.shared.session.SqlDelightSessionStore
import com.yenaly.han1meviewer.shared.model.UserVideoListType
import com.yenaly.han1meviewer.shared.preferences.PreferencesStorage
import com.yenaly.han1meviewer.shared.preferences.PreferencesStore
import com.yenaly.han1meviewer.shared.playlist.UserPlaylistFeature
import com.yenaly.han1meviewer.shared.userlist.PlaylistVideoListFeature
import com.yenaly.han1meviewer.shared.userlist.UserVideoListFeature
import com.yenaly.han1meviewer.shared.video.VideoFeature
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import io.ktor.http.Url
import kotlin.concurrent.atomics.AtomicReference
import kotlin.concurrent.atomics.ExperimentalAtomicApi

@OptIn(ExperimentalAtomicApi::class)
class SharedAppEnvironment(
    driverFactory: DatabaseDriverFactory,
    preferencesStorage: PreferencesStorage,
    baseUrl: String = "https://hanime1.me",
    homeUrl: String = baseUrl,
) {
    private val siteDomain = Url(baseUrl).host
    private val database = createDatabase(driverFactory)
    val preferencesStore = PreferencesStore(preferencesStorage)
    private val sessionStore: SessionStore = SqlDelightSessionStore(database)
    private val watchHistoryStore = WatchHistoryStore(database)
    private val downloadStore = DownloadStore(database)
    private val searchHistoryStore = SearchHistoryStore(database)
    private val videoLanguageProvider: () -> String = { preferencesStore.videoLanguage.get() }
    private val sharedCookieBridge = KtorCookieBridge(sessionStore, videoLanguageProvider)
    private val httpClient = createHan1meHttpClient(
        saveCookies = sharedCookieBridge::saveResponseCookies,
    )
    private val siteParser = KsoupHtmlParser(baseUrl, preferencesStore.useBackupMediaCdn::get)
    private val homeParser = if (homeUrl == baseUrl) siteParser else {
        KsoupHtmlParser(homeUrl, preferencesStore.useBackupMediaCdn::get)
    }
    private val homeRepository = KtorHomeRepository(
        sessionStore, baseUrl = homeUrl, client = httpClient,
        parser = homeParser, videoLanguageProvider = videoLanguageProvider,
    )
    private val followingRepository = KtorFollowingRepository(
        sessionStore, baseUrl = baseUrl, client = httpClient,
        parser = siteParser, videoLanguageProvider = videoLanguageProvider,
    )
    private val searchRepository = KtorSearchRepository(
        sessionStore, baseUrl = baseUrl, client = httpClient,
        parser = siteParser, videoLanguageProvider = videoLanguageProvider,
    )
    private val videoRepository = KtorVideoRepository(
        sessionStore, baseUrl = baseUrl, client = httpClient,
        parser = siteParser, videoLanguageProvider = videoLanguageProvider,
    )
    private val commentRepository = KtorCommentRepository(
        sessionStore, baseUrl = baseUrl, client = httpClient,
        parser = siteParser, videoLanguageProvider = videoLanguageProvider,
    )
    private val userVideoListRepository = KtorUserVideoListRepository(
        sessionStore, baseUrl = baseUrl, client = httpClient,
        parser = siteParser, videoLanguageProvider = videoLanguageProvider,
    )
    private val userPlaylistRepository = KtorUserPlaylistRepository(
        sessionStore, baseUrl = baseUrl, client = httpClient,
        parser = siteParser, videoLanguageProvider = videoLanguageProvider,
    )
    private val onlineWatchHistoryRepository = KtorOnlineWatchHistoryRepository(
        sessionStore, baseUrl = baseUrl, client = httpClient,
        parser = siteParser, videoLanguageProvider = videoLanguageProvider,
    )
    private val cachedCurrentUserId = AtomicReference<CachedCurrentUserId?>(null)
    private val currentUserIdCacheToken = AtomicReference(Any())
    private val currentUserIdLock = Mutex()

    fun webLoginFeature(): WebLoginFeature {
        return WebLoginFeature(
            sessionStore = sessionStore,
            homeRepository = homeRepository,
            onSessionCleared = ::clearCachedCurrentUserId,
            siteDomain = siteDomain,
            onUserIdResolved = ::cacheCurrentUserId,
        )
    }

    fun cloudflareFeature(): CloudflareFeature {
        return CloudflareFeature(sessionStore)
    }

    fun homeFeature(): HomeFeature {
        return HomeFeature(
            repository = homeRepository,
            sessionStore = sessionStore,
            onSessionCleared = ::clearCachedCurrentUserId,
            siteDomain = siteDomain,
            searchRepository = searchRepository,
            onUserIdResolved = ::cacheCurrentUserId,
        )
    }

    fun followingFeature(): FollowingFeature {
        return FollowingFeature(followingRepository)
    }

    fun searchFeature(): SearchFeature {
        return SearchFeature(
            repository = searchRepository,
            historyStore = searchHistoryStore,
        )
    }

    fun videoFeature(): VideoFeature {
        return VideoFeature(
            repository = videoRepository,
            watchHistoryStore = watchHistoryStore,
        )
    }

    fun commentFeature(): CommentFeature {
        return CommentFeature(commentRepository)
    }

    fun watchHistoryFeature(): WatchHistoryFeature {
        return WatchHistoryFeature(watchHistoryStore)
    }

    /// Direct access to the download metadata store. The iOS layer owns
    /// the actual byte transfer (foreground URLSession) and uses this
    /// store only to persist the task list / progress / state.
    fun downloadStore(): DownloadStore = downloadStore

    fun onlineWatchHistoryFeature(): OnlineWatchHistoryFeature {
        return OnlineWatchHistoryFeature(
            currentUserIdProvider = ::resolveCurrentUserId,
            historyRepository = onlineWatchHistoryRepository,
        )
    }

    fun watchLaterFeature(): UserVideoListFeature {
        return UserVideoListFeature(
            type = UserVideoListType.WatchLater,
            currentUserIdProvider = ::resolveCurrentUserId,
            listRepository = userVideoListRepository,
        )
    }

    fun favoriteVideoFeature(): UserVideoListFeature {
        return UserVideoListFeature(
            type = UserVideoListType.Favorites,
            currentUserIdProvider = ::resolveCurrentUserId,
            listRepository = userVideoListRepository,
        )
    }

    fun userPlaylistFeature(): UserPlaylistFeature {
        return UserPlaylistFeature(
            currentUserIdProvider = ::resolveCurrentUserId,
            playlistRepository = userPlaylistRepository,
        )
    }

    fun playlistVideoListFeature(listCode: String): PlaylistVideoListFeature {
        return PlaylistVideoListFeature(
            listCode = listCode,
            listRepository = userVideoListRepository,
        )
    }

    fun preferences(): PreferencesStore = preferencesStore

    fun clearCachedCurrentUserId() {
        currentUserIdCacheToken.store(Any())
        cachedCurrentUserId.store(null)
    }

    private fun cacheCurrentUserId(userId: String) {
        if (userId.isBlank()) return
        val token = currentUserIdCacheToken.load()
        cachedCurrentUserId.store(CachedCurrentUserId(userId, token))
    }

    private suspend fun resolveCurrentUserId(): String? {
        cachedCurrentUserId.load()?.let { cache ->
            if (cache.token === currentUserIdCacheToken.load()) {
                return cache.userId
            }
        }
        val token = currentUserIdCacheToken.load()
        return currentUserIdLock.withLock {
            cachedCurrentUserId.load()?.let { cache ->
                if (cache.token === currentUserIdCacheToken.load()) {
                    return@withLock cache.userId
                }
            }
            homeRepository.getHomePage(requireSession = true).userId?.takeIf { token === currentUserIdCacheToken.load() }?.also { userId ->
                cachedCurrentUserId.store(CachedCurrentUserId(userId, token))
            }
        }
    }

    private data class CachedCurrentUserId(
        val userId: String,
        val token: Any,
    )
}
