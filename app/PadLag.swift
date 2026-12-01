// PadLag: a small Mac app to see, reproduce and fix Bluetooth game-controller input lag on macOS.
// Press A on two controllers at the same moment; it shows how much later one pad's press arrives than the other's,
// using kernel input timestamps. "Apply fix" asks bluetoothd for low connection latency on each controller.
import SwiftUI
import IOKit.hid
import CoreBluetooth
import AVFoundation

// MARK: - input timing

struct Pad: Identifiable { let id: Int; let name: String; let transport: String; var lastPress: Date = .distantPast }
struct Pair: Identifiable { let id = UUID(); let lagMs: Double; let laterPad: Int; let at: Date }

final class Timing: ObservableObject {
    @Published var pads: [Int: Pad] = [:]
    @Published var pairs: [Pair] = []
    @Published var since = Date()          // readings before this (the last apply / restore) are ignored
    @Published var phase = "Current settings"
    func reset(_ label: String) { since = Date(); phase = label; pending = nil }
    var current: [Pair] { pairs.filter { $0.at >= since } }
    private var manager: IOHIDManager!
    var pending: (t: Double, pad: Int)?
    private let tb: mach_timebase_info_data_t = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return t }()

    init() {
        manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatchingMultiple(manager, [
            [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_GamePad],
            [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Joystick]] as CFArray)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, d in
            let me = Unmanaged<Timing>.fromOpaque(ctx!).takeUnretainedValue()
            let loc = IOHIDDeviceGetProperty(d, kIOHIDLocationIDKey as CFString) as? Int ?? 0
            let name = IOHIDDeviceGetProperty(d, kIOHIDProductKey as CFString) as? String ?? "Controller"
            let tr = IOHIDDeviceGetProperty(d, kIOHIDTransportKey as CFString) as? String ?? ""
            DispatchQueue.main.async { me.pads[loc] = Pad(id: loc, name: name, transport: tr) }
        }, ctx)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { ctx, _, _, d in
            let me = Unmanaged<Timing>.fromOpaque(ctx!).takeUnretainedValue()
            let loc = IOHIDDeviceGetProperty(d, kIOHIDLocationIDKey as CFString) as? Int ?? 0
            DispatchQueue.main.async { me.pads[loc] = nil }
        }, ctx)
        IOHIDManagerRegisterInputValueCallback(manager, { ctx, _, _, v in
            let me = Unmanaged<Timing>.fromOpaque(ctx!).takeUnretainedValue()
            let el = IOHIDValueGetElement(v)
            guard IOHIDElementGetUsagePage(el) == UInt32(kHIDPage_Button), IOHIDElementGetUsage(el) == 1, IOHIDValueGetIntegerValue(v) == 1 else { return }
            let loc = IOHIDDeviceGetProperty(IOHIDElementGetDevice(el), kIOHIDLocationIDKey as CFString) as? Int ?? 0
            let t = Double(IOHIDValueGetTimeStamp(v)) * Double(me.tb.numer) / Double(me.tb.denom) / 1e6
            DispatchQueue.main.async { me.press(t: t, pad: loc) }
        }, ctx)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    private func press(t: Double, pad: Int) {
        pads[pad]?.lastPress = Date()
        if let p = pending, p.pad != pad, t - p.t < 700 {
            pairs.append(Pair(lagMs: t - p.t, laterPad: pad, at: Date())); pending = nil
            if pairs.count > 200 { pairs.removeFirst(pairs.count - 200) }
        } else { pending = (t, pad) }
    }

    func median(since: Date? = nil, last: Int = 10) -> Double? {
        let xs = (since.map { s in pairs.filter { $0.at >= s } } ?? Array(pairs.suffix(last))).map(\.lagMs).sorted()
        guard !xs.isEmpty else { return nil }
        return xs.count % 2 == 1 ? xs[xs.count / 2] : (xs[xs.count / 2 - 1] + xs[xs.count / 2]) / 2
    }
}

// MARK: - the fix

final class Fix: NSObject, ObservableObject, CBCentralManagerDelegate {
    @Published var status = "Not applied"
    @Published var applied = 0
    private var cm: CBCentralManager?
    private var held: [CBPeripheral] = []

