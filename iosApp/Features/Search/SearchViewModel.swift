import Foundation
import Han1meShared

@MainActor
final class SearchViewModel: PaginatedViewModel<SearchScreenSnapshot> {
    @Published private(set) var history: [SearchHistoryRow] = []
    @Published var filters = SearchFilterState()

    private let searchFeature: SearchFeature
    private var currentKeyword = ""
    private var currentFilters = SearchFilterState()
    private var currentRecordHistory = false
    private var currentSearchScope = SearchScope.videos

    private enum SearchScope {
        case videos
        case artist
        case subscribedArtist
    }

    init(searchFeature: SearchFeature) {
        self.searchFeature = searchFeature
    }

    private var historyTask: Task<Void, Never>?

    deinit {
        historyTask?.cancel()
    }

    override func load() {
        currentRecordHistory = false
        super.load()
    }

    func loadHistory() {
        historyTask?.cancel()
        let feature = searchFeature
        historyTask = Task { [weak self] in
            let rows = await Task.detached(priority: .userInitiated) { () -> [SearchHistoryRow] in
                let snapshot = feature.recentHistory(limit: 12)
                let count = Int(snapshot.itemCount())
                return (0..<count).compactMap { index in
                    guard let item = snapshot.itemAt(index: Int32(index)) else {
                        return nil
                    }
                    return SearchHistoryRow(
                        keyword: item.keyword,
                        filterSummary: item.filterSummary,
                        filterData: item.filterData
                    )
                }
            }.value
            guard !Task.isCancelled, let self else { return }
            self.history = rows
        }
    }

    func clearHistory() {
        historyTask?.cancel()
        history = []
        let feature = searchFeature
        historyTask = Task.detached(priority: .utility) {
            _ = feature.clearHistory()
        }
    }

    func showHistory() {
        loadHistory()
        currentKeyword = ""
        currentFilters = SearchFilterState()
        currentRecordHistory = false
        currentSearchScope = .videos
        filters.reset()
        resetPaginationToIdle()
    }

    func restoreFromHistory(_ item: SearchHistoryRow, catalog: SearchOptionCatalog = .empty) {
        // Restore filters from stored JSON; reset when the history row had none.
        if !item.filterData.isEmpty,
           let data = item.filterData.data(using: .utf8),
           let restored = try? JSONDecoder().decode(SearchFilterCodable.self, from: data) {
            filters = restored.toFilterState(catalog: catalog)
        } else {
            filters.reset()
        }
        search(keyword: item.keyword, filters: filters)
    }

    func search(keyword: String, filters: SearchFilterState? = nil, recordHistory: Bool = true) {
        let trimmedKeyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextFilters = filters ?? self.filters
        currentKeyword = trimmedKeyword
        currentFilters = nextFilters
        currentRecordHistory = recordHistory
        currentSearchScope = .videos
        self.filters = nextFilters
        AppLogger.log("search filters=\(nextFilters.activeCount)")
        super.load()
    }

    func searchArtist(_ artistName: String) {
        let trimmedArtistName = artistName.trimmingCharacters(in: .whitespacesAndNewlines)
        currentKeyword = trimmedArtistName
        currentFilters = SearchFilterState()
        currentRecordHistory = false
        currentSearchScope = .artist
        filters.reset()
        AppLogger.log("search artist")
        super.load()
    }

    func searchSubscribedArtist(_ artistName: String) {
        let trimmedArtistName = artistName.trimmingCharacters(in: .whitespacesAndNewlines)
        currentKeyword = trimmedArtistName
        currentFilters = SearchFilterState()
        currentRecordHistory = false
        currentSearchScope = .subscribedArtist
        filters.reset()
        AppLogger.log("search subscribed artist")
        super.load()
    }

    func openHomeSection(_ request: SearchLaunchRequest, catalog: SearchOptionCatalog) {
        let filters = SearchFilterState.homeSection(key: request.sectionKey, catalog: catalog)
        search(keyword: "", filters: filters, recordHistory: false)
    }

    func resetFilters() {
        filters.reset()
    }

