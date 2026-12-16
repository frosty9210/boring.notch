//
//  BoringNotchXPCHelper.swift
//  BoringNotchXPCHelper
//
//  Created by Alexander on 2025-11-16.
//

import Foundation
import ApplicationServices
import IOKit
import CoreGraphics
import AppKit

class BoringNotchXPCHelper: NSObject, BoringNotchXPCHelperProtocol {
    
    @objc func isAccessibilityAuthorized(with reply: @escaping (Bool) -> Void) {
        reply(AXIsProcessTrusted())
    }

    @objc func requestAccessibilityAuthorization() {
        let options: CFDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    @objc func ensureAccessibilityAuthorization(_ promptIfNeeded: Bool, with reply: @escaping (Bool) -> Void) {
        if AXIsProcessTrusted() {
            reply(true)
            return
        }

        if promptIfNeeded {
            let options: CFDictionary = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            reply(AXIsProcessTrusted())
        }
    }
    
    private class KeyboardBrightnessClient {
        private static let keyboardID: UInt64 = 1
        private var clientInstance: NSObject?
        private let getSelector = NSSelectorFromString("brightnessForKeyboard:")
        private let setSelector = NSSelectorFromString("setBrightness:forKeyboard:")

        init() {
            var loaded = false
            let bundlePaths = [
                "/System/Library/PrivateFrameworks/CoreBrightness.framework",
                "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness"
            ]
            for path in bundlePaths where !loaded {
                if let bundle = Bundle(path: path) {
                    loaded = bundle.load()
                }
            }
            if loaded, let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type {
                clientInstance = cls.init()
            }
        }

        var isAvailable: Bool { clientInstance != nil }

        func currentBrightness() -> Float? {
            guard let clientInstance,
                  let fn: BrightnessGetter = methodIMP(on: clientInstance, selector: getSelector, as: BrightnessGetter.self)
            else { return nil }
            return fn(clientInstance, getSelector, Self.keyboardID)
        }

        func setBrightness(_ value: Float) -> Bool {
            guard let clientInstance,
                  let fn: BrightnessSetter = methodIMP(on: clientInstance, selector: setSelector, as: BrightnessSetter.self)
            else { return false }
            return fn(clientInstance, setSelector, value, Self.keyboardID).boolValue
        }

        private typealias BrightnessGetter = @convention(c) (NSObject, Selector, UInt64) -> Float
        private typealias BrightnessSetter = @convention(c) (NSObject, Selector, Float, UInt64) -> ObjCBool

        private func methodIMP<T>(on object: NSObject, selector: Selector, as type: T.Type) -> T? {
            guard let cls = object_getClass(object),
                  let method = class_getInstanceMethod(cls, selector)
            else { return nil }
            let imp = method_getImplementation(method)
            return unsafeBitCast(imp, to: type)
        }
    }

    private static let keyboardClient = KeyboardBrightnessClient()

    @objc func isKeyboardBrightnessAvailable(with reply: @escaping (Bool) -> Void) {
        reply(Self.keyboardClient.isAvailable)
    }

    @objc func currentKeyboardBrightness(with reply: @escaping (NSNumber?) -> Void) {
        reply(Self.keyboardClient.currentBrightness().map { NSNumber(value: $0) })
    }

    @objc func setKeyboardBrightness(_ value: Float, with reply: @escaping (Bool) -> Void) {
        reply(Self.keyboardClient.setBrightness(value))
    }
    // MARK: - Screen Brightness (moved from client app into helper)

    @objc func isScreenBrightnessAvailable(with reply: @escaping (Bool) -> Void) {
        var b: Float = 0
        reply(displayServicesGetBrightness(displayID: CGMainDisplayID(), out: &b) || ioServiceFor(displayID: CGMainDisplayID()) != nil)
    }

    @objc func currentScreenBrightness(with reply: @escaping (NSNumber?) -> Void) {
        var b: Float = 0
        if displayServicesGetBrightness(displayID: CGMainDisplayID(), out: &b) {
            reply(NSNumber(value: b))
            return
        }
        if let io = ioServiceFor(displayID: CGMainDisplayID()) {
            var level: Float = 0
            if IODisplayGetFloatParameter(io, 0, kIODisplayBrightnessKey as CFString, &level) == kIOReturnSuccess {
                IOObjectRelease(io)
                reply(NSNumber(value: level))
                return
            }
            IOObjectRelease(io)
        }
        reply(nil)
    }

    @objc func setScreenBrightness(_ value: Float, with reply: @escaping (Bool) -> Void) {
        let clamped = max(0, min(1, value))
        if displayServicesSetBrightness(displayID: CGMainDisplayID(), value: clamped) {
            reply(true)
            return
        }
        if let io = ioServiceFor(displayID: CGMainDisplayID()) {
            let ok = IODisplaySetFloatParameter(io, 0, kIODisplayBrightnessKey as CFString, clamped) == kIOReturnSuccess
            IOObjectRelease(io)
            reply(ok)
            return
        }
        reply(false)
    }

    // MARK: - Private helpers for DisplayServices / IOKit access
    private func displayServicesGetBrightness(displayID: CGDirectDisplayID, out: inout Float) -> Bool {
        guard let sym = dlsym(DisplayServicesHandle.handle, "DisplayServicesGetBrightness") else { return false }
        typealias Fn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
        let fn = unsafeBitCast(sym, to: Fn.self)
        var tmp: Float = 0
        let r = fn(displayID, &tmp)
        if r == 0 { out = tmp; return true }
        return false
    }

    private func displayServicesSetBrightness(displayID: CGDirectDisplayID, value: Float) -> Bool {
        guard let sym = dlsym(DisplayServicesHandle.handle, "DisplayServicesSetBrightness") else { return false }
        typealias Fn = @convention(c) (CGDirectDisplayID, Float) -> Int32
        let fn = unsafeBitCast(sym, to: Fn.self)
        return fn(displayID, value) == 0
    }

    private func ioServiceFor(displayID: CGDirectDisplayID) -> io_service_t? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"), &iterator) == kIOReturnSuccess else { return nil }
        defer { IOObjectRelease(iterator) }

        while case let service = IOIteratorNext(iterator), service != 0 {
            let info = IODisplayCreateInfoDictionary(service, 0).takeRetainedValue() as NSDictionary
            if let vendorID = info[kDisplayVendorID] as? UInt32,
               let productID = info[kDisplayProductID] as? UInt32,
               vendorID == CGDisplayVendorNumber(displayID),
               productID == CGDisplayModelNumber(displayID) {
                return service
            }
            IOObjectRelease(service)
        }
        return nil
    }

