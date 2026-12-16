//
//  NotchHomeView.swift
//  boringNotch
//
//  Created by Hugo Persson on 2024-08-18.
//  Modified by Harsh Vardhan Goswami & Richard Kunkli & Mustafa Ramadan
//

import Combine
import Defaults
import SwiftUI

// MARK: - Music Player Components

struct MusicPlayerView: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject var queue = QueueManager.shared
    let albumArtNamespace: Namespace.ID

    var body: some View {
        HStack {
            AlbumArtView(vm: vm, albumArtNamespace: albumArtNamespace).padding(.all, 5)
            MusicControlsView().drawingGroup().compositingGroup()
            if queue.showQueue && queue.isAppleMusic {
                QueueListView()
                    .frame(width: 260)
                    .padding(.leading, 6)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)))
            } else if Defaults[.enableLyrics] {
                LyricsPanelView()
                    .frame(width: 260)
                    .padding(.leading, 6)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)))
            }
        }
    }
}

// MARK: - Synced lyrics panel (Apple Music style)

struct LyricsPanelView: View {
    @ObservedObject var musicManager = MusicManager.shared
    static let lyricLeadSeconds: Double = 0.5

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.05)) { timeline in
            // Lead the playback clock slightly so lines switch on the beat, not after it
            let elapsed = currentElapsed(at: timeline.date) + Self.lyricLeadSeconds
            content(elapsed: elapsed)
        }
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .black, location: 0.2),
                    .init(color: .black, location: 0.75),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .top, endPoint: .bottom)
        )
    }

    private func currentElapsed(at date: Date) -> Double {
        guard musicManager.isPlaying else { return musicManager.elapsedTime }
        let delta = date.timeIntervalSince(musicManager.timestampDate)
        let progressed = musicManager.elapsedTime + delta * musicManager.playbackRate
        return min(max(progressed, 0), musicManager.songDuration)
    }

    @ViewBuilder
    private func content(elapsed: Double) -> some View {
        if musicManager.isFetchingLyrics {
            placeholder("Loading lyrics…")
        } else if !musicManager.syncedLyrics.isEmpty {
            syncedList(activeIndex: musicManager.lyricIndex(at: elapsed))
        } else if !musicManager.currentLyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ScrollView(showsIndicators: false) {
                Text(musicManager.currentLyrics)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.white.opacity(0.6))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 30)
            }
        } else {
            placeholder("No lyrics found")
        }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 17, weight: .bold))
            .foregroundColor(.gray)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .padding(.leading, 12)
    }

    private func syncedList(activeIndex: Int) -> some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(musicManager.syncedLyrics.enumerated()), id: \.offset) { index, line in
                        let isActive = index == activeIndex
                        Text(line.text)
                            .font(.system(size: isActive ? 22 : 19, weight: .bold))
                            .foregroundColor(.white.opacity(isActive ? 1 : 0.35))
                            .blur(radius: isActive ? 0 : min(Double(abs(index - activeIndex)) * 0.6, 2))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .onTapGesture {
                                MusicManager.shared.seek(to: line.time)
                            }
                            .id(index)
                    }
                }
                .padding(.vertical, 60)
                .animation(.easeOut(duration: 0.2), value: activeIndex)
            }
            .onAppear { proxy.scrollTo(activeIndex, anchor: UnitPoint(x: 0, y: 0.35)) }
            .onChange(of: activeIndex) { _, newIndex in
                withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) {
                    proxy.scrollTo(newIndex, anchor: UnitPoint(x: 0, y: 0.35))
                }
            }
            .onChange(of: musicManager.songTitle) { _, _ in
                proxy.scrollTo(0, anchor: .top)
            }
        }
    }
}

struct AlbumArtView: View {
    @ObservedObject var musicManager = MusicManager.shared
    @ObservedObject var vm: BoringViewModel
    let albumArtNamespace: Namespace.ID