    func apply() {
        status = "Applying…"; applied = 0
        if cm == nil { cm = CBCentralManager(delegate: self, queue: .main) } else { connectAll() }
    }
    func release() { for p in held { cm?.cancelPeripheralConnection(p) }; held = []; applied = 0; status = "Not applied" }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        if c.state == .poweredOn { connectAll() } else if c.state == .unauthorized { status = "Bluetooth permission needed (System Settings → Privacy → Bluetooth)" }
    }
    private func connectAll() {
        guard let c = cm, c.state == .poweredOn else { return }
        let ps = c.retrieveConnectedPeripherals(withServices: [CBUUID(string: "180A"), CBUUID(string: "180F")])
            .filter { let n = $0.name ?? ""; return n.contains("Controller") || n.contains("Gamepad") || n.contains("Xbox") }
        if ps.isEmpty { status = "No connected controllers found" }
        for p in ps where !held.contains(p) { held.append(p); c.connect(p, options: nil) }
    }
    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        // Private API: -[CBCentralManager setDesiredConnectionLatency:forPeripheral:], latency 0 = low.
        let sel = NSSelectorFromString("setDesiredConnectionLatency:forPeripheral:")
        guard c.responds(to: sel) else { status = "This macOS doesn't offer the latency request"; return }
        typealias Fn = @convention(c) (AnyObject, Selector, Int, CBPeripheral) -> Void
        unsafeBitCast(c.method(for: sel), to: Fn.self)(c, sel, 0, p)
        applied += 1; status = "Applied to \(applied) controller\(applied == 1 ? "" : "s")"
    }
    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        held.removeAll { $0 == p }
    }

    /// Restart bluetoothd so controllers go back to macOS's default connection parameters (asks for an admin password).
    static func restoreDefault(done: @escaping (Bool) -> Void) {
        DispatchQueue.global().async {
            var err: NSDictionary?
            let ok = NSAppleScript(source: "do shell script \"/usr/bin/killall bluetoothd\" with administrator privileges")?.executeAndReturnError(&err) != nil
            DispatchQueue.main.async { done(ok) }
        }
    }
}

// MARK: - validation run (repeated A/B flips)

final class Validation: ObservableObject {
    @Published var running = false
    @Published var prompt = ""
    @Published var results: [(cycle: Int, def: Double?, fixed: Double?)] = []
    private let synth = AVSpeechSynthesizer()
    func say(_ s: String) { prompt = s; synth.speak(AVSpeechUtterance(string: s)) }

    func run(timing: Timing, fix: Fix, cycles: Int = 3, block: Double = 20) {
        running = true; results = []
        Task { @MainActor in
            for c in 1...cycles {
                fix.release()
                self.say("Cycle \(c). Restoring the default. Approve the password prompt.")
                let ok = await withCheckedContinuation { k in Fix.restoreDefault { k.resume(returning: $0) } }
                if !ok { self.say("Cancelled."); running = false; return }
                self.prompt = "Waiting for controllers to reconnect…"
                try? await Task.sleep(for: .seconds(14))
                self.say("Default. Press A on both controllers together, every two seconds.")
                timing.reset("Validation: default"); let s1 = timing.since; try? await Task.sleep(for: .seconds(block))
                let d = timing.median(since: s1)
                fix.apply(); try? await Task.sleep(for: .seconds(3))
                self.say("With fix. Keep pressing A on both together.")
                timing.reset("Validation: with fix"); let s2 = timing.since; try? await Task.sleep(for: .seconds(block))
                results.append((c, d, timing.median(since: s2)))
            }
            self.say("Done.")
            running = false
        }
    }
}

// MARK: - UI

struct ContentView: View {
    @StateObject var timing = Timing()
    @StateObject var fix = Fix()
    @StateObject var validation = Validation()
    @State var restoring = false

