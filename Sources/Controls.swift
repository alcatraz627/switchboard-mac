// Controls.swift
// The Controls tab: sound output, display brightness, Wi-Fi and Bluetooth in
// one place, so the separate menu bar items for each can be hidden. Every
// control talks to macOS directly (CoreAudio, DisplayServices, CoreWLAN,
// IOBluetooth); nothing needs installing.

import AppKit
import AudioToolbox
import CoreAudio
import CoreLocation
import CoreWLAN
import IOBluetooth
import SwiftUI

// ── Sound: CoreAudio ────────────────────────────────────────────────────────

enum AudioOut {
    struct Device: Identifiable, Equatable {
        let id: AudioDeviceID
        let name: String
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    /// One device can have separate input and output controls.
    static func devices(_ scope: AudioObjectPropertyScope) -> [Device] {
        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var streams = address(kAudioDevicePropertyStreams, scope)
            var n: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &n) == noErr, n > 0 else { return nil }
            var nameAddr = address(kAudioObjectPropertyName)
            var name: Unmanaged<CFString>?
            var ns = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id, &nameAddr, 0, nil, &ns, &name) == noErr, let n = name else { return nil }
            return Device(id: id, name: n.takeRetainedValue() as String)
        }
    }

    static func current(_ selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        var addr = address(selector)
        var id: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr ? id : nil
    }

    static func select(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> Bool {
        var addr = address(selector)
        var v = id
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil,
                                          UInt32(MemoryLayout<AudioDeviceID>.size), &v) == noErr
    }

    /// 0...1, or nil for a device whose volume macOS cannot set (HDMI, some docks).
    static func volume(_ id: AudioDeviceID, _ scope: AudioObjectPropertyScope) -> Float? {
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope)
        var writable = DarwinBoolean(false)
        guard AudioObjectHasProperty(id, &addr), AudioObjectIsPropertySettable(id, &addr, &writable) == noErr, writable.boolValue else { return nil }
        var v: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func setVolume(_ id: AudioDeviceID, _ scope: AudioObjectPropertyScope, _ value: Float) -> Bool {
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope)
        var v = Float32(min(max(value, 0), 1))
        return AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &v) == noErr
    }

    static func muted(_ id: AudioDeviceID, _ scope: AudioObjectPropertyScope) -> Bool? {
        var addr = address(kAudioDevicePropertyMute, scope)
        var writable = DarwinBoolean(false)
        guard AudioObjectHasProperty(id, &addr), AudioObjectIsPropertySettable(id, &addr, &writable) == noErr, writable.boolValue else { return nil }
        var v: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &v) == noErr ? v != 0 : nil
    }

    static func setMuted(_ id: AudioDeviceID, _ scope: AudioObjectPropertyScope, _ on: Bool) -> Bool {
        var addr = address(kAudioDevicePropertyMute, scope)
        var v: UInt32 = on ? 1 : 0
        return AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v) == noErr
    }
}

// ── Display: DisplayServices (no direct monitor commands) ────────────────────

enum Brightness {
    private typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
    // Use only the same bounded brightness property macOS exposes to its menu.
    private static let lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let getFn: GetFn? = lib.flatMap { dlsym($0, "DisplayServicesGetBrightness") }.map { unsafeBitCast($0, to: GetFn.self) }
    private static let setFn: SetFn? = lib.flatMap { dlsym($0, "DisplayServicesSetBrightness") }.map { unsafeBitCast($0, to: SetFn.self) }

    private typealias CanFn = @convention(c) (CGDirectDisplayID) -> Bool
    private static let can: CanFn? = lib.flatMap { dlsym($0, "DisplayServicesCanChangeBrightness") }.map { unsafeBitCast($0, to: CanFn.self) }

    static func get(_ id: CGDirectDisplayID) -> Float? {
        var v: Float = 0
        guard CGDisplayIsOnline(id) != 0, can?(id) == true, setFn != nil,
              getFn?(id, &v) == 0, (0...1).contains(v) else { return nil }
        return v
    }

    static func set(_ id: CGDirectDisplayID, _ v: Float) -> Bool {
        guard get(id) != nil, v.isFinite else { return false }
        return setFn?(id, min(max(v, 0.02), 1)) == 0
    }