    var body: some View {
        let cornerRadius = Defaults[.cornerRadiusScaling]
            ? MusicPlayerImageSizes.cornerRadiusInset.opened
            : MusicPlayerImageSizes.cornerRadiusInset.closed

        Button(action: musicManager.openMusicApp) {
            ZStack(alignment: .bottomTrailing) {
                artwork(cornerRadius: cornerRadius)
                    .matchedGeometryEffect(id: "albumArt", in: albumArtNamespace)
                    .background(glowOverlay(cornerRadius: cornerRadius))
                    .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))

                appIconOverlay
            }
        }
        .buttonStyle(.plain)
        // simple scale animation instead of custom PhaseAnimator
        .scaleEffect(musicManager.isPlaying ? 1.03 : 1.0)
        .animation(.spring(response: 0.4, dampingFraction: 0.75, blendDuration: 0), value: musicManager.isPlaying)
    }

    private func artwork(cornerRadius: CGFloat) -> some View {
        GeometryReader { geo in
            Image(nsImage: musicManager.albumArt)
                .resizable()
                .scaledToFill()
                .frame(width: geo.size.width, height: geo.size.width)
                .clipped()
                .cornerRadius(cornerRadius, antialiased: true)
                // keep a simple opacity transition when artwork updates
                .id(musicManager.albumArt) // ensure SwiftUI considers this a content change
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.28), value: musicManager.albumArt)
        }
        .aspectRatio(1, contentMode: .fit)
        .drawingGroup(opaque: false)
    }

    /// Soft glow made from a blurred copy of the cover, so it carries the artwork's own colours.
    private func glowOverlay(cornerRadius: CGFloat) -> some View {
        Image(nsImage: musicManager.albumArt)
            .resizable()
            .scaledToFill()
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .saturation(1.3)
            .blur(radius: 16)
            .scaleEffect(1.08)
            .opacity(musicManager.isPlaying ? 0.55 : 0.2)
            .id(musicManager.albumArt)
            .transition(.opacity)
            .animation(.easeInOut(duration: 0.6), value: musicManager.isPlaying)
            .animation(.easeInOut(duration: 0.8), value: musicManager.albumArt)
            .allowsHitTesting(false)
    }

    private var albumArtBackground: some View {
        Image(nsImage: musicManager.albumArt)
            .resizable()
            .clipped()
            .clipShape(
                RoundedRectangle(
                    cornerRadius: Defaults[.cornerRadiusScaling]
                        ? MusicPlayerImageSizes.cornerRadiusInset.opened
                        : MusicPlayerImageSizes.cornerRadiusInset.closed)
            )
            .aspectRatio(1, contentMode: .fit)
            .scaleEffect(x: 1.3, y: 1.4)
            .rotationEffect(.degrees(92))
            .blur(radius: 40)
            .opacity(musicManager.isPlaying ? 0.5 : 0)
    }

    private var albumArtButton: some View {
        ZStack {
            Button {
                musicManager.openMusicApp()
            } label: {
                ZStack(alignment:.bottomTrailing) {
                    albumArtImage
                    appIconOverlay
                }
            }
            .buttonStyle(PlainButtonStyle())
            .scaleEffect(musicManager.isPlaying ? 1 : 0.85)
            
            albumArtDarkOverlay
        }
    }

    private var albumArtDarkOverlay: some View {
        Rectangle()
            .aspectRatio(1, contentMode: .fit)
            .foregroundColor(Color.black)
            .opacity(musicManager.isPlaying ? 0 : 0.8)
            .blur(radius: 50)
    }
                

    private var albumArtImage: some View {
        Image(nsImage: musicManager.albumArt)
            .resizable()
            .aspectRatio(1, contentMode: .fit)
            .matchedGeometryEffect(id: "albumArt", in: albumArtNamespace)
        .clipped()
        .clipShape(
            RoundedRectangle(
                cornerRadius: Defaults[.cornerRadiusScaling]
                    ? MusicPlayerImageSizes.cornerRadiusInset.opened
                    : MusicPlayerImageSizes.cornerRadiusInset.closed)
        )
    }

    @ViewBuilder
    private var appIconOverlay: some View {
        if vm.notchState == .open && !musicManager.usingAppIconForArtwork {
            AppIcon(for: musicManager.bundleIdentifier ?? "com.apple.Music")
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 30, height: 30)
                .offset(x: 10, y: 10)
                .transition(.scale.combined(with: .opacity))
                .zIndex(2)
        }
    }
}

struct MusicControlsView: View {
    @ObservedObject var musicManager = MusicManager.shared
        @EnvironmentObject var vm: BoringViewModel
        @ObservedObject var webcamManager = WebcamManager.shared
    @State private var sliderValue: Double = 0
    @State private var dragging: Bool = false
    @State private var lastDragged: Date = .distantPast
    @Default(.musicControlSlots) private var slotConfig
    @Default(.musicControlSlotLimit) private var slotLimit

    var body: some View {
        VStack(alignment: .leading) {
            songInfoAndSlider
            slotToolbar
        }
        .buttonStyle(PlainButtonStyle())
    }