    func color(_ ms: Double?) -> Color { guard let ms else { return .secondary }; return ms < 60 ? .green : ms < 150 ? .orange : .red }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("PadLag").font(.largeTitle.bold())
            Text("Press A on two controllers at the same moment, every couple of seconds. This shows how much later one pad's press reaches the Mac than the other's.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)

            GroupBox("Controllers") {
                VStack(alignment: .leading, spacing: 8) {
                    if timing.pads.isEmpty { Text("No controllers connected").foregroundStyle(.secondary) }
                    ForEach(timing.pads.values.sorted { $0.id < $1.id }) { p in
                        TimelineView(.periodic(from: .now, by: 0.05)) { ctx in
                            HStack(spacing: 10) {
                                Circle().fill(ctx.date.timeIntervalSince(p.lastPress) < 0.25 ? Color.green : Color.gray.opacity(0.3)).frame(width: 14, height: 14)
                                Text(p.name).font(.body.weight(.medium))
                                Text(p.transport).foregroundStyle(.secondary)
                                Spacer()
                                Text(String(format: "%08X", p.id)).font(.caption.monospaced()).foregroundStyle(.tertiary)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
            }

            GroupBox("Lag between the two pads") {
                HStack(alignment: .firstTextBaseline, spacing: 24) {
                    let cur = timing.current
                    let m = timing.median(since: timing.since)
                    VStack(alignment: .leading) {
                        Text(m.map { String(format: "%.0f ms", $0) } ?? "–").font(.system(size: 54, weight: .bold, design: .rounded)).foregroundStyle(color(m))
                        Text(cur.isEmpty ? "waiting for presses" : "median of \(cur.count) press\(cur.count == 1 ? "" : "es")").font(.caption).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(timing.phase).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(cur.isEmpty ? "Press A on both controllers together" : cur.suffix(10).map { String(format: "%.0f", $0.lagMs) }.joined(separator: "  ")).font(.body.monospaced())
                        Text(m == nil ? "" : (m! < 60 ? "Normal: within a few Bluetooth intervals." : "Lagging: one pad's input is arriving late.")).font(.callout).foregroundStyle(color(m))
                    }
                    Spacer()
                }.padding(6)
            }

            GroupBox("Fix") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Button(fix.applied > 0 ? "Fix applied" : "Apply fix") {
                            fix.apply()
                            // readings start once the new parameters have had a moment to land
                            timing.reset("With fix (settling…)")
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { timing.reset("With fix") }
                        }.buttonStyle(.borderedProminent).disabled(validation.running)
                        Button(restoring ? "Restoring…" : "Restore default") {
                            restoring = true; fix.release(); timing.reset("Restoring default…")
                            Fix.restoreDefault { ok in
                                // controllers drop and reconnect; start counting once they're back
                                DispatchQueue.main.asyncAfter(deadline: .now() + (ok ? 12 : 0)) { restoring = false; timing.reset(ok ? "Default settings" : "Current settings") }
                            }
                        }.disabled(restoring || validation.running)
                        Button("Clear readings") { timing.pairs = []; timing.reset(timing.phase) }
                        Spacer()
                        Text(fix.status).foregroundStyle(.secondary)
                    }
                    Text("The fix asks macOS for low connection latency on each controller, which gives it a longer transmit window. \"Restore default\" restarts the Bluetooth service (asks for your password).")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.padding(6)
            }

            GroupBox("Validate (repeated A/B)") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Button(validation.running ? "Running…" : "Run 3 cycles") { validation.run(timing: timing, fix: fix) }.disabled(validation.running)
                        Text(validation.prompt).font(.headline)
                    }
                    if !validation.results.isEmpty {
                        Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 4) {
                            GridRow { Text("Cycle").bold(); Text("Default").bold(); Text("With fix").bold() }
                            ForEach(validation.results, id: \.cycle) { r in
                                GridRow {
                                    Text("\(r.cycle)")
                                    Text(r.def.map { String(format: "%.0f ms", $0) } ?? "–").foregroundStyle(color(r.def))
                                    Text(r.fixed.map { String(format: "%.0f ms", $0) } ?? "–").foregroundStyle(color(r.fixed))
                                }
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(6)
            }
        }
        .padding(24).frame(width: 640)
    }
}

@main
struct PadLagApp: App {
    var body: some Scene { WindowGroup { ContentView() }.windowResizability(.contentSize) }
}
