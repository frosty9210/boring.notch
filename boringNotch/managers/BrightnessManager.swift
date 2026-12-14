//  BrightnessManager.swift
//  boringNotch
//
//  Created by JeanLouis on 08/22/24.

import AppKit

final class BrightnessManager: ObservableObject {
	static let shared = BrightnessManager()

	@Published private(set) var rawBrightness: Float = 0
	@Published private(set) var animatedBrightness: Float = 0
	@Published private(set) var lastChangeAt: Date = .distantPast

	private let visibleDuration: TimeInterval = 1.2
	private let client = XPCHelperClient.shared

	private init() { refresh() }

	var shouldShowOverlay: Bool { Date().timeIntervalSince(lastChangeAt) < visibleDuration }

	func refresh() {
		Task { @MainActor in
			if let current = await client.currentScreenBrightness() {
				publish(brightness: current, touchDate: false)
			}
		}
	}

	private var localTarget: Float = 0
	private var lastLocalChange: Date = .distantPast

	@MainActor func setRelative(delta: Float) {
		// During rapid presses build on our own last target instead of re-reading hardware,
		// so the level never jumps backwards while a previous write is still in flight.
		if Date().timeIntervalSince(lastLocalChange) < 1.0 {
			apply(base: localTarget, delta: delta)
		} else {
			lastLocalChange = Date()
			localTarget = rawBrightness
			Task { @MainActor in
				let base = await client.currentScreenBrightness() ?? rawBrightness
				apply(base: base, delta: delta)
			}
		}
	}

	@MainActor private func apply(base: Float, delta: Float) {
		let target = max(0, min(1, base + delta))
		localTarget = target
		lastLocalChange = Date()
		BoringViewCoordinator.shared.toggleSneakPeek(status: true, type: .brightness, value: CGFloat(target))
		// Fade the hardware level to the target instead of jumping (like macOS does)
		let from = rampLevel ?? base
		rampTask?.cancel()
		rampTask = Task { @MainActor in
			let steps = 14
			let duration: Double = 0.26
			for i in 1...steps {
				if Task.isCancelled { return }
				let p = Double(i) / Double(steps)
				let eased = Float(1 - pow(1 - p, 3)) // ease-out cubic
				let level = from + (target - from) * eased
				self.rampLevel = level
				_ = await client.setScreenBrightness(level)
				try? await Task.sleep(for: .seconds(duration / Double(steps)))
			}
			self.rampLevel = nil
			publish(brightness: target, touchDate: true)
		}
	}

	private var rampTask: Task<Void, Never>?
	/// Level currently being faded through, so a new press continues from where the fade is
	private var rampLevel: Float?

	func setAbsolute(value: Float) {
		let clamped = max(0, min(1, value))
		Task { @MainActor in
			let ok = await client.setScreenBrightness(clamped)
			if ok {
				publish(brightness: clamped, touchDate: true)
			} else {
				refresh()
			}
		}
	}

	private func publish(brightness: Float, touchDate: Bool) {
		DispatchQueue.main.async {
			if self.rawBrightness != brightness || touchDate {
				if touchDate { self.lastChangeAt = Date() }
				self.rawBrightness = brightness
				self.animatedBrightness = brightness
			}
		}
	}
}

// (DisplayServices helpers moved into XPC helper)

// MARK: - Keyboard Backlight Controller
final class KeyboardBacklightManager: ObservableObject {
	static let shared = KeyboardBacklightManager()

	@Published private(set) var rawBrightness: Float = 0
	@Published private(set) var lastChangeAt: Date = .distantPast

	private let visibleDuration: TimeInterval = 1.2
	private let client = XPCHelperClient.shared

	private init() { refresh() }

	var shouldShowOverlay: Bool { Date().timeIntervalSince(lastChangeAt) < visibleDuration }

	func refresh() {
		Task { @MainActor in
			if let current = await client.currentKeyboardBrightness() {
				publish(brightness: current, touchDate: false)
			}
		}
	}

	private var localTarget: Float = 0
	private var lastLocalChange: Date = .distantPast

	@MainActor func setRelative(delta: Float) {
		// During rapid presses build on our own last target instead of re-reading hardware,
		// so the level never jumps backwards while a previous write is still in flight.
		if Date().timeIntervalSince(lastLocalChange) < 1.0 {
			apply(base: localTarget, delta: delta)
		} else {
			lastLocalChange = Date()
			localTarget = rawBrightness
			Task { @MainActor in
				let base = await client.currentKeyboardBrightness() ?? rawBrightness
				apply(base: base, delta: delta)
			}
		}
	}

	@MainActor private func apply(base: Float, delta: Float) {
		let target = max(0, min(1, base + delta))
		localTarget = target
		lastLocalChange = Date()
		BoringViewCoordinator.shared.toggleSneakPeek(status: true, type: .backlight, value: CGFloat(target))
		// Fade the hardware level to the target instead of jumping (like macOS does)
		let from = rampLevel ?? base
		rampTask?.cancel()
		rampTask = Task { @MainActor in
			let steps = 14
			let duration: Double = 0.26
			for i in 1...steps {
				if Task.isCancelled { return }
				let p = Double(i) / Double(steps)
				let eased = Float(1 - pow(1 - p, 3)) // ease-out cubic
				let level = from + (target - from) * eased
				self.rampLevel = level
				_ = await client.setKeyboardBrightness(level)
				try? await Task.sleep(for: .seconds(duration / Double(steps)))
			}
			self.rampLevel = nil
			publish(brightness: target, touchDate: true)
		}
	}

	private var rampTask: Task<Void, Never>?
	/// Level currently being faded through, so a new press continues from where the fade is
	private var rampLevel: Float?

	func setAbsolute(value: Float) {
		let clamped = max(0, min(1, value))
		Task { @MainActor in
			let ok = await client.setKeyboardBrightness(clamped)
			if ok {
				publish(brightness: clamped, touchDate: true)
			} else {
				refresh()
			}
		}
	}

	private func publish(brightness: Float, touchDate: Bool) {
		DispatchQueue.main.async {
			if self.rawBrightness != brightness || touchDate {
				if touchDate { self.lastChangeAt = Date() }
				self.rawBrightness = brightness
			}
		}
	}
}