    private var songInfoAndSlider: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 4) {
                songInfo(width: geo.size.width)
                musicSlider
            }
        }
        .padding(.top, 10)
        .padding(.leading, 5)
    }

    private func songInfo(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            MarqueeText(
                $musicManager.songTitle, font: .headline, nsFont: .headline, textColor: .white,
                frameWidth: width)
            MarqueeText(
                $musicManager.artistName,
                font: .headline,
                nsFont: .headline,
                textColor: Defaults[.playerColorTinting]
                    ? Color(nsColor: musicManager.avgColor)
                        .ensureMinimumBrightness(factor: 0.6) : .gray,
                frameWidth: width
            )
            .fontWeight(.medium)
        }
    }

    private var musicSlider: some View {
        TimelineView(.animation(minimumInterval: musicManager.playbackRate > 0 ? 0.1 : nil)) { timeline in
            MusicSliderView(
                sliderValue: $sliderValue,
                duration: $musicManager.songDuration,
                lastDragged: $lastDragged,
                color: musicManager.avgColor,
                dragging: $dragging,
                currentDate: timeline.date,
                timestampDate: musicManager.timestampDate,
                elapsedTime: musicManager.elapsedTime,
                playbackRate: musicManager.playbackRate,
                isPlaying: musicManager.isPlaying
            ) { newValue in
                MusicManager.shared.seek(to: newValue)
            }
            .padding(.top, 5)
            .frame(height: 36)
        }
    }

    private var slotToolbar: some View {
        let slots = activeSlots
        return HStack(spacing: 6) {
            ForEach(Array(slots.enumerated()), id: \.offset) { index, slot in
                slotView(for: slot)
                    .frame(alignment: .center)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var activeSlots: [MusicControlButton] {
        let sanitizedLimit = min(
            max(slotLimit, MusicControlButton.minSlotCount),
            MusicControlButton.maxSlotCount
        )
        let padded = slotConfig.padded(to: sanitizedLimit, filler: .none)
        let result = Array(padded.prefix(sanitizedLimit))
        // If calendar and camera are both visible alongside music, hide the edge slots
        let shouldHideEdges = Defaults[.showCalendar] && Defaults[.showMirror] && webcamManager.cameraAvailable && vm.isCameraExpanded
        if shouldHideEdges && result.count >= 5 {
            return Array(result.dropFirst().dropLast())
        }

        return result
    }

    @ViewBuilder
    private func slotView(for slot: MusicControlButton) -> some View {
        switch slot {
        case .shuffle:
            HoverButton(icon: "shuffle", iconColor: musicManager.isShuffled ? .red : .white, scale: .medium) {
                MusicManager.shared.toggleShuffle()
            }
        case .previous:
            HoverButton(icon: "backward.fill", scale: .medium) {
                MusicManager.shared.previousTrack()
            }
        case .playPause:
            HoverButton(icon: musicManager.isPlaying ? "pause.fill" : "play.fill", scale: .large) {
                MusicManager.shared.togglePlay()
            }
        case .next:
            HoverButton(icon: "forward.fill", scale: .medium) {
                MusicManager.shared.nextTrack()
            }
        case .repeatMode:
            HoverButton(icon: repeatIcon, iconColor: repeatIconColor, scale: .medium) {
                MusicManager.shared.toggleRepeat()
            }
        case .volume:
            VolumeControlView()
        case .favorite:
            FavoriteControlButton()
        case .goBackward:
            HoverButton(icon: "gobackward.15", scale: .medium) {
                MusicManager.shared.skip(seconds: -15)
            }
        case .goForward:
            HoverButton(icon: "goforward.15", scale: .medium) {
                MusicManager.shared.skip(seconds: 15)
            }
        case .none:
            Color.clear.frame(height: 1)
        }
    }

    private var repeatIcon: String {
        switch musicManager.repeatMode {
        case .off:
            return "repeat"
        case .all:
            return "repeat"
        case .one:
            return "repeat.1"
        }
    }

    private var repeatIconColor: Color {
        switch musicManager.repeatMode {
        case .off:
            return .white
        case .all, .one:
            return .red
        }
    }
}

struct FavoriteControlButton: View {
    @ObservedObject var musicManager = MusicManager.shared

    var body: some View {
        HoverButton(icon: iconName, iconColor: iconColor, scale: .medium) {
            MusicManager.shared.toggleFavoriteTrack()
        }
        .disabled(!musicManager.canFavoriteTrack)
        .opacity(musicManager.canFavoriteTrack ? 1 : 0.35)
    }

    private var iconName: String {
        musicManager.isFavoriteTrack ? "heart.fill" : "heart"
    }

    private var iconColor: Color {
        musicManager.isFavoriteTrack ? .red : .white
    }
}

private extension Array where Element == MusicControlButton {
    func padded(to length: Int, filler: MusicControlButton) -> [MusicControlButton] {
        if count >= length { return self }
        return self + Array(repeating: filler, count: length - count)
    }
}

// MARK: - Volume Control View

struct VolumeControlView: View {
    @ObservedObject var musicManager = MusicManager.shared
    @State private var volumeSliderValue: Double = 0.5
    @State private var dragging: Bool = false
    @State private var showVolumeSlider: Bool = false
    @State private var lastVolumeUpdateTime: Date = Date.distantPast
    @State private var volumeUpdateTask: Task<Void, Never>?
    private let volumeUpdateThrottle: Duration = .milliseconds(200)
    
    var body: some View {
        HStack(spacing: 4) {
            Button(action: {
                if musicManager.volumeControlSupported {
                    withAnimation(.easeInOut(duration: 0.12)) {
                        showVolumeSlider.toggle()
                    }
                }
            }) {
                Image(systemName: volumeIcon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(musicManager.volumeControlSupported ? .white : .gray)
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(!musicManager.volumeControlSupported)
            .frame(width: 24)

            if showVolumeSlider && musicManager.volumeControlSupported {
                CustomSlider(
                    value: $volumeSliderValue,
                    range: 0.0...1.0,
                    color: .white,
                    dragging: $dragging,
                    lastDragged: .constant(Date.distantPast),
                    onValueChange: { newValue in
                        MusicManager.shared.setVolume(to: newValue)
                    },
                    onDragChange: { newValue in
                        volumeUpdateTask?.cancel()
                        volumeUpdateTask = Task {
                            try? await Task.sleep(for: volumeUpdateThrottle)
                            if !Task.isCancelled {
                                MusicManager.shared.setVolume(to: newValue)
                            }
                        }
                    }
                )
                .frame(width: 48, height: 8)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .clipped()
        .onReceive(musicManager.$volume) { volume in
            if !dragging {
                volumeSliderValue = volume
            }
        }
        .onReceive(musicManager.$volumeControlSupported) { supported in
            if !supported {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showVolumeSlider = false
                }
            }
        }
        .onDisappear {
            volumeUpdateTask?.cancel()
        }
    }
    
    
    private var volumeIcon: String {
        if !musicManager.volumeControlSupported {
            return "speaker.slash"
        } else if volumeSliderValue == 0 {
            return "speaker.slash.fill"
        } else if volumeSliderValue < 0.33 {
            return "speaker.1.fill"
        } else if volumeSliderValue < 0.66 {
            return "speaker.2.fill"
        } else {
            return "speaker.3.fill"
        }
    }
}

// MARK: - Main View

struct NotchHomeView: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject var webcamManager = WebcamManager.shared
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @ObservedObject var coordinator = BoringViewCoordinator.shared
    let albumArtNamespace: Namespace.ID

    var body: some View {
        Group {
            if !coordinator.firstLaunch {
                mainContent
            }
        }
        // simplified: use a straightforward opacity transition
        .transition(.opacity)
    }

    private var shouldShowCamera: Bool {
        Defaults[.showMirror] && webcamManager.cameraAvailable && vm.isCameraExpanded
    }

    private var mainContent: some View {
        HStack(alignment: .top, spacing: (shouldShowCamera && Defaults[.showCalendar]) ? 10 : 15) {
            MusicPlayerView(albumArtNamespace: albumArtNamespace)

            if Defaults[.showCalendar] {
                CalendarView()
                    .frame(width: shouldShowCamera ? 170 : 215)
                    .onHover { isHovering in
                        vm.isHoveringCalendar = isHovering
                    }
                    .environmentObject(vm)
                    .transition(.opacity)
            }

            if shouldShowCamera {
                CameraPreviewView(webcamManager: webcamManager)
                    .scaledToFit()
                    .opacity(vm.notchState == .closed ? 0 : 1)
                    .blur(radius: vm.notchState == .closed ? 20 : 0)
                    .animation(.interactiveSpring(response: 0.32, dampingFraction: 0.76, blendDuration: 0), value: shouldShowCamera)
            }
        }
        .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .top)), removal: .opacity))
        .blur(radius: vm.notchState == .closed ? 30 : 0)
    }
}