    static func screens() -> [LightLevel] {
        var n: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &n) == .success, n > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(n))
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &n) == .success else { return [] }
        let displays = NSScreen.screens
        return ids.prefix(Int(n)).enumerated().map { i, id in
            let screen = displays.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }
            let builtIn = CGDisplayIsBuiltin(id) != 0
            let title = screen?.localizedName ?? "Display"
            let duplicate = displays.filter { $0.localizedName == title }.count > 1
            let name = builtIn ? "Built-in display" : title + (duplicate || screen == nil ? " \(i+1)" : "")
            return LightLevel(id: .screen(id), name: name, value: get(id), builtIn: builtIn)
        }
    }
}

/// Private selectors may disappear or change signature with a system update.
/// Resolve the complete read/write pair before offering a control.
private func systemClient(_ framework: String, _ name: String, _ signatures: [String: String]) -> NSObject? {
    guard dlopen("/System/Library/PrivateFrameworks/\(framework).framework/\(framework)", RTLD_LAZY) != nil,
          let cls = NSClassFromString(name) as? NSObject.Type else { return nil }
    for (key, signature) in signatures {
        guard let m = class_getInstanceMethod(cls, NSSelectorFromString(key)),
              let encoding = method_getTypeEncoding(m), String(cString: encoding) == signature else { return nil }
    }
    return cls.init()
}

enum AirMode: Int, CaseIterable {
    case off, contacts, everyone
    var title: String { ["Off", "Contacts", "Everyone"][rawValue] }
}

private enum Sharing {
    static let client: NSObject? = {
        guard let o = systemClient("Sharing", "SFAirDropDiscoveryController", [
            "discoverableMode": "q16@0:8", "setDiscoverableMode:": "v24@0:8q16",
            "discoverableModeToString:": "@24@0:8q16"]) else { return nil }
        let s = NSSelectorFromString("discoverableModeToString:")
        let label = unsafeBitCast(o.method(for: s), to: (@convention(c) (AnyObject, Selector, Int) -> Unmanaged<NSString>?).self)
        for (i, expected) in ["Off", "Contacts Only", "Everyone"].enumerated() {
            guard label(o, s, i)?.takeUnretainedValue() as String? == expected else { return nil }
        }
        return o
    }()

    /// Who can send files, as macOS saved it. macOS lets any app read this, and only its own settings change it.
    static func saved() -> AirMode? {
        switch UserDefaults.standard.persistentDomain(forName: "com.apple.sharingd")?["DiscoverableMode"] as? String {
        case "Off": return .off
        case "Contacts Only", "ContactsOnly": return .contacts
        case "Everyone": return .everyone
        default: return nil
        }
    }

    static func read() -> AirMode? {
        guard let o = client else { return nil }
        let s = NSSelectorFromString("discoverableMode")
        let get = unsafeBitCast(o.method(for: s), to: (@convention(c) (AnyObject, Selector) -> Int).self)
        // An inaccessible controller can return zero even while the saved mode is Everyone.
        guard let mode = AirMode(rawValue: get(o, s)), mode == saved() else { return nil }
        return mode
    }

    static func set(_ mode: AirMode) -> Bool {
        guard read() != nil, let o = client else { return false }
        let s = NSSelectorFromString("setDiscoverableMode:")
        unsafeBitCast(o.method(for: s), to: (@convention(c) (AnyObject, Selector, Int) -> Void).self)(o, s, mode.rawValue)
        return true
    }
}

private enum Backlight {
    static let client = systemClient("CoreBrightness", "KeyboardBrightnessClient", [
        "copyKeyboardBacklightIDs": "@16@0:8", "brightnessForKeyboard:": "f24@0:8Q16",
        "setBrightness:forKeyboard:": "B28@0:8f16Q20"])
    /// Whether macOS is keeping the light off, as it does in a bright room or when nobody types. It ignores a new level then.
    private static func held(_ o: NSObject, _ id: UInt64) -> Bool {
        let s = NSSelectorFromString("isBacklightSuppressedOnKeyboard:")
        guard let m = class_getInstanceMethod(type(of: o), s), let e = method_getTypeEncoding(m), String(cString: e) == "B24@0:8Q16" else { return false }
        return unsafeBitCast(o.method(for: s), to: (@convention(c) (AnyObject, Selector, UInt64) -> Bool).self)(o, s, id)
    }