    // MARK: - Helper handle for private framework
    private enum DisplayServicesHandle {
        static let handle: UnsafeMutableRawPointer? = {
            let paths = [
                "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
                "/System/Library/PrivateFrameworks/DisplayServices.framework/Versions/Current/DisplayServices"
            ]
            for p in paths {
                if let h = dlopen(p, RTLD_LAZY) { return h }
            }
            return nil
        }()
    }
}


// MARK: - Apple Music "Playing Next" via Accessibility
//
// Music has no scripting access to its real queue, but its "Playing Next" sidebar is an
// accessibility table. Rows: "History" header, history (ends with the current song),
// optional "Queue" header + user-queued songs, "Continue Playing" header ("From …" button),
// then the songs Music will play after that. Each song row has a "More" menu with
// "Play Next" and "Remove from Queue", which is how the order is changed.

@_silgen_name("_AXUIElementCreateWithRemoteToken")
private func _AXUIElementCreateWithRemoteToken(_ data: CFData) -> Unmanaged<AXUIElement>?

private final class MusicUpNextReader {
    static let shared = MusicUpNextReader()
    let queue = DispatchQueue(label: "boringnotch.musicupnext")

    private var cachedPID: pid_t = 0
    private var window: AXUIElement?
    private var table: AXUIElement?
    private var headerIndex: Int = -1
    private var queueHeaderIndex: Int = -1
    /// (continue-header index, row count) at which we last saw there is no Queue section
    private var noQueueAt: (Int, Int)?

    struct Row {
        enum Kind { case track, continueHeader, queueHeader, otherHeader }
        let kind: Kind
        let title: String
        let subtitle: String
        let more: AXUIElement?
        var key: String { title + "\u{1F}" + subtitle }
    }