struct MusicSliderView: View {
    @Binding var sliderValue: Double
    @Binding var duration: Double
    @Binding var lastDragged: Date
    var color: NSColor
    @Binding var dragging: Bool
    let currentDate: Date
    let timestampDate: Date
    let elapsedTime: Double
    let playbackRate: Double
    let isPlaying: Bool
    var onValueChange: (Double) -> Void


    var body: some View {
        VStack {
            CustomSlider(
                value: $sliderValue,
                range: 0...duration,
                color: Defaults[.sliderColor] == SliderColorEnum.albumArt
                    ? Color(nsColor: color).ensureMinimumBrightness(factor: 0.8)
                    : Defaults[.sliderColor] == SliderColorEnum.accent ? .effectiveAccent : .white,
                dragging: $dragging,
                lastDragged: $lastDragged,
                onValueChange: onValueChange
            )
            .frame(height: 10, alignment: .center)

            HStack {
                Text(timeString(from: sliderValue))
                Spacer()
                Text(timeString(from: duration))
            }
            .fontWeight(.medium)
            .foregroundColor(
                Defaults[.playerColorTinting]
                    ? Color(nsColor: color).ensureMinimumBrightness(factor: 0.6) : .gray
            )
            .font(.caption)
        }
        .onChange(of: currentDate) {
           guard !dragging, timestampDate.timeIntervalSince(lastDragged) > -1 else { return }
            sliderValue = MusicManager.shared.estimatedPlaybackPosition(at: currentDate)
        }
    }

