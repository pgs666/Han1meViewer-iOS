import Han1meShared
import KSPlayer
import SwiftUI

struct KSPlayerControlsOverlay: View {
    let title: String
    let playbackSources: [VideoPlaybackSourceRow]
    let activeSource: VideoPlaybackSourceRow?
    @ObservedObject var coordinator: KSVideoPlayer.Coordinator
    @Binding var isFullscreen: Bool
    let isPlaying: Bool
    @Binding var sliderValue: TimeInterval
    @Binding var isSliderEditing: Bool
    let bufferedFraction: Double
    let allowsTapSeeking: Bool
    @Binding var savedPlaybackRate: Float
    let seekGuardUntil: CFAbsoluteTime
    let onBack: () -> Void
    let onTogglePlayPause: () -> Void
    let onCommitSeek: (TimeInterval) -> Void
    let onSelectSource: (VideoPlaybackSourceRow) -> Void
    let onCancelAutoHide: () -> Void
    let onScheduleAutoHide: () -> Void

    var body: some View {
        let insets = isFullscreen ? KSPlayerSafeArea.windowInsets : .zero
        ZStack {
            LinearGradient(
                colors: [.black.opacity(0.5), .clear, .black.opacity(0.55)],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar
                Spacer()
                bottomBar
            }
            .padding(.leading, max(12, insets.left))
            .padding(.trailing, max(12, insets.right))
            .padding(.top, max(10, insets.top))
            .padding(.bottom, max(10, insets.bottom))
            .foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            KSPlayerIconButton(systemImage: "chevron.left", label: isFullscreen ? "退出全屏" : "返回") {
                if isFullscreen {
                    withAnimation(.easeInOut(duration: 0.25)) { isFullscreen = false }
                } else {
                    onBack()
                }
            }
            if isFullscreen {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.leading, 4)
            }
            Spacer(minLength: 8)
            KSPlayerIconButton(
                systemImage: coordinator.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                label: coordinator.isMuted ? "取消静音" : "静音"
            ) {
                coordinator.isMuted.toggle()
            }
            KSPlayerIconButton(
                systemImage: coordinator.isScaleAspectFill
                    ? "rectangle.arrowtriangle.2.inward"
                    : "rectangle.arrowtriangle.2.outward",
                label: coordinator.isScaleAspectFill ? "适配" : "填充"
            ) {
                coordinator.isScaleAspectFill.toggle()
            }
        }
    }

    private var bottomBar: some View {
        let total = max(TimeInterval(coordinator.timemodel.totalTime), 1)
        return HStack(spacing: 10) {
            KSPlayerIconButton(
                systemImage: isPlaying ? "pause.fill" : "play.fill",
                label: isPlaying ? "暂停" : "播放"
            ) {
                onTogglePlayPause()
                onScheduleAutoHide()
            }

            Text(KSPlayerDisplayFormatter.time(sliderValue))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.white)

            KSPlayerBufferedSlider(
                value: $sliderValue,
                range: 0...total,
                bufferedFraction: bufferedFraction,
                allowsTapSeeking: allowsTapSeeking,
                onEditingChanged: { editing in
                    if editing {
                        isSliderEditing = true
                        onCancelAutoHide()
                    } else {
                        isSliderEditing = false
                        onCommitSeek(sliderValue)
                        onScheduleAutoHide()
                    }
                },
                onTapSeek: { target in
                    isSliderEditing = false
                    sliderValue = target
                    onCommitSeek(target)
                    onScheduleAutoHide()
                }
            )
            .frame(maxWidth: .infinity)
            .onAppear {
                if !isSliderEditing && CFAbsoluteTimeGetCurrent() >= seekGuardUntil {
                    sliderValue = TimeInterval(coordinator.timemodel.currentTime)
                }
            }
            .onReceive(coordinator.timemodel.$currentTime) { newTime in
                guard !isSliderEditing else { return }
                let asTime = TimeInterval(newTime)
                // Ignore stale pre-seek emissions while an async seek is in flight.
                if CFAbsoluteTimeGetCurrent() < seekGuardUntil && abs(asTime - sliderValue) > 1.5 {
                    return
                }
                if abs(asTime - sliderValue) > 0.5 {
                    sliderValue = asTime
                }
            }

            Text(KSPlayerDisplayFormatter.time(TimeInterval(coordinator.timemodel.totalTime)))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.white)

            playbackRateMenu

            if playbackSources.count > 1 {
                qualityMenu
            }

            KSPlayerIconButton(
                systemImage: isFullscreen
                    ? "arrow.down.right.and.arrow.up.left"
                    : "arrow.up.left.and.arrow.down.right",
                label: isFullscreen ? "退出全屏" : "全屏"
            ) {
                withAnimation(.easeInOut(duration: 0.25)) { isFullscreen.toggle() }
            }
        }
    }

    private var playbackRateMenu: some View {
        Menu {
            ForEach(KSPlayerDisplayFormatter.playbackRates, id: \.self) { rate in
                Button {
                    coordinator.playbackRate = rate
                    savedPlaybackRate = rate
                } label: {
                    HStack {
                        Text(KSPlayerDisplayFormatter.rate(rate))
                        Spacer()
                        if abs(coordinator.playbackRate - rate) < 0.01 {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            menuLabel(KSPlayerDisplayFormatter.rate(coordinator.playbackRate))
        }
    }

    private var qualityMenu: some View {
        Menu {
            ForEach(playbackSources) { source in
                Button {
                    onSelectSource(source)
                } label: {
                    HStack {
                        Text(source.label)
                        Spacer()
                        if activeSource?.id == source.id {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            menuLabel(activeSource?.label ?? "画质")
        }
    }

    private func menuLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .frame(minWidth: 38)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 4))
    }
}

private struct KSPlayerBufferedSlider: View {
    @Binding var value: TimeInterval
    let range: ClosedRange<TimeInterval>
    let bufferedFraction: Double
    let allowsTapSeeking: Bool
    let onEditingChanged: (Bool) -> Void
    let onTapSeek: (TimeInterval) -> Void
    @State private var sliderWidth: CGFloat = 0
    @State private var lastTapSeekTime: CFAbsoluteTime = 0

    var body: some View {
        Slider(value: $value, in: range, onEditingChanged: { editing in
            // Avoid a duplicate seek when SpatialTapGesture just committed one
            // on the same touch-up event.
            if !editing && CFAbsoluteTimeGetCurrent() - lastTapSeekTime < 0.15 {
                return
            }
            onEditingChanged(editing)
        })
            .tint(.white)
            .overlay {
                GeometryReader { proxy in
                    let span = max(range.upperBound - range.lowerBound, 1)
                    let played = min(max((value - range.lowerBound) / span, 0), 1)
                    let buffered = min(max(bufferedFraction, played), 1)
                    let horizontalInset: CGFloat = 10
                    let trackWidth = max(proxy.size.width - horizontalInset * 2, 0)

                    Capsule()
                        .fill(.white.opacity(0.48))
                        .frame(
                            width: trackWidth * CGFloat(buffered - played),
                            height: 3
                        )
                        .offset(
                            x: horizontalInset + trackWidth * CGFloat(played),
                            y: (proxy.size.height - 3) / 2
                        )
                }
                .allowsHitTesting(false)
            }
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { sliderWidth = proxy.size.width }
                        .onValueChange(of: proxy.size.width) { sliderWidth = $0 }
                }
            }
            .simultaneousGesture(
                SpatialTapGesture()
                    .onEnded { tap in
                        guard allowsTapSeeking, sliderWidth > 0 else { return }
                        // KSPlayer's UIKit KSSlider follows the same model:
                        // convert the tap's local x-position to a normalized
                        // progress value, then finish a seek operation.
                        let horizontalInset: CGFloat = 10
                        let usableWidth = max(sliderWidth - horizontalInset * 2, 1)
                        let fraction = min(max((tap.location.x - horizontalInset) / usableWidth, 0), 1)
                        let target = range.lowerBound
                            + TimeInterval(fraction) * (range.upperBound - range.lowerBound)
                        lastTapSeekTime = CFAbsoluteTimeGetCurrent()
                        onTapSeek(target)
                    }
            )
            .accessibilityLabel(Text("播放进度"))
    }
}
