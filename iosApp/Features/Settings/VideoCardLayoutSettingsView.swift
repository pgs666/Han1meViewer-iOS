import SwiftUI

struct VideoCardLayoutSettingsView: View {
    @AppStorage(VideoCardGridPreference.key) private var columns = VideoCardGridPreference.automatic
    @State private var previewLayout: PreviewLayout = .home

    private enum PreviewLayout: Hashable {
        case home
        case grid
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                controls
                    .padding(.horizontal, 16)

                preview
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("视频卡片大小")
        .navigationBarTitleDisplayMode(.inline)
        .hidesTabBarOnAppear()
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("视频卡片列数")
                    .font(.headline)
                    .accessibilityHidden(true)

                Picker("视频卡片列数", selection: $columns) {
                    Text("保持默认布局").tag(VideoCardGridPreference.automatic)
                    ForEach(VideoCardGridPreference.choices, id: \.self) { count in
                        Text("\(count) 列").tag(count)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()

                Text("调整后立即生效。选择默认布局可恢复原有大小；窄窗口会自动减少列数。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("预览")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)

                Picker("预览", selection: $previewLayout) {
                    Text("首页横向卡片").tag(PreviewLayout.home)
                    Text("影片网格").tag(PreviewLayout.grid)
                }
                .pickerStyle(.segmented)

                if previewLayout == .grid {
                    Text("默认布局下，主搜索保留列表样式。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var preview: some View {
        let videos = sampleVideos
        switch previewLayout {
        case .home:
            HomeVideoCardRail { cardWidth in
                ForEach(videos) { video in
                    HomeVideoCard(
                        video: HomeVideoRow(
                            videoCode: video.videoCode,
                            title: video.title,
                            coverUrl: video.coverUrl,
                            duration: video.duration,
                            views: video.views,
                            uploadTime: video.uploadTime,
                            artist: video.artist,
                            reviews: nil
                        ),
                        width: cardWidth
                    )
                }
            }
        case .grid:
            // Existing grids still use adaptive columns when the preference is automatic.
            VideoCardGrid(defaultColumns: [GridItem(.adaptive(minimum: 160), spacing: 12)]) {
                ForEach(videos) { video in
                    SearchVideoCard(video: video)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var sampleVideos: [SearchVideoRow] {
        let title = String(localized: "示例影片")
        let artist = String(localized: "示例作者")
        return (1...12).map { index in
            SearchVideoRow(
                videoCode: "preview-\(index)",
                title: "\(title) \(index.formatted())",
                coverUrl: nil,
                duration: "12:34",
                views: "2400",
                uploadTime: nil,
                artist: artist
            )
        }
    }
}