    func timeString(from seconds: Double) -> String {
        let totalMinutes = Int(seconds) / 60
        let remainingSeconds = Int(seconds) % 60
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, remainingSeconds)
        } else {
            return String(format: "%d:%02d", minutes, remainingSeconds)
        }
    }
}

struct CustomSlider: View {
    @Binding var value: Double
    var range: ClosedRange<Double>
    var color: Color = .white
    @Binding var dragging: Bool
    @Binding var lastDragged: Date
    var onValueChange: ((Double) -> Void)?
    var onDragChange: ((Double) -> Void)?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = CGFloat(dragging ? 9 : 5)
            let rangeSpan = range.upperBound - range.lowerBound

            let progress = rangeSpan == .zero ? 0 : (value - range.lowerBound) / rangeSpan
            let filledTrackWidth = min(max(progress, 0), 1) * width

            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(.gray.opacity(0.3))
                    .frame(height: height)

                Rectangle()
                    .fill(color)
                    .frame(width: filledTrackWidth, height: height)
            }
            .cornerRadius(height / 2)
            .frame(height: 10)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        withAnimation {
                            dragging = true
                        }
                        let newValue = range.lowerBound + Double(gesture.location.x / width) * rangeSpan
                        value = min(max(newValue, range.lowerBound), range.upperBound)
                        onDragChange?(value)
                    }
                    .onEnded { _ in
                        onValueChange?(value)
                        dragging = false
                        lastDragged = Date()
                    }
            )
            .animation(.spring(response: 0.35, dampingFraction: 0.7), value: dragging)
        }
    }
}

// MARK: - Album-art ambient background (Apple Music style)

/// A slowly drifting mesh gradient built from a 3×3 colour sample of the current album art.
struct AlbumAmbientBackground: View {
    @ObservedObject var musicManager = MusicManager.shared
    @State private var colors: [Color] = Array(repeating: .black, count: 9)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !musicManager.isPlaying)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            if #available(macOS 15.0, *) {
                MeshGradient(
                    width: 3, height: 3,
                    points: Self.points(at: t),
                    colors: colors,
                    smoothsColors: true
                )
            } else {
                LinearGradient(colors: [colors[0], colors[4], colors[8]],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        // Soft vignette keeps the white text readable, like Apple Music
        .overlay(
            LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.45)],
                           startPoint: .top, endPoint: .bottom)
        )
        .onAppear { colors = Self.palette(from: musicManager.albumArt) }
        .onChange(of: musicManager.albumArt) { _, art in
            let next = Self.palette(from: art)
            withAnimation(.easeInOut(duration: 1.2)) { colors = next }
        }
    }

    /// Interior and edge points wander gently so the colours flow.
    private static func points(at t: TimeInterval) -> [SIMD2<Float>] {
        func w(_ speed: Double, _ phase: Double, _ amp: Float) -> Float {
            Float(sin(t * speed + phase)) * amp
        }
        return [
            [0, 0], [0.5 + w(0.21, 0, 0.12), 0], [1, 0],
            [0, 0.5 + w(0.17, 1, 0.15)],
            [0.5 + w(0.23, 2, 0.18), 0.5 + w(0.19, 3, 0.18)],
            [1, 0.5 + w(0.15, 4, 0.15)],
            [0, 1], [0.5 + w(0.18, 5, 0.12), 1], [1, 1],
        ]
    }

    /// Downsample the artwork to 3×3 and tune each colour: a bit richer, never too bright.
    static func palette(from image: NSImage) -> [Color] {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return Array(repeating: .black, count: 9)
        }
        var pixels = [UInt8](repeating: 0, count: 3 * 3 * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: &pixels, width: 3, height: 3, bitsPerComponent: 8, bytesPerRow: 12,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return Array(repeating: .black, count: 9)
        }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 3, height: 3))
        // CGContext rows start at the bottom; flip so row 0 is the top of the cover
        var result: [Color] = []
        for row in (0..<3).reversed() {
            for col in 0..<3 {
                let i = (row * 3 + col) * 4
                let ns = NSColor(srgbRed: CGFloat(pixels[i]) / 255, green: CGFloat(pixels[i + 1]) / 255,
                                 blue: CGFloat(pixels[i + 2]) / 255, alpha: 1)
                var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                ns.usingColorSpace(.sRGB)?.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
                let tuned = NSColor(hue: h, saturation: min(s * 1.25, 0.9),
                                    brightness: min(max(b * 0.75, 0.07), 0.55), alpha: 1)
                result.append(Color(nsColor: tuned))
            }
        }
        return result
    }
}

