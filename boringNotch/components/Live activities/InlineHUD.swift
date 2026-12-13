//
//  InlineHUDs.swift
//  boringNotch
//
//  Created by Richard Kunkli on 14/09/2024.
//

import AppKit
import CoreAudio
import SwiftUI

struct InlineHUD: View {
    @EnvironmentObject var vm: BoringViewModel
    @Binding var type: SneakContentType
    @Binding var value: CGFloat
    @Binding var icon: String
    @Binding var hoverAnimation: Bool
    @Binding var gestureProgress: CGFloat
    var body: some View {
        HStack {
            HStack(spacing: 5) {
                Group {
                    switch (type) {
                        case .volume:
                            if icon.isEmpty {
                                Image(systemName: SpeakerSymbol(value))
                                    .contentTransition(.interpolate)
                                    .symbolVariant(value > 0 ? .none : .slash)
                                    .frame(width: 20, height: 15, alignment: .leading)
                            } else {
                                Image(systemName: icon)
                                    .contentTransition(.interpolate)
                                    .opacity(value.isZero ? 0.6 : 1)
                                    .scaleEffect(value.isZero ? 0.85 : 1)
                                    .frame(width: 20, height: 15, alignment: .leading)
                            }
                        case .brightness:
                            Image(systemName: BrightnessSymbol(value))
                                .contentTransition(.interpolate)
                                .frame(width: 20, height: 15, alignment: .center)
                        case .backlight:
                            Image(systemName: value > 0.5 ? "light.max" : "light.min")
                                .contentTransition(.interpolate)
                                .frame(width: 20, height: 15, alignment: .center)
                        case .mic:
                            Image(systemName: "mic")
                                .symbolRenderingMode(.hierarchical)
                                .symbolVariant(value > 0 ? .none : .slash)
                                .contentTransition(.interpolate)
                                .frame(width: 20, height: 15, alignment: .center)
                        default:
                            EmptyView()
                    }
                }
                .foregroundStyle(.white)
                .symbolVariant(.fill)
                
                Text(Type2Name(type))
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .allowsTightening(true)
                    .contentTransition(.numericText())
            }
            .frame(width: 100 - (hoverAnimation ? 0 : 12) + gestureProgress / 2, height: vm.notchSize.height - (hoverAnimation ? 0 : 12), alignment: .leading)
            
            Rectangle()
                .fill(.black)
                .frame(width: vm.closedNotchSize.width - 20)
            
            HStack {
                if (type == .mic) {
                    Text(value.isZero ? "muted" : "unmuted")
                        .foregroundStyle(.gray)
                        .lineLimit(1)
                        .allowsTightening(true)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .contentTransition(.interpolate)
                } else {
                        HStack {
                        DraggableProgressBar(value: $value, onChange: { v in
                            if type == .volume {
                                VolumeManager.shared.setAbsolute(Float32(v))
                            } else if type == .brightness {
                                BrightnessManager.shared.setAbsolute(value: Float32(v))
                            }
                        })
                        if (type == .volume && value.isZero) {
                            Text("muted")
                                .font(.caption)
                                .fontWeight(.medium)
                                .foregroundStyle(.gray)
                                .lineLimit(1)
                                .allowsTightening(true)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
            }
            .padding(.trailing, 4)
            .frame(width: 100 - (hoverAnimation ? 0 : 12) + gestureProgress / 2, height: vm.closedNotchSize.height - (hoverAnimation ? 0 : 12), alignment: .center)
        }
        .frame(height: vm.closedNotchSize.height + (hoverAnimation ? 8 : 0), alignment: .center)
    }
    
    func SpeakerSymbol(_ value: CGFloat) -> String {
        switch(value) {
            case 0:
                return "speaker"
            case 0...0.3:
                return "speaker.wave.1"
            case 0.3...0.8:
                return "speaker.wave.2"
            case 0.8...1:
                return "speaker.wave.3"
            default:
                return "speaker.wave.2"
        }
    }
    
    func BrightnessSymbol(_ value: CGFloat) -> String {
        switch(value) {
            case 0...0.6:
                return "sun.min"
            case 0.6...1:
                return "sun.max"
            default:
                return "sun.min"
        }
    }
    
    func Type2Name(_ type: SneakContentType) -> String {
        switch(type) {
            case .volume:
                return "Volume"
            case .brightness:
                return "Brightness"
            case .backlight:
                return "Backlight"
            case .mic:
                return "Mic"
            default:
                return ""
        }
    }
}

#Preview {
    InlineHUD(type: .constant(.brightness), value: .constant(0.4), icon: .constant(""), hoverAnimation: .constant(false), gestureProgress: .constant(0))
        .padding(.horizontal, 8)
        .background(Color.black)
        .padding()
        .environmentObject(BoringViewModel())
}

// MARK: - Vertical pill HUD (floating slider at the side of the screen)


@MainActor
final class PillHUDModel: ObservableObject {
    @Published var type: SneakContentType = .volume
    @Published var value: CGFloat = 0
    @Published var visible: Bool = false
    @Published var outputDeviceName: String = ""
    /// Increments on every key press so the view can play a squish/bounce
    @Published var bump: Int = 0
    /// +1 when the level went up, -1 when it went down
    @Published var direction: CGFloat = 1
    /// True when the key was pressed but the level is already at 0% / 100%
    @Published var atLimit: Bool = false
}

@MainActor
final class PillHUDController {
    static let shared = PillHUDController()

    private let model = PillHUDModel()
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    static let pillSize = CGSize(width: 50, height: 210)
    private static let panelSize = CGSize(width: 110, height: 280)

    func show(type: SneakContentType, value: CGFloat) {
        let panel = panel ?? makePanel()
        self.panel = panel
        position(panel)

        if type == .volume { model.outputDeviceName = Self.currentOutputDeviceName() }
        let clamped = min(max(value, 0), 1)

        let old = model.value
        if clamped > old + 0.0001 { model.direction = 1 }
        else if clamped < old - 0.0001 { model.direction = -1 }
        else if clamped >= 0.999 { model.direction = 1 }
        else if clamped <= 0.001 { model.direction = -1 }
        model.atLimit = model.visible && model.type == type && abs(clamped - old) < 0.0001 && (clamped >= 0.999 || clamped <= 0.001)

        if !model.visible {
            // Snap the fill to the new value while hidden, then let the view spring in
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) {
                model.type = type
                model.value = clamped
            }
            if !panel.isVisible {
                // Only put the window on screen while the HUD is showing: an always-present window
                // keeps the menu bar from auto-hiding in full-screen apps.
                panel.orderFrontRegardless()
                DispatchQueue.main.async { [weak self] in self?.model.visible = true }
            } else {
                model.visible = true
            }
        } else if model.type != type {
            // Switching between volume / brightness / keyboard: crossfade the inside
            withAnimation(.smooth(duration: 0.35)) {
                model.type = type
                model.value = clamped
            }
            model.bump += 1
        } else {
            model.value = clamped
            model.bump += 1
        }

        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            guard let self, !Task.isCancelled else { return }
            self.model.visible = false
            try? await Task.sleep(for: .seconds(0.45))
            guard !Task.isCancelled else { return }
            self.panel?.orderOut(nil)
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .screenSaver
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let host = NSHostingView(rootView: PillHUDView(model: model))
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }

    private func position(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
        guard let frame = screen?.visibleFrame else { return }
        let rect = NSRect(
            x: frame.maxX - Self.panelSize.width,
            y: frame.midY - Self.panelSize.height / 2,
            width: Self.panelSize.width, height: Self.panelSize.height)
        if panel.frame != rect { panel.setFrame(rect, display: false) }
    }

    static func currentOutputDeviceName() -> String {
        var deviceID = kAudioObjectUnknown
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID) == noErr else { return "" }
        var name: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        address.mSelector = kAudioObjectPropertyName
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &name) == noErr,
              let cf = name?.takeRetainedValue() else { return "" }
        return cf as String
    }
}