    override func fetchPage(page: Int32, appendingTo existingSnapshot: SearchScreenSnapshot?) async throws -> SearchScreenSnapshot {
        let snapshot: SearchSnapshot
        switch currentSearchScope {
        case .artist:
            snapshot = try await searchFeature.searchArtist(keyword: currentKeyword, page: page)
        case .subscribedArtist:
            snapshot = try await searchFeature.searchSubscribedArtist(keyword: currentKeyword, page: page)
        case .videos:
            let filterDataJSON = Self.encodeFilterData(currentFilters)
            snapshot = try await searchFeature.searchAdvanced(
                keyword: currentKeyword,
                genre: currentFilters.genre?.searchKey,
                sort: currentFilters.sort?.searchKey,
                broad: currentFilters.broad,
                releaseDate: currentFilters.releaseDate?.searchKey,
                duration: currentFilters.duration?.searchKey,
                tags: currentFilters.selectedTagKeys.joined(separator: "\n"),
                brands: currentFilters.selectedBrandKeys.joined(separator: "\n"),
                filterSummary: currentFilters.summaryItems.joined(separator: " · "),
                filterData: filterDataJSON,
                page: page,
                recordHistory: currentRecordHistory && page == 1
            )
        }
        try Task.checkCancellation()
        let screenSnapshot = SearchScreenSnapshot(snapshot, appendingTo: existingSnapshot)
        if currentRecordHistory && page == 1 {
            loadHistory()
        }
        return screenSnapshot
    }

    private static func encodeFilterData(_ filters: SearchFilterState) -> String {
        let codable = SearchFilterCodable.from(filters)
        guard let data = try? JSONEncoder().encode(codable),
              let json = String(data: data, encoding: .utf8) else {
            return ""
        }
        return json
    }
}

struct SearchHistoryRow: Identifiable, Hashable {
    let keyword: String
    let filterSummary: String
    let filterData: String

    var id: String {
        "\(keyword)\n\(filterSummary)"
    }

    var hasKeyword: Bool {
        !keyword.isEmpty
    }

    var hasFilterSummary: Bool {
        !filterSummary.isEmpty
    }

    var title: String {
        hasKeyword ? keyword : (hasFilterSummary ? filterSummary : "空关键词")
    }
}

struct SearchFilterCodable: Codable {
    let genre: String?
    let sort: String?
    let duration: String?
    let releaseDate: String?
    let broad: Bool
    let tags: [String]
    let brands: [String]

    static func from(_ state: SearchFilterState) -> SearchFilterCodable {
        SearchFilterCodable(
            genre: state.genre?.searchKey,
            sort: state.sort?.searchKey,
            duration: state.duration?.searchKey,
            releaseDate: state.releaseDate?.searchKey,
            broad: state.broad,
            tags: state.selectedTagKeys,
            brands: state.selectedBrandKeys
        )
    }

    func toFilterState(catalog: SearchOptionCatalog = .empty) -> SearchFilterState {
        var state = SearchFilterState()
        if let genre { state.genre = catalog.resolveGenre(genre) }
        if let sort { state.sort = catalog.resolveSort(sort) }
        if let duration { state.duration = catalog.resolveDuration(duration) }
        if let releaseDate { state.releaseDate = catalog.resolveReleaseDate(releaseDate) }
        state.broad = broad
        state.tags = Set(tags.map { catalog.resolveTag($0) })
        state.brands = Set(brands.map { catalog.resolveBrand($0) })
        return state
    }
}

struct SearchScreenSnapshot: PaginatedSnapshot {
    let results: [SearchVideoRow]
    let page: Int32
    let hasNext: Bool
    let loadMoreError: String?

    var lastItemID: String? { results.last?.id }

    init(_ snapshot: SearchSnapshot, appendingTo existingSnapshot: SearchScreenSnapshot? = nil) {
        let count = Int(snapshot.itemCount())
        let newResults: [SearchVideoRow] = (0..<count).compactMap { index in
            guard let item = snapshot.itemAt(index: Int32(index)) else {
                return nil
            }
            return SearchVideoRow(
                videoCode: item.videoCode,
                title: item.title,
                coverUrl: item.coverUrl,
                duration: item.duration,
                views: item.views,
                uploadTime: item.uploadTime,
                artist: item.artist
            )
        }
        results = mergeByIdentifiable(existingSnapshot?.results ?? [], with: newResults)
        page = snapshot.page
        hasNext = snapshot.hasNext
        loadMoreError = nil
    }

    private init(results: [SearchVideoRow], page: Int32, hasNext: Bool, loadMoreError: String?) {
        self.results = results
        self.page = page
        self.hasNext = hasNext
        self.loadMoreError = loadMoreError
    }

    func withLoadMoreError(_ message: String) -> SearchScreenSnapshot {
        SearchScreenSnapshot(
            results: results,
            page: page,
            hasNext: hasNext,
            loadMoreError: message
        )
    }
}

struct SearchVideoRow: Identifiable {
    let videoCode: String
    let title: String
    let coverUrl: String?
    let duration: String?
    let views: String?
    let uploadTime: String?
    let artist: String?

    var id: String { videoCode }

    var metadata: String {
        [artist, uploadTime, duration, views]
            .compactMap { value in
                guard let value, !value.isEmpty else { return nil }
                return value
            }
            .joined(separator: " · ")
    }
}