    static func keyboards() -> [LightLevel] {
        guard let o = client, let ids = o.perform(NSSelectorFromString("copyKeyboardBacklightIDs"))?.takeRetainedValue() as? [NSNumber] else { return [] }
        let s = NSSelectorFromString("brightnessForKeyboard:")
        let get = unsafeBitCast(o.method(for: s), to: (@convention(c) (AnyObject, Selector, UInt64) -> Float).self)
        return ids.enumerated().map { i, n in
            let v = get(o, s, n.uint64Value), held = held(o, n.uint64Value)
            return LightLevel(id: .keyboard(n.uint64Value), name: ids.count == 1 ? "Keyboard" : "Keyboard \(i+1)",
                              value: (0...1).contains(v) && !held ? v : nil, held: held)
        }
    }

    static func set(_ id: UInt64, _ v: Float) -> Bool {
        guard let o = client, (0...1).contains(v) else { return false }
        let s = NSSelectorFromString("setBrightness:forKeyboard:")
        return unsafeBitCast(o.method(for: s), to: (@convention(c) (AnyObject, Selector, Float, UInt64) -> Bool).self)(o, s, v, id)
    }
}

@_silgen_name("IOBluetoothPreferenceGetControllerPowerState") private func btGetPower() -> Int32
@_silgen_name("IOBluetoothPreferenceSetControllerPowerState") private func btSetPower(_ state: Int32)

struct BTDevice: Identifiable, Equatable {
    let id: String
    let name: String
    var connected: Bool
}

enum AudioSide: String {
    case output, input
    var scope: AudioObjectPropertyScope { self == .input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput }
    var selector: AudioObjectPropertySelector { self == .input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice }
}

struct SoundPath: Equatable {
    var devices: [AudioOut.Device] = []
    var id: AudioDeviceID?
    var level: Float?
    var muted: Bool?
    static func read(_ side: AudioSide) -> Self {
        let id = AudioOut.current(side.selector)
        let level = id.flatMap { AudioOut.volume($0, side.scope) }
        return Self(devices: AudioOut.devices(side.scope), id: id,
                    level: level.flatMap { (0...1).contains($0) ? $0 : nil },
                    muted: id.flatMap { AudioOut.muted($0, side.scope) })
    }
}

struct LightLevel: Identifiable, Equatable {
    enum ID: Hashable { case screen(UInt32), keyboard(UInt64) }
    let id: ID
    let name: String
    var value: Float?
    var builtIn = false
    var held = false
    var keyboard: Bool { if case .keyboard = id { return true }; return false }
}

struct MacControls: Equatable {
    var output = SoundPath(), input = SoundPath()
    var levels: [LightLevel] = []
    var wifi: Bool?, ssid: String?, location = false
    var bluetooth: Bool?, devices: [BTDevice]?
    var air: AirMode?, dark: Bool?
    /// Shown when the choice itself belongs to System Settings on this Mac.
    var airSaved: AirMode?

    subscript(side: AudioSide) -> SoundPath {
        get { side == .input ? input : output }
        set { if side == .input { input = newValue } else { output = newValue } }
    }

    static func read(_ list: Bool) -> Self {
        let wifi = CWWiFiClient.shared().interface()
        let power = btGetPower()
        var devices: [BTDevice]?
        if list && power == 1 {
            devices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice])?.compactMap {
                guard let address = $0.addressString else { return nil }
                return BTDevice(id: address, name: $0.name ?? "Unnamed device", connected: $0.isConnected())
            }.sorted { ($0.connected ? 0 : 1, $0.name) < ($1.connected ? 0 : 1, $1.name) }
        }
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]).map { $0 == .darkAqua }
        return Self(output: .read(.output), input: .read(.input), levels: Brightness.screens() + Backlight.keyboards(),
                    wifi: wifi?.powerOn(), ssid: wifi?.ssid(), location: [.authorizedAlways, .authorized].contains(CLLocationManager().authorizationStatus),
                    bluetooth: power == 0 || power == 1 ? power == 1 : nil, devices: devices, air: Sharing.read(), dark: dark, airSaved: Sharing.saved())
    }
}

/// A reply of “success” is only a receipt. Check the same device again before clearing the wait.
enum ControlChange {
    case route(AudioSide, UInt32), volume(AudioSide, UInt32, Float), mute(AudioSide, UInt32, Bool)
    case light(LightLevel.ID, Float), wifi(Bool), bluetooth(Bool), connect(BTDevice), air(AirMode), dark(Bool)

    var key: String {
        switch self {
        case .route(let side, _), .volume(let side, _, _), .mute(let side, _, _): return side.rawValue
        case .light(let id, _): return "light-\(id)"
        case .wifi: return "wifi"
        case .bluetooth: return "bluetooth"
        case .connect(let d): return d.id
        case .air: return "air"
        case .dark: return "dark"
        }
    }