// MARK: - Up Next queue (Apple Music)

struct QueueTrack: Identifiable, Equatable {
    let id: String        // Music persistent ID (playlist mode) or title␟subtitle#n (live mode)
    let title: String
    let artist: String
    let duration: Double
    var key: String = ""  // title␟subtitle as shown in Music's Playing Next (live mode)
}

/// Up Next for Apple Music.
/// Live mode: reads Music's real "Playing Next" list from its window (Accessibility, via the
/// unsandboxed helper) and changes Music's own queue with its Play Next / Remove from Queue
/// commands. Fallback (Music's window or Playing Next panel unavailable): shows the rest of the
/// playlist being played, and once reordered Boring Notch advances through that order itself.
@MainActor
final class QueueManager: ObservableObject {
    static let shared = QueueManager()

    @Published var showQueue = false
    @Published private(set) var tracks: [QueueTrack] = []
    @Published private(set) var playlistName = ""
    @Published private(set) var isCustom = false
    @Published private(set) var isLoading = false
    /// True when the list is Music's real queue
    @Published private(set) var isLive = false
    /// True while Boring Notch is applying a change to Music's queue
    @Published private(set) var isSyncing = false
    /// Shown instead of the list when Music can't be read (e.g. Automation permission missing)
    @Published private(set) var errorMessage: String?
    var isDragging = false

    private var syncedKeys: [String] = []
    private var cancellables = Set<AnyCancellable>()
    private var advanceTimer: Timer?
    private var pollTimer: Timer?
    private var advancingTo: String?
    private var advancingSince = Date.distantPast
    private var refreshInFlight = false

    var isAppleMusic: Bool {
        MusicManager.shared.bundleIdentifier?.contains("com.apple.Music") ?? false
    }