struct PillHUDView: View {
    @ObservedObject var model: PillHUDModel

    private var size: CGSize { PillHUDController.pillSize }

    private var icon: String {
        switch model.type {
        case .brightness: return "sun.max.fill"
        case .backlight: return "light.max"
        default:
            let device = model.outputDeviceName.lowercased()
            if device.contains("airpods max") { return "airpodsmax" }
            if device.contains("airpods pro") { return "airpodspro" }
            if device.contains("airpods") { return "airpods" }
            if model.value <= 0.001 { return "speaker.slash.fill" }
            if model.value < 0.34 { return "speaker.wave.1.fill" }
            if model.value < 0.67 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        }
    }

    var body: some View {
        let fillHeight = size.height * model.value
        // Icon turns dark once the light fill reaches it
        let iconOnFill = fillHeight > 34

        ZStack(alignment: .bottom) {
            Rectangle().fill(Color.black.opacity(0.18))
            ZStack(alignment: .bottom) {
            Rectangle()
                .fill(Color.white.opacity(0.9))
                .frame(height: fillHeight)
                // a touch of overshoot so the fill feels springy
                .animation(.spring(response: 0.34, dampingFraction: 0.66), value: model.value)
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(iconOnFill ? Color.black : Color.white)
                .contentTransition(.symbolEffect(.replace.downUp))
                .symbolEffect(.bounce, options: .speed(1.4), value: model.bump)
                .animation(.smooth(duration: 0.2), value: iconOnFill)
                .animation(.spring(response: 0.3, dampingFraction: 0.6), value: icon)
                .frame(height: 22)
                .padding(.bottom, 16)
            }
            .frame(width: size.width, height: size.height, alignment: .bottom)
            .id(model.type)
            .transition(AnyTransition(.blurReplace).combined(with: .scale(scale: 0.92)))
        }
        .frame(width: size.width, height: size.height)
        .clipShape(Capsule(style: .continuous))
        .background(PillGlassBackground())
        .overlay(Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
        // Squish on every press; rubber-band stretch when pushing past 0% / 100%
        .keyframeAnimator(initialValue: Squish(), trigger: model.bump) { content, v in
            content.scaleEffect(x: v.sx, y: v.sy, anchor: model.direction > 0 ? .bottom : .top)
        } keyframes: { _ in
            let limit = model.atLimit
            let stretchY: CGFloat = limit ? 1.10 : 1.035
            let squeezeX: CGFloat = limit ? 0.90 : 0.96
            let settle: Spring = .bouncy(duration: limit ? 0.5 : 0.4, extraBounce: limit ? 0.25 : 0.15)
            KeyframeTrack(\.sy) {
                SpringKeyframe(stretchY, duration: limit ? 0.12 : 0.09, spring: .snappy)
                SpringKeyframe(1.0, duration: limit ? 0.55 : 0.4, spring: settle)
            }
            KeyframeTrack(\.sx) {
                SpringKeyframe(squeezeX, duration: limit ? 0.12 : 0.09, spring: .snappy)
                SpringKeyframe(1.0, duration: limit ? 0.55 : 0.4, spring: settle)
            }
        }
        .shadow(color: .black.opacity(0.35), radius: 12, y: 5)
        // Entrance: pops out of the edge like a bubble; exit: shrinks back in
        .scaleEffect(x: model.visible ? 1 : 0.55, y: model.visible ? 1 : 0.35, anchor: .center)
        .blur(radius: model.visible ? 0 : 8)
        .opacity(model.visible ? 1 : 0)
        .offset(x: model.visible ? 0 : 34)
        .animation(model.visible
                   ? .spring(response: 0.5, dampingFraction: 0.58)
                   : .spring(response: 0.38, dampingFraction: 0.9), value: model.visible)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct Squish {
    var sx: CGFloat = 1
    var sy: CGFloat = 1
}

/// Liquid Glass on macOS 26+, frosted material on older systems.
struct PillGlassBackground: View {
    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: Capsule(style: .continuous))
        } else {
            fallback
        }
        #else
        fallback
        #endif
    }

    private var fallback: some View {
        Capsule(style: .continuous).fill(.ultraThinMaterial)
    }
}