    var failure: String {
        switch self {
        case .route: return "Audio device didn’t switch."
        case .volume: return "Volume didn’t change. Check the device."
        case .mute: return "Mute didn’t change. Check the device."
        case .light: return "Brightness didn’t change."
        case .wifi: return "Wi-Fi didn’t switch."
        case .bluetooth: return "Bluetooth didn’t switch."
        case .connect(let d): return "\(d.name) didn’t \(d.connected ? "disconnect" : "connect")."
        case .air: return "Couldn’t confirm AirDrop. Check System Settings."
        case .dark: return "Appearance didn’t switch. Check Automation access for System Events."
        }
    }

    func matches(_ mac: MacControls) -> Bool {
        func close(_ a: Float?, _ b: Float) -> Bool { a.map { abs($0-b) < 0.009 } ?? false }
        switch self {
        case let .route(s, id): return mac[s].id == id
        case let .volume(s, id, v): return mac[s].id == id && close(mac[s].level, v)
        case let .mute(s, id, v): return mac[s].id == id && mac[s].muted == v
        case let .light(id, v): return close(mac.levels.first { $0.id == id }?.value, v)
        case let .wifi(v): return mac.wifi == v
        case let .bluetooth(v): return mac.bluetooth == v
        case let .connect(d): return mac.devices?.first { $0.id == d.id }?.connected == !d.connected
        case let .air(v): return mac.air == v
        case let .dark(v): return mac.dark == v
        }
    }

    func perform() -> Bool {
        guard !Front.quiet else { return false }
        switch self {
        case let .route(side, id): return AudioOut.select(id, side.selector)
        case let .volume(side, id, v): return AudioOut.current(side.selector) == id && AudioOut.setVolume(id, side.scope, v)
        case let .mute(side, id, v): return AudioOut.current(side.selector) == id && AudioOut.setMuted(id, side.scope, v)
        case let .light(.screen(id), v): return Brightness.set(id, v)
        case let .light(.keyboard(id), v): return Backlight.set(id, v)
        case let .wifi(on):
            guard let wifi = CWWiFiClient.shared().interface() else { return false }
            do { try wifi.setPower(on); return true } catch { return false }
        case let .bluetooth(on): btSetPower(on ? 1 : 0); return true
        case let .connect(d):
            guard let dev = IOBluetoothDevice(addressString: d.id) else { return false }
            return (d.connected ? dev.closeConnection() : dev.openConnection()) == kIOReturnSuccess
        case let .air(mode): return Sharing.set(mode)
        case let .dark(on):
            return Services.run("/usr/bin/osascript", ["-e", "tell application \"System Events\" to set dark mode of appearance preferences to \(on ? "true" : "false")"], timeout: 30).ok
        }
    }
}