    private init() {
        MusicManager.shared.$songTitle
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.songChanged() }
            .store(in: &cancellables)
        advanceTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        // Keep the list in step with changes made in Music while the panel is open.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.showQueue, !self.isSyncing, !self.isDragging, !self.isCustom else { return }
                self.refresh()
            }
        }
    }

    // MARK: Actions

    func toggle() {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { showQueue.toggle() }
        if showQueue && !isCustom { refresh() }
    }

    /// Visual move (during a drag). Call `commitOrder()` when the drag ends.
    func move(from: Int, to: Int) {
        guard tracks.indices.contains(from), tracks.indices.contains(to), from != to else { return }
        tracks.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        if !isLive { isCustom = true }
    }

    /// Applies the current on-screen order to Music's real queue.
    func commitOrder() {
        guard isLive else { return }
        let keys = tracks.map(\.key)
        guard keys != syncedKeys else { return }
        // Only the front part that changed needs to be re-queued (Play Next inserts at the top).
        var last = 0
        for i in keys.indices where i >= syncedKeys.count || keys[i] != syncedKeys[i] { last = i }
        let prefix = Array(keys[0...last])
        sync { await XPCHelperClient.shared.musicUpNextReorder(keys: prefix, currentTitle: $0) }
    }

    func remove(_ track: QueueTrack) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { tracks.removeAll { $0.id == track.id } }
        if isLive {
            sync { await XPCHelperClient.shared.musicUpNextRemove(key: track.key, currentTitle: $0) }
        } else {
            isCustom = true
        }
    }

    func playNext(_ track: QueueTrack) {
        guard let i = tracks.firstIndex(where: { $0.id == track.id }) else { return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { move(from: i, to: 0) }
        commitOrder()
    }

    func playNow(_ track: QueueTrack) {
        if isLive {
            let first = tracks.first?.key == track.key
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { tracks.removeAll { $0.id == track.id } }
            sync { current in
                if !first {
                    guard await XPCHelperClient.shared.musicUpNextReorder(keys: [track.key], currentTitle: current) else { return false }
                }
                _ = try? await AppleScriptHelper.execute("tell application \"Music\" to next track")
                return true
            }
            return
        }
        tracks.removeAll { $0.id == track.id }
        play(track)
    }

    func resetOrder() {
        isCustom = false
        refresh()
    }

    /// Called by the notch's Next button. Returns true if the custom (fallback) queue handled it.
    func handleNext() -> Bool {
        guard isCustom, !isLive, isAppleMusic, let next = tracks.first else { return false }
        playNow(next)
        return true
    }

    // MARK: Internals

    private func sync(_ work: @escaping (String) async -> Bool) {
        isSyncing = true
        let current = MusicManager.shared.songTitle
        Task { @MainActor in
            _ = await work(current)
            isSyncing = false
            refresh()
        }
    }

    private func songChanged() {
        advancingTo = nil
        guard isAppleMusic else { tracks = []; playlistName = ""; return }
        if isCustom {
            let mm = MusicManager.shared
            if let i = tracks.prefix(3).firstIndex(where: { $0.title == mm.songTitle && $0.artist == mm.artistName }) {
                tracks.remove(at: i)
            }
            if tracks.isEmpty { isCustom = false; refresh() }
        } else if !isSyncing {
            // Music updates its Playing Next list a moment after the song changes.
            refresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, !self.isSyncing, !self.isCustom else { return }
                self.refresh()
            }
        }
    }

    /// Fallback mode: starts our next track just before the current one ends.
    private func tick() {
        if advancingTo != nil, Date().timeIntervalSince(advancingSince) > 4 { advancingTo = nil }
        guard isCustom, !isLive, isAppleMusic, advancingTo == nil, let next = tracks.first else { return }
        let mm = MusicManager.shared
        guard mm.isPlaying, mm.songDuration > 5 else { return }
        let elapsed = mm.elapsedTime + Date().timeIntervalSince(mm.timestampDate) * mm.playbackRate
        if mm.songDuration - elapsed < 0.45 {
            playNow(next)
        }
    }

    private func play(_ track: QueueTrack) {
        advancingTo = track.id
        advancingSince = Date()
        let id = track.id.filter { $0.isHexDigit }
        let script = """
        tell application "Music"
            try
                play (some track of current playlist whose persistent ID is "\(id)")
            on error
                play (some track of library playlist 1 whose persistent ID is "\(id)")
            end try
        end tell
        """
        Task { try? await AppleScriptHelper.execute(script) }
    }

    func refresh() {
        guard isAppleMusic else { tracks = []; playlistName = ""; return }
        guard !isCustom, !refreshInFlight else { return }
        refreshInFlight = true
        if tracks.isEmpty { isLoading = true }
        let current = MusicManager.shared.songTitle
        Task { @MainActor in
            let live = await XPCHelperClient.shared.musicUpNext(currentTitle: current, limit: 50)
            refreshInFlight = false
            guard !isSyncing, !isDragging, !isCustom else { isLoading = false; return }
            guard let live else { refreshFromPlaylist(); return }
            let records = live.components(separatedBy: "\u{1E}")
            var seen: [String: Int] = [:]
            let parsed: [QueueTrack] = records.dropFirst().compactMap { rec in
                let f = rec.components(separatedBy: "\u{1F}")
                guard f.count >= 2, !f[0].isEmpty else { return nil }
                let key = f[0] + "\u{1F}" + f[1]
                let n = seen[key, default: 0]; seen[key] = n + 1
                let artist = f[1].components(separatedBy: " — ").first ?? f[1]
                return QueueTrack(id: "\(key)#\(n)", title: f[0], artist: artist, duration: 0, key: key)
            }
            isLoading = false
            errorMessage = nil
            isLive = true
            playlistName = records.first ?? ""
            syncedKeys = parsed.map(\.key)
            if parsed.map(\.id) != tracks.map(\.id) {
                withAnimation(.smooth(duration: 0.25)) { tracks = parsed }
            }
        }
    }

    private func refreshFromPlaylist() {
        isLive = false
        isLoading = true
        // Read the whole playlist in bulk: per-track lookups fail for many file/uploaded tracks,
        // and `index of current track` can be off by one, so locate the current song by ID.
        let script = """
        tell application "Music"
            if it is not running then return ""
            try
                set p to current playlist
                set cid to persistent ID of current track
                set pname to name of p
                set ids to persistent ID of every track of p
                set ns to name of every track of p
                set ars to artist of every track of p
                set dus to duration of every track of p
            on error
                return ""
            end try
            set n to count of ids
            set pos to 0
            repeat with k from 1 to n
                if item k of ids is cid then
                    set pos to k
                    exit repeat
                end if
            end repeat
            set sep to (ASCII character 31)
            set rs to (ASCII character 30)
            set out to pname
            set lastIdx to pos + 50
            if lastIdx > n then set lastIdx to n
            if pos < n then
                repeat with k from (pos + 1) to lastIdx
                    set a to item k of ars
                    if a is missing value then set a to ""
                    set nm to item k of ns
                    if nm is missing value then set nm to ""
                    set d to item k of dus
                    if d is missing value then set d to 0
                    set out to out & rs & (item k of ids) & sep & nm & sep & a & sep & (d as text)
                end repeat
            end if
            return out
        end tell
        """
        Task { @MainActor in
            defer { isLoading = false }
            guard !isCustom else { return }
            let raw: String
            do {
                raw = try await AppleScriptHelper.execute(script)?.stringValue ?? ""
                errorMessage = nil
            } catch {
                let code = ((error as NSError).userInfo["NSAppleScriptErrorNumber"] as? Int) ?? 0
                errorMessage = (code == -1743 || code == -1744)
                    ? "Allow Boring Notch to control Music in System Settings → Privacy & Security → Automation"
                    : "Couldn't read Music's queue (error \(code))"
                tracks = []; playlistName = ""; return
            }
            guard !raw.isEmpty else { tracks = []; playlistName = ""; return }
            let records = raw.components(separatedBy: "\u{1E}")
            playlistName = records.first ?? ""
            let parsed: [QueueTrack] = records.dropFirst().compactMap { rec in
                let f = rec.components(separatedBy: "\u{1F}")
                guard f.count >= 4 else { return nil }
                let dur = Double(f[3].replacingOccurrences(of: ",", with: ".")) ?? 0
                return QueueTrack(id: f[0], title: f[1], artist: f[2], duration: dur)
            }
            withAnimation(.smooth(duration: 0.25)) { tracks = parsed }
        }
    }
}

