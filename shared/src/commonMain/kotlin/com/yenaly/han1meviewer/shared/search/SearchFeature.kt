package com.yenaly.han1meviewer.shared.search

import com.yenaly.han1meviewer.shared.model.HanimeInfo
import com.yenaly.han1meviewer.shared.model.PageResult
import com.yenaly.han1meviewer.shared.model.SearchParams
import com.yenaly.han1meviewer.shared.repository.SearchRepository
import com.yenaly.han1meviewer.shared.util.currentEpochMillis
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable

class SearchFeature(
    private val repository: SearchRepository,
    private val historyStore: SearchHistoryStore? = null,
) {
    @Throws(Exception::class)
    suspend fun search(keyword: String, page: Int): SearchSnapshot {
        val trimmedKeyword = keyword.trim()
        return search(SearchParams(keyword = trimmedKeyword), page, filterSummary = "")
    }

    @Throws(Exception::class)
    suspend fun searchArtist(keyword: String, page: Int): SearchSnapshot {
        val trimmedKeyword = keyword.trim()
        var requestedPage = page
        var scannedPages = 0
        while (true) {
            val result = repository.search(SearchParams(keyword = trimmedKeyword), requestedPage)
            scannedPages += 1
            val exactArtistItems = result.items.filter { item ->
                item.currentArtist?.trim()?.equals(trimmedKeyword, ignoreCase = true) == true
            }
            if (exactArtistItems.isNotEmpty() || !result.hasNext || scannedPages >= MAX_ARTIST_SCAN_PAGES) {
                return PageResult(
                    items = exactArtistItems,
                    page = result.page,
                    hasNext = result.hasNext && (exactArtistItems.isNotEmpty() || scannedPages < MAX_ARTIST_SCAN_PAGES),
                ).toSearchSnapshot()
            }
            requestedPage = result.page + 1
        }
    }

    @Throws(Exception::class)
    suspend fun searchSubscribedArtist(keyword: String, page: Int): SearchSnapshot {
        val trimmedKeyword = keyword.trim()
        val result = repository.searchSubscribedArtist(trimmedKeyword, page)
        return PageResult(
            items = result.items.filter { item ->
                item.currentArtist?.trim()?.equals(trimmedKeyword, ignoreCase = true) == true
            },
            page = result.page,
            hasNext = result.hasNext,
        ).toSearchSnapshot()
    }

    @Throws(Exception::class)
    suspend fun searchAdvanced(
        keyword: String,
        genre: String?,
        sort: String?,
        broad: Boolean,
        releaseDate: String?,
        duration: String?,
        tags: String,
        brands: String,
        filterSummary: String,
        filterData: String = "",
        page: Int,
        recordHistory: Boolean,
    ): SearchSnapshot {
        return search(
            params = SearchParams(
                keyword = keyword.trim(),
                genre = genre?.takeIf { it.isNotBlank() && it != ALL_OPTION_KEY },
                sort = sort?.takeIf { it.isNotBlank() },
                broad = broad,
                releaseDate = releaseDate?.takeIf { it.isNotBlank() },
                duration = duration?.takeIf { it.isNotBlank() },
                tags = tags.toSearchKeyList(),
                brands = brands.toSearchKeyList(),
            ),
            page = page,
            filterSummary = filterSummary.trim(),
            filterData = filterData,
            recordHistory = recordHistory,
        )
    }

    private suspend fun search(
        params: SearchParams,
        page: Int,
        filterSummary: String,
        filterData: String = "",
        recordHistory: Boolean = true,
    ): SearchSnapshot {
        val result = repository.search(params, page)
        val trimmedKeyword = params.keyword.trim()
        if (recordHistory && page == 1 && (trimmedKeyword.isNotBlank() || filterSummary.isNotBlank())) {
            historyStore?.let { store ->
                withContext(Dispatchers.Default) {
                    store.record(
                        keyword = trimmedKeyword,
                        filterSummary = filterSummary,
                        filterData = filterData,
                        searchedAtEpochMillis = currentEpochMillis(),
                    )
                }
            }
        }
        return result.toSearchSnapshot()
    }

    private fun PageResult<HanimeInfo>.toSearchSnapshot(): SearchSnapshot {
        val items = items.map { item ->
            SearchVideoSnapshot(
                videoCode = item.videoCode,
                title = item.title,
                coverUrl = item.coverUrl,
                duration = item.duration,
                views = item.views,
                uploadTime = item.uploadTime,
                artist = item.currentArtist,
            )
        }

        return SearchSnapshot(
            items = items,
            page = page,
            hasNext = hasNext,
        )
    }

    private fun String.toSearchKeyList(): List<String> {
        return lineSequence()
            .map { it.trim() }
            .filter { it.isNotBlank() }
            .distinct()
            .toList()
    }

    fun recentHistory(limit: Int): SearchHistorySnapshot {
        val items = historyStore
            ?.recent(limit = (limit * HISTORY_DEDUP_FACTOR).toLong())
            .orEmpty()
            .map { item ->
                SearchHistoryEntrySnapshot(
                    keyword = item.keyword.trim(),
                    filterSummary = item.filterSummary.trim(),
                    filterData = item.filterData,
                )
            }
            .filter { item -> item.keyword.isNotBlank() || item.filterSummary.isNotBlank() }
            .distinctBy { item -> "${item.keyword}\n${item.filterSummary}" }
            .take(limit)

        return SearchHistorySnapshot(items = items)
    }

    fun clearHistory(): SearchHistorySnapshot {
        historyStore?.clear()
        return SearchHistorySnapshot(items = emptyList())
    }

    private companion object {
        const val HISTORY_DEDUP_FACTOR = 3
        const val ALL_OPTION_KEY = "全部"
        const val MAX_ARTIST_SCAN_PAGES = 10
    }
}

@Serializable
data class SearchSnapshot(
    private val items: List<SearchVideoSnapshot>,
    val page: Int,
    val hasNext: Boolean,
) {
    fun itemCount(): Int = items.size

    fun itemAt(index: Int): SearchVideoSnapshot? = items.getOrNull(index)
}

@Serializable
data class SearchVideoSnapshot(
    val videoCode: String,
    val title: String,
    val coverUrl: String?,
    val duration: String?,
    val views: String?,
    val uploadTime: String?,
    val artist: String?,
)

@Serializable
data class SearchHistorySnapshot(
    private val items: List<SearchHistoryEntrySnapshot>,
) {
    fun itemCount(): Int = items.size

    fun itemAt(index: Int): SearchHistoryEntrySnapshot? = items.getOrNull(index)

    fun keywordCount(): Int = items.size

    fun keywordAt(index: Int): String? = items.getOrNull(index)?.keyword
}

@Serializable
data class SearchHistoryEntrySnapshot(
    val keyword: String,
    val filterSummary: String,
    val filterData: String = "",
)