    private func attr(_ e: AXUIElement, _ a: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
    }
    private func kids(_ e: AXUIElement) -> [AXUIElement] { (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }

    // MARK: locate Music's window and the Playing Next table

    private func musicPID() -> pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").first?.processIdentifier
    }

    private func findWindow(pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.0)
        for w in (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
            if let t = findTable(in: w) { table = t; return w }
        }
        // Window on another Space (or full screen): reach it through a remote token.
        var token = Data(count: 20)
        token.replaceSubrange(0..<4, with: withUnsafeBytes(of: pid) { Data($0) })
        token.replaceSubrange(8..<12, with: withUnsafeBytes(of: Int32(0x636f636f)) { Data($0) })
        for id: UInt64 in 0..<1000 {
            token.replaceSubrange(12..<20, with: withUnsafeBytes(of: id) { Data($0) })
            guard let el = _AXUIElementCreateWithRemoteToken(token as CFData)?.takeRetainedValue(),
                  (attr(el, kAXRoleAttribute) as? String) == kAXWindowRole else { continue }
            AXUIElementSetMessagingTimeout(el, 1.0)
            if let t = findTable(in: el) { table = t; return el }
        }
        return nil
    }

    /// Window ▸ split group ▸ group "headerContainer" ▸ scroll area ▸ table "table".
    /// Only walks containers, never into lists, so it stays fast even with big playlists.
    private func findTable(in w: AXUIElement) -> AXUIElement? {
        let containers: Set<String> = [kAXSplitGroupRole, kAXGroupRole, kAXScrollAreaRole]
        func walk(_ e: AXUIElement, _ d: Int) -> AXUIElement? {
            if d > 6 { return nil }
            for c in kids(e) {
                var values: CFArray?
                let names = [kAXRoleAttribute, kAXIdentifierAttribute] as CFArray
                guard AXUIElementCopyMultipleAttributeValues(c, names, [], &values) == .success,
                      let v = values as? [AnyObject], v.count == 2, let role = v[0] as? String else { continue }
                let ident = v[1] as? String
                if role == kAXTableRole {
                    if ident == "table",
                       let sa = attr(c, kAXParentAttribute), CFGetTypeID(sa) == AXUIElementGetTypeID(),
                       let g = attr(sa as! AXUIElement, kAXParentAttribute), CFGetTypeID(g) == AXUIElementGetTypeID(),
                       (attr(g as! AXUIElement, kAXIdentifierAttribute) as? String) == "headerContainer" { return c }
                    continue
                }
                if containers.contains(role), ident != "sidebarScroller", let t = walk(c, d + 1) { return t }
            }
            return nil
        }
        return walk(w, 0)
    }

    private func currentTable() -> AXUIElement? {
        guard AXIsProcessTrusted(), let pid = musicPID() else { return nil }
        if pid != cachedPID { window = nil; table = nil; headerIndex = -1; queueHeaderIndex = -1; noQueueAt = nil; cachedPID = pid }
        if let t = table, attr(t, kAXRoleAttribute) != nil { return t }
        table = nil
        if let w = window, attr(w, kAXRoleAttribute) != nil, let t = findTable(in: w) { table = t; return t }
        window = findWindow(pid: pid)   // also sets `table`
        return window == nil ? nil : table
    }

    // MARK: rows

    /// Song rows: [title text, "Artist — Album" text, More button].
    /// Header rows: [name text, "From …" button (Continue Playing only), Clear button].
    private func parse(_ row: AXUIElement) -> Row {
        guard let cell = kids(row).first else { return Row(kind: .otherHeader, title: "", subtitle: "", more: nil) }
        let ch = kids(cell)
        let names = [kAXRoleAttribute, kAXIdentifierAttribute, kAXValueAttribute, kAXTitleAttribute] as CFArray
        func info(_ i: Int) -> [AnyObject]? {
            guard i < ch.count else { return nil }
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(ch[i], names, [], &values) == .success,
                  let v = values as? [AnyObject], v.count == 4 else { return nil }
            return v
        }
        let first = info(0)
        let title = (first?[2] as? String) ?? ""
        guard let second = info(1) else { return Row(kind: .otherHeader, title: title, subtitle: "", more: nil) }
        if (second[0] as? String) == kAXStaticTextRole, ch.count >= 3 {
            return Row(kind: .track, title: title, subtitle: (second[2] as? String) ?? "", more: ch[ch.count - 1])
        }
        if (second[1] as? String) == "from" {
            return Row(kind: .continueHeader, title: title, subtitle: (second[3] as? String) ?? "", more: nil)
        }
        return Row(kind: title == "Queue" ? .queueHeader : .otherHeader, title: title, subtitle: "", more: nil)
    }

    /// Cheap check: is this row a header, and which one (reads only the second child's role/id).
    private func headerKind(_ row: AXUIElement) -> Row.Kind {
        guard let cell = kids(row).first else { return .otherHeader }
        let ch = kids(cell)
        guard ch.count >= 2 else { return .otherHeader }
        var values: CFArray?
        let names = [kAXRoleAttribute, kAXIdentifierAttribute] as CFArray
        guard AXUIElementCopyMultipleAttributeValues(ch[1], names, [], &values) == .success,
              let v = values as? [AnyObject], v.count == 2 else { return .otherHeader }
        if (v[0] as? String) == kAXStaticTextRole, ch.count >= 3 { return .track }
        if (v[1] as? String) == "from" { return .continueHeader }
        return (attr(ch[0], kAXValueAttribute) as? String) == "Queue" ? .queueHeader : .otherHeader
    }

    /// Index of the "Queue" header above the Continue Playing header `h`, or nil if there is none.
    private func findQueueHeader(_ rows: [AXUIElement], table: AXUIElement, above h: Int) -> Int? {
        if let n = noQueueAt, n.0 == h, n.1 == rows.count { return nil }
        if queueHeaderIndex >= 0 {
            for d in [0, 1, -1, 2, -2] {
                let q = queueHeaderIndex + d
                if q >= 0 && q < h && headerKind(rows[q]) == .queueHeader { queueHeaderIndex = q; return q }
            }
        }
        for r in (attr(table, kAXVisibleRowsAttribute) as? [AXUIElement]) ?? [] {
            guard let q = rows.firstIndex(where: { CFEqual($0, r) }), q < h else { continue }
            if headerKind(r) == .queueHeader { queueHeaderIndex = q; noQueueAt = nil; return q }
        }
        var i = h - 1
        while i >= 0 {
            let k = headerKind(rows[i])
            if k == .queueHeader { queueHeaderIndex = i; noQueueAt = nil; return i }
            if k != .track { break }
            i -= 1
        }
        queueHeaderIndex = -1
        noQueueAt = (h, rows.count)
        return nil
    }

    private func findContinueHeader(_ rows: [AXUIElement], table: AXUIElement) -> Int? {
        func isHeader(_ i: Int) -> Bool { i >= 0 && i < rows.count && parse(rows[i]).kind == .continueHeader }
        if headerIndex >= 0 { for d in [0, 1, 2, -1, -2, 3, 4, -3] where isHeader(headerIndex + d) { headerIndex += d; return headerIndex } }
        for r in (attr(table, kAXVisibleRowsAttribute) as? [AXUIElement]) ?? [] where parse(r).kind == .continueHeader {
            if let i = rows.firstIndex(where: { CFEqual($0, r) }) { headerIndex = i; return i }
        }
        for i in rows.indices where isHeader(i) { headerIndex = i; return i }
        headerIndex = -1
        return nil
    }

    /// Up-next songs in play order: user-queued ones first, then "Continue Playing".
    func read(currentTitle: String, limit: Int) -> (from: String, tracks: [Row])? {
        guard let table = currentTable() else { return nil }
        let rows = (attr(table, kAXRowsAttribute) as? [AXUIElement]) ?? []
        guard let h = findContinueHeader(rows, table: table) else {
            // No "Continue Playing" section: maybe only queued songs (or nothing).
            return ("", [])
        }
        let header = parse(rows[h])
        var queued: [Row] = []
        if let q = findQueueHeader(rows, table: table, above: h), q + 1 < h {
            queued = rows[(q + 1)..<h].map(parse).filter { $0.kind == .track }
        }
        var upcoming: [Row] = []
        var j = h + 1
        while j < rows.count && queued.count + upcoming.count < limit {
            let r = parse(rows[j])
            if r.kind == .track { upcoming.append(r) }
            j += 1
        }
        var from = header.subtitle
        if from.hasPrefix("From ") { from.removeFirst(5) }
        return (from, queued + upcoming)
    }

    // MARK: actions

    private func press(_ more: AXUIElement, item title: String) -> Bool {
        AXUIElementSetMessagingTimeout(more, 0.25)
        _ = AXUIElementPerformAction(more, kAXPressAction as CFString)
        for _ in 0..<30 {
            usleep(40_000)
            func findMenu(_ e: AXUIElement, _ d: Int) -> AXUIElement? {
                if d > 3 { return nil }
                if (attr(e, kAXRoleAttribute) as? String) == kAXMenuRole { return e }
                for c in kids(e) { if let m = findMenu(c, d + 1) { return m } }
                return nil
            }
            guard let menu = findMenu(more, 0) else { continue }
            if let item = kids(menu).first(where: { (attr($0, kAXTitleAttribute) as? String) == title }) {
                _ = AXUIElementPerformAction(item, kAXPressAction as CFString)
                usleep(120_000)
                return true
            }
            _ = AXUIElementPerformAction(menu, kAXCancelAction as CFString)
            return false
        }
        return false
    }

    /// Re-reads until `condition` holds (Music updates its list a moment after a command).
    private func waitFor(currentTitle: String, limit: Int, _ condition: ([Row]) -> Bool) -> [Row]? {
        for _ in 0..<15 {
            if let list = read(currentTitle: currentTitle, limit: limit), condition(list.tracks) { return list.tracks }
            usleep(120_000)
        }
        return nil
    }

    /// Puts `keys` (title␟subtitle) at the very front of Up Next, in that order.
    func reorder(_ keys: [String], currentTitle: String) -> Bool {
        let limit = 60
        for key in keys.reversed() {
            guard let before = read(currentTitle: currentTitle, limit: limit)?.tracks,
                  let original = before.firstIndex(where: { $0.key == key }) else { return false }
            if original == 0 && key == keys.first && keys.count == 1 { continue }
            let count = before.filter { $0.key == key }.count
            guard let more = before[original].more, press(more, item: "Play Next") else { return false }
            // Wait until the copy is in (one more occurrence, sitting first), then remove the original.
            guard let after = waitFor(currentTitle: currentTitle, limit: limit + 1, {
                $0.first?.key == key && $0.filter { $0.key == key }.count == count + 1
            }) else { return false }
            guard let dup = after.indices.dropFirst().first(where: { after[$0].key == key }),
                  let dupMore = after[dup].more, press(dupMore, item: "Remove from Queue") else { return false }
            _ = waitFor(currentTitle: currentTitle, limit: limit, { $0.filter { $0.key == key }.count == count })
        }
        return true
    }

    func remove(_ key: String, currentTitle: String) -> Bool {
        guard let list = read(currentTitle: currentTitle, limit: 200),
              let row = list.tracks.first(where: { $0.key == key }), let more = row.more else { return false }
        return press(more, item: "Remove from Queue")
    }
}

extension BoringNotchXPCHelper {
    @objc func musicUpNext(_ currentTitle: String, limit: Int, with reply: @escaping (String?) -> Void) {
        MusicUpNextReader.shared.queue.async {
            guard let result = MusicUpNextReader.shared.read(currentTitle: currentTitle, limit: limit) else { reply(nil); return }
            let rs = "\u{1E}", us = "\u{1F}"
            reply(([result.from] + result.tracks.map { $0.title + us + $0.subtitle }).joined(separator: rs))
        }
    }

    @objc func musicUpNextReorder(_ keys: [String], currentTitle: String, with reply: @escaping (Bool) -> Void) {
        MusicUpNextReader.shared.queue.async { reply(MusicUpNextReader.shared.reorder(keys, currentTitle: currentTitle)) }
    }

    @objc func musicUpNextRemove(_ key: String, currentTitle: String, with reply: @escaping (Bool) -> Void) {
        MusicUpNextReader.shared.queue.async { reply(MusicUpNextReader.shared.remove(key, currentTitle: currentTitle)) }
    }
}