struct QueueListView: View {
    @ObservedObject var queue = QueueManager.shared
    @ObservedObject var musicManager = MusicManager.shared
    @State private var draggingID: String?
    @State private var dragOffset: CGFloat = 0
    @State private var dragStartIndex = 0
    @State private var hoveredID: String?

    static let rowHeight: CGFloat = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            content
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Up Next")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                if !queue.playlistName.isEmpty {
                    Text(queue.playlistName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }
            }
            Spacer()
            if queue.isSyncing {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                    .frame(width: 24, height: 24)
                    .help("Updating Apple Music's queue…")
                    .transition(.opacity)
            }
            if queue.isCustom {
                Button { queue.resetOrder() } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.7))
                .help("Go back to Apple Music's order")
                .transition(.opacity.combined(with: .scale))
            }
        }
        .animation(.smooth(duration: 0.25), value: queue.isCustom)
        .animation(.smooth(duration: 0.25), value: queue.isSyncing)
    }

    @ViewBuilder
    private var content: some View {
        if !queue.isAppleMusic {
            placeholder("Up Next works with Apple Music")
        } else if let message = queue.errorMessage, queue.tracks.isEmpty {
            placeholder(message)
        } else if queue.tracks.isEmpty {
            placeholder(queue.isLoading ? "Loading…" : "Nothing up next")
        } else {
            if !queue.isLive {
                Text(musicManager.isShuffled && !queue.isCustom
                     ? "Shuffle is on, so Apple may play these in a different order. Open Playing Next in Music to see the exact queue"
                     : "Open Playing Next in Music to see the exact queue")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(2)
            }
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(Array(queue.tracks.enumerated()), id: \.element.id) { index, track in
                        row(track, index: index)
                    }
                }
                .padding(.bottom, 8)
                .coordinateSpace(name: "queueList")
            }
            .mask(
                LinearGradient(stops: [.init(color: .black, location: 0.85), .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            )
        }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.gray)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private func row(_ track: QueueTrack, index: Int) -> some View {
        let isDragging = draggingID == track.id
        let isHovered = hoveredID == track.id
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(track.artist)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(isHovered || isDragging ? 0.85 : 0.35))
                .frame(width: 28, height: Self.rowHeight)
                .contentShape(Rectangle())
                .gesture(dragGesture(for: track))
                .help("Drag to reorder")
        }
        .padding(.leading, 8)
        .frame(height: Self.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(isDragging ? 0.16 : (isHovered ? 0.07 : 0)))
        )
        .scaleEffect(isDragging ? 1.03 : 1)
        .shadow(color: .black.opacity(isDragging ? 0.45 : 0), radius: 10, y: 4)
        .offset(y: isDragging ? dragOffset : 0)
        .zIndex(isDragging ? 1 : 0)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { hoveredID = track.id } else if hoveredID == track.id { hoveredID = nil }
        }
        .onTapGesture(count: 2) { queue.playNow(track) }
        .contextMenu {
            Button("Play Now") { queue.playNow(track) }
            Button("Play Next") {
                queue.playNext(track)
            }
            Divider()
            Button("Remove from Up Next", role: .destructive) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { queue.remove(track) }
            }
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isDragging)
    }

    private func dragGesture(for track: QueueTrack) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("queueList"))
            .onChanged { value in
                guard let current = queue.tracks.firstIndex(where: { $0.id == track.id }) else { return }
                if draggingID != track.id {
                    queue.isDragging = true
                    draggingID = track.id
                    dragStartIndex = current
                }
                let steps = Int((value.translation.height / Self.rowHeight).rounded())
                let target = max(0, min(queue.tracks.count - 1, dragStartIndex + steps))
                if target != current {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        queue.move(from: current, to: target)
                    }
                }
                dragOffset = value.translation.height - CGFloat(target - dragStartIndex) * Self.rowHeight
            }
            .onEnded { _ in
                withAnimation(.spring(response: 0.35, dampingFraction: 0.72)) {
                    draggingID = nil
                    dragOffset = 0
                }
                queue.isDragging = false
                queue.commitOrder()
            }
    }
}