final class ControlsStore: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var mac = MacControls()
    @Published private(set) var loaded = false
    @Published var failures: [String: String] = [:]
    @Published private(set) var busy: Set<String> = []
    private var location: CLLocationManager?
    private var didList = false
    private var listing = false
    var listRequested: Bool { listing }
    private var remembered: [LightLevel.ID: Float] = [:]
    private let read: (Bool) -> MacControls
    private let write: (ControlChange) -> Bool
    let simulated: Bool

    override init() {
        read = MacControls.read
        write = { $0.perform() }
        simulated = false
        super.init()
    }

    init(read: @escaping (Bool) -> MacControls, write: @escaping (ControlChange) -> Bool) {
        self.read = read
        self.write = write
        simulated = true
        super.init()
        load()
    }

    func load(devices: Bool = true) {
        listing = (listing || devices) && !Visibility.sectionHidden("controls", "Bluetooth")
        let next = read(listing)
        if next != mac || listing != didList {
            didList = listing
            mac = next
        }
        if !loaded { loaded = true }
    }

    func change(_ change: ControlChange) {
        let key = change.key
        guard !busy.contains(key) else { return }
        if case .connect = change, busy.contains("bluetooth") { return }
        failures[key] = nil
        busy.insert(key)
        let subject: String?
        switch change {
        case .light(let id, _): subject = mac.levels.first { $0.id == id }?.name
        case .mute(.input, _, _), .volume(.input, _, _): subject = "Microphone"
        default: subject = nil
        }
        func finish(_ accepted: Bool) {
            self.load(devices: false)
            self.busy.remove(key)
            if !accepted || !change.matches(self.mac) {
                self.failures[key] = (subject.map { $0 + " · " } ?? "") + change.failure
            }
        }
        func settle(_ accepted: Bool) {
            if !accepted { finish(false); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { finish(true) }
        }
        if simulated { finish(write(change)); return }
        switch change {
        case .connect, .dark, .wifi:
            DispatchQueue.global(qos: .userInitiated).async {
                let ok = self.write(change)
                DispatchQueue.main.async { settle(ok) }
            }
        case .bluetooth, .air, .route: settle(write(change))
        default: finish(write(change))
        }
    }

    func dim(_ l: LightLevel) {
        guard let v = l.value else { return }
        let low: Float = l.keyboard ? 0 : 0.02
        if v > low + 0.005 { remembered[l.id] = v }
        change(.light(l.id, v > low + 0.005 ? low : remembered[l.id] ?? 0.5))
    }

    func askLocation() {
        guard !simulated else { return }
        let m = CLLocationManager()
        m.delegate = self
        location = m
        Front.activate()
        m.requestWhenInUseAuthorization()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { load(devices: false) }
}

struct ControlsTabView: View {
    @ObservedObject var controls: ControlsStore
    var body: some View {
        KitBoardPage(gap: SBStyle.gap) { EmptyView() } rows: { ControlCards(controls: controls) }
            .environment(\.lineSpace, Visibility.space(of: "controls") ?? "")
    }
}

struct ControlCards: View {
    @ObservedObject var controls: ControlsStore
    var card: String?
    @State var airOpen = false
    @Environment(\.look) private var look
    private var compact: Bool { card != nil }
    private var mac: MacControls { controls.mac }
    private func shown(_ section: String) -> Bool { !Visibility.sectionHidden("controls", section) }

    var body: some View {
        VStack(alignment: .leading, spacing: sc(compact ? 5 : 7)) {
            if controls.loaded {
                ControlsTiles(controls: controls, compact: compact, card: card, airOpen: airOpen,
                              openAir: { airOpen.toggle() }, request: request)
                if airOpen { airDrop }
                ForEach(controls.failures.keys.sorted(), id: \.self) { key in
                    HStack {
                        KitLamp(aspect: .stop)
                        Text(controls.failures[key] ?? "").font(PT.caption).foregroundStyle(look.word(.stop).color)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button { controls.failures[key] = nil } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).help("Dismiss this message")
                    }.padding(sc(6)).background(look.word(.stop).color.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }
                if shown("Sound") {
                    KitFoldSection(title: "Sound") {
                        VStack(spacing: sc(5)) { audio(.output); audio(.input) }
                    }
                }
                if shown("Display") {
                    KitFoldSection(title: "Display") {
                        VStack(spacing: sc(5)) {
                            ForEach(mac.levels) { light($0) }
                            if !mac.levels.contains(where: { !$0.keyboard }) { fallback("Display", "No screen reported", "Displays-Settings") }
                            if !mac.levels.contains(where: \.keyboard) { fallback("Keyboard", "Check backlight", "Keyboard-Settings") }
                        }
                    }
                }
                if shown("Wi-Fi") || shown("Bluetooth") {
                    KitFoldSection(title: "Radios") { radios }
                }
            } else { ReadingStatus(state: .loading) }
        }
        .task {
            guard !Front.quiet, !controls.simulated else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
                controls.load(devices: false)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            if !Front.quiet { controls.load(devices: false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !Front.quiet { controls.load(devices: false) }
        }
    }

    private func request(_ change: ControlChange) {
        guard !controls.busy.contains(change.key) else { return }
        switch change {
        case .wifi(false):
            guard confirm("Turn Wi-Fi off?", "This can disconnect remote sessions and other network connections.", "Turn off") else { return }
        case .bluetooth(false):
            guard confirm("Turn Bluetooth off?", "Bluetooth keyboards, mice and headphones will disconnect.", "Turn off") else { return }
        case .air(let next):
            guard let old = mac.air, old != next else { return }
            if next.rawValue > old.rawValue && !confirm("Allow AirDrop from \(next.title.lowercased())?",
                "Nearby people in this group can offer files to this Mac.", "Allow") { return }
        default: break
        }
        controls.change(change)
    }

    private func confirm(_ title: String, _ detail: String, _ verb: String) -> Bool {
        guard !Front.quiet, !controls.simulated else { return false }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.alertStyle = .warning
        // the action is the trailing, default button and Cancel answers Escape, as every other confirm here
        alert.addButton(withTitle: verb)
        alert.addButton(withTitle: "Cancel")
        Front.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    @ViewBuilder private var airDrop: some View {
        if let current = mac.air {
            KitChoice(title: "AirDrop", options: AirMode.allCases.map { ($0, $0.title, Names.optionIcon($0.title)) },
                      value: Binding(get: { current }, set: { request(.air($0)) })).disabled(controls.busy.contains("air"))
             .choiceSteps("airdrop-choices", card) { by in
                 if let now = controls.mac.air, let mode = stepped(AirMode.allCases, from: now, by: by) { request(.air(mode)) }
             }
             .help("Who can send you files. Widening asks first.")
        } else {
            fallback("AirDrop", mac.airSaved?.title ?? "Check who can send", "AirDrop-Handoff-Settings")
        }
    }

    private func fallback(_ title: String, _ why: String, _ pane: String) -> some View {
        Button {
            guard !Front.quiet, !controls.simulated else { return }
            if !NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.\(pane).extension")!) {
                controls.failures[pane] = "Couldn’t open System Settings."
            }
        } label: {
            HStack {
                Text(title).font(PT.label).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text(why).font(PT.caption).foregroundStyle(.secondary).fixedSize()
                Image(systemName: "arrow.up.forward").font(.sbIcon(10))
            }.frame(minHeight: sc(24)).contentShape(Rectangle())
        }.buttonStyle(.plain).help("\(title) · \(why). Open System Settings.")
    }

    private func bar(_ name: String, _ icon: String, _ value: Float, _ low: Double, _ key: String,
                     muted: Bool = false, hint: String, click: @escaping () -> Void, set: @escaping (Float) -> Void) -> some View {
        let range = low...100
        return KitLevelBar(name: name, icon: icon, level: (Double(value)*100).rounded(), on: !muted, word: "Muted",
                           range: range, key: "ctl-" + key, card: card, height: compact ? 30 : 38,
                           hint: hint + ". Drag to set or scroll in fives", immediate: true, toggle: click,
                           set: { set(Float($0/100)) })
            .keyRow("ctl-" + key, RowKeyActions(toggle: click, step: { by in
                let latest = controls.mac
                let v: Float?
                if let side = AudioSide(rawValue: key) { v = latest[side].level }
                else { v = latest.levels.first { "light-\($0.id)" == key }?.value }
                if let v { set(Float(KitLevelBar.notch(Double(v*100).rounded(), -by, in: range)/100)) }
            }), name: name)
    }

    @ViewBuilder private func light(_ l: LightLevel) -> some View {
        if let value = l.value {
            bar(l.name, l.keyboard ? "keyboard" : "sun.max.fill", value, l.keyboard ? 0 : 2, "light-\(l.id)",
                hint: l.keyboard ? "Click to turn off or restore" : "Click to dim or restore",
                click: { if let current = controls.mac.levels.first(where: { $0.id == l.id }) { controls.dim(current) } },
                set: { controls.change(.light(l.id, $0)) })
                .revealFlash("ctl-light-\(l.id)").id("ctl-light-\(l.id)")
        } else {
            fallback(l.name, l.held ? "Held off by macOS" : l.keyboard || l.builtIn ? "Check brightness" : "Use display buttons",
                     l.keyboard ? "Keyboard-Settings" : "Displays-Settings")
        }
    }

    private func audio(_ side: AudioSide) -> some View {
        let path = mac[side], output = side == .output
        let label = output ? "Output" : "Input"
        let device = path.devices.first { $0.id == path.id }?.name ?? "Choose device"
        let select = Menu {
            ForEach(path.devices) { d in
                Button(d.name + (d.id == path.id ? "  ✓" : "")) { controls.change(.route(side, d.id)) }
            }
        } label: {
            HStack(spacing: sc(4)) {
                Text(label).font(PT.caption).foregroundStyle(.secondary)
                Text(device).font(PT.label).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.sbIcon(9))
            }
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).disabled(path.devices.isEmpty)
         .choiceSteps("route-" + side.rawValue, card) { by in
             let live = controls.mac[side]
             if let current = live.id, let id = stepped(live.devices.map(\.id), from: current, by: by) {
                 controls.change(.route(side, id))
             }
         }
         .help("Choose \(label.lowercased()) · \(device)")
        func mute() {
            guard let id = path.id, let m = controls.mac[side].muted else { return }
            controls.change(.mute(side, id, !m))
        }
        return VStack(alignment: .leading, spacing: sc(3)) {
            HStack {
                select
                Spacer(minLength: 3)
                if controls.busy.contains(side.rawValue) { Text("Switching").font(PT.caption) }
                if let m = path.muted {
                    Button(action: mute) {
                        Image(systemName: output ? (m ? "speaker.slash.fill" : "speaker.wave.2") : (m ? "mic.slash.fill" : "mic"))
                    }.buttonStyle(.plain)
                     .choiceSteps("mute-" + side.rawValue, card) { by in
                         if controls.mac[side].muted == (by > 0) { mute() }
                     }.help((m ? "Unmute " : "Mute ") + device)
                }
            }
            if let id = path.id, let level = path.level {
                bar(output ? "Volume" : "Microphone", output ? "speaker.wave.2.fill" : "mic.fill", level, 0, side.rawValue,
                    muted: path.muted == true, hint: path.muted == nil ? "Click to set halfway" : "Click to mute or unmute",
                    click: { if path.muted != nil { mute() } else { controls.change(.volume(side, id, 0.5)) } },
                    set: { controls.change(.volume(side, id, $0)) })
                    .id(id)
            } else {
                Text(path.devices.isEmpty ? "No device reported" : "Set the level on the device")
                    .font(PT.caption).foregroundStyle(.secondary)
            }
        }.disabled(controls.busy.contains(side.rawValue))
    }

    private var radios: some View {
        VStack(alignment: .leading, spacing: sc(5)) {
            if shown("Wi-Fi") {
                HStack {
                    Text("Wi-Fi").font(PT.label)
                    Spacer()
                    if mac.wifi == true && mac.ssid == nil && !mac.location {
                        Button("Show network name") { controls.askLocation() }.buttonStyle(.link)
                            .help("Allow Location access to read the Wi-Fi name")
                    } else {
                        Text(mac.wifi == true ? mac.ssid ?? "Name unavailable" : mac.wifi == false ? "Off" : "Unknown")
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            if shown("Bluetooth"), mac.bluetooth == true {
                if let devices = mac.devices, !devices.isEmpty {
                    ForEach(devices) { d in
                        HStack {
                            Image(systemName: d.connected ? "checkmark.circle.fill" : "circle")
                            Text(d.name).font(PT.label).lineLimit(1)
                            Spacer()
                            Button(controls.busy.contains(d.id) ? "Waiting" : d.connected ? "Disconnect" : "Connect") {
                                request(.connect(d))
                            }.buttonStyle(.link).disabled(controls.busy.contains(d.id) || controls.busy.contains("bluetooth"))
                             .choiceSteps("connection-" + d.id, card) { by in
                                 if let current = controls.mac.devices?.first(where: { $0.id == d.id }),
                                    current.connected != (by > 0) { request(.connect(current)) }
                             }
                             .help((d.connected ? "Disconnect " : "Connect ") + d.name)
                        }
                        .keyRow("ctl-bt-" + d.id, RowKeyActions(toggle: {
                            if let current = controls.mac.devices?.first(where: { $0.id == d.id }) { request(.connect(current)) }
                        }), name: d.name)
                        .revealFlash("ctl-bt-" + d.id).id("ctl-bt-" + d.id)
                    }
                } else {
                    Button("Show Bluetooth devices") { controls.load() }.buttonStyle(.link).help("Read paired devices with Bluetooth access")
                    if controls.listRequested { Text("No devices shown. Check Bluetooth access or pairing.").foregroundStyle(.secondary) }
                }
            }
        }.font(PT.caption)
    }
}

extension MacControls {
    static var sample: Self {
        let speakers = [AudioOut.Device(id: 1, name: "MacBook Speakers"), .init(id: 2, name: "Studio Headphones")]
        let mics = [AudioOut.Device(id: 3, name: "MacBook Microphone"), .init(id: 4, name: "USB Microphone")]
        return Self(output: SoundPath(devices: speakers, id: 1, level: 0.60, muted: false),
                    input: SoundPath(devices: mics, id: 3, level: 0.35, muted: false),
                    levels: [.init(id: .screen(1), name: "Built-in display", value: 0.45, builtIn: true),
                             .init(id: .screen(2), name: "Studio Display", value: 0.72),
                             .init(id: .screen(3), name: "Desk monitor", value: nil),
                             .init(id: .keyboard(7), name: "Keyboard", value: 0.25)],
                    wifi: true, ssid: "Studio", location: true, bluetooth: true,
                    devices: [BTDevice(id: "one", name: "Studio Headphones", connected: true),
                              BTDevice(id: "two", name: "Trackpad", connected: false)], air: .contacts, dark: false)
    }
}

/// Only the stand-in sees requests. A refusal and a successful receipt without a change must both be visible.
func probeControls() -> String {
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool) { lines.append("\(ok ? "ok  " : "FAIL") \(name)") }
    let initial = MacControls.sample
    func test(_ label: String, _ change: ControlChange, from initial: MacControls = .sample, _ alter: (inout MacControls) -> Void) {
        var target = initial
        alter(&target)
        var actual = initial
        var calls = 0
        var allow = false
        var stick = false
        let store = ControlsStore(read: { _ in actual }, write: { c in
            calls += 1
            if stick && c.matches(target) { actual = target }
            return allow
        })
        check(label + " reads", store.mac == initial && !change.matches(store.mac))
        store.change(change)
        check(label + " refused", store.mac == initial && store.failures[change.key] != nil && store.busy.isEmpty)
        allow = true
        store.change(change)
        check(label + " unchanged", store.mac == initial && store.failures[change.key] != nil)
        stick = true
        store.change(change)
        check(label + " takes and clears", calls == 3 && store.mac == target && store.failures.isEmpty && store.busy.isEmpty)
    }
    test("output", .route(.output, 2)) { $0.output.id = 2 }
    test("input", .route(.input, 4)) { $0.input.id = 4 }
    test("volume", .volume(.output, 1, 0.85)) { $0.output.level = 0.85 }
    test("input gain", .volume(.input, 3, 0.8)) { $0.input.level = 0.8 }
    test("mute", .mute(.output, 1, true)) { $0.output.muted = true }
    test("mic mute", .mute(.input, 3, true)) { $0.input.muted = true }
    test("built-in", .light(.screen(1), 0.5)) { $0.levels[0].value = 0.5 }
    test("external", .light(.screen(2), 0.5)) { $0.levels[1].value = 0.5 }
    test("keyboard", .light(.keyboard(7), 0.5)) { $0.levels[3].value = 0.5 }
    test("Wi-Fi", .wifi(false)) { $0.wifi = false }
    test("Bluetooth", .bluetooth(false)) { $0.bluetooth = false }
    test("disconnect", .connect(initial.devices![0])) { $0.devices?[0].connected = false }
    test("connect", .connect(initial.devices![1])) { $0.devices?[1].connected = true }
    var off = initial
    off.air = .off
    test("AirDrop contacts", .air(.contacts), from: off) { $0.air = .contacts }
    test("AirDrop off", .air(.off)) { $0.air = .off }
    test("AirDrop everyone", .air(.everyone)) { $0.air = .everyone }
    test("appearance", .dark(true)) { $0.dark = true }
    var calls = 0
    let fixture = ControlsStore(read: { _ in initial }, write: { _ in calls += 1; return false })
    fixture.dim(initial.levels[2])
    check("unsupported display never receives a change", calls == 0)
    var other = initial
    other.output.id = 2
    check("same level on a different output is not success", !ControlChange.volume(.output, 1, 0.6).matches(other))
    var dimmed = initial
    let adjusting = ControlsStore(read: { _ in dimmed }, write: { c in
        guard case .light(.screen(1), let v) = c else { return false }
        dimmed.levels[0].value = v
        return true
    })
    adjusting.dim(initial.levels[0])
    check("a display click keeps a visible floor", adjusting.mac.levels[0].value == 0.02)
    adjusting.dim(adjusting.mac.levels[0])
    check("a second click restores this display only", adjusting.mac == initial)
    lines += probeLevelBar()
    lines.append(lines.contains { $0.hasPrefix("FAIL") } ? "some failed" : "all passed")
    return lines.joined(separator: "\n")
}

extension View {
    /// One horizontal drag or wheel gesture chooses one neighbour, even on a trackpad.
    func choiceSteps(_ key: String, _ card: String?, _ step: @escaping (Int) -> Void) -> some View {
        self.scrollSteps("ctl-" + key, inContent: true, card: card,
                         stepper: ScrollStepper(perGesture: true, distance: 24, wheelPause: 0.35)) { step(-$0) }
            .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { change in
                let d = change.translation
                if abs(d.width) > abs(d.height) { step(d.width > 0 ? 1 : -1) }
            })
    }
}
