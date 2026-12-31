import CoreBluetooth
import CryptoKit
import Foundation
import Network

/// See device/session.go for the protocol.
final class Session {
    private let send: SymmetricKey, receive: SymmetricKey
    private var outCounter: UInt64 = 0, inCounter: UInt64 = 0
    static let magic = Data("AK1".utf8)

    init(secret: Data, cn: Data, dn: Data) {
        func key(_ l: String) -> SymmetricKey {
            SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data(l.utf8) + cn + dn, using: SymmetricKey(data: secret))))
        }
        send = key("mac"); receive = key("dev")
    }

    private static func bytes(_ c: UInt64) -> Data { withUnsafeBytes(of: c.bigEndian) { Data($0) } }

    func seal(_ p: Data) throws -> Data {
        outCounter += 1
        let c = Self.bytes(outCounter)
        let box = try AES.GCM.seal(p, using: send, nonce: AES.GCM.Nonce(data: Data(count: 4) + c))
        return c + box.ciphertext + box.tag
    }

    func open(_ frame: Data) throws -> Data? {
        let f = Data(frame)
        guard f.count >= 24 else { return nil }
        let c = f.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard c > inCounter else { return nil }
        let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: Data(count: 4) + Self.bytes(c)),
                                        ciphertext: f[8..<(f.count - 16)], tag: f.suffix(16))
        let p = try AES.GCM.open(box, using: receive)
        inCounter = c
        return p
    }
}

typealias Message = [String: Any]

/// What waits for a slow link. Pictures go last, and only the newest state is worth sending.
struct Outbox {
    private var first: [Message] = [], later: [Message] = []
    var isEmpty: Bool { first.isEmpty && later.isEmpty }

    mutating func add(_ m: Message) {
        let t = m["t"] as? String
        switch t {
        case "icon", "pic", "updd": later.append(m)
        case "art":
            later.removeAll { $0["t"] as? String == "art" && $0["key"] as? String != m["key"] as? String }
            later.append(m)
        case "wall": later.append(m)
        case "state", "ping":
            // A wallpaper you replaced or removed need not arrive.
            if t == "state" { later.removeAll { $0["t"] as? String == "wall" && $0["key"] as? String != m["wall"] as? String } }
            first.removeAll { $0["t"] as? String == t }
            first.append(m)
        default: first.append(m)
        }
    }

    mutating func next() -> Message? {
        if !first.isEmpty { return first.removeFirst() }
        return later.isEmpty ? nil : later.removeFirst()
    }
}

/// Handshake and heartbeat shared by both transports. Everything runs on the main queue.
class Link {
    let name: String
    var onMessage: ((Link, Message) -> Void)?
    var onChange: (() -> Void)?
    /// Another Mac uses the Car Thing now. Gets its name.
    var onElsewhere: ((String) -> Void)?
    /// Leaves the Car Thing, and the air, to another Mac until you want it back.
    var paused = false { didSet { if paused, !oldValue { drop() } } }
    /// You chose this Mac, so ask for it as soon as there is a connection.
    var claim = false
    /// It answered but does not know this Mac's key.
    private(set) var stranger = false
    var myName = KnownMac.myName
    private var complained = false
    private let secret: Data
    private var cn = Data()
    private var session: Session?
    private var heard = Date.distantPast
    private var asked: Date?
    private(set) var live = false
    /// Pictures the Car Thing said it already has.
    private(set) var has: Set<String> = []
    /// Which version it runs. nil before the first version that can update itself.
    private(set) var about: Message?

    init(name: String, secret: Data) { self.name = name; self.secret = secret }

    func write(_ frame: Data) {}
    func drop() {}

    func hello() {
        cn = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
        session = nil
        complained = false
        heard = Date()
        write(Session.magic + cn)
    }

    func handle(_ f: Data) {
        do {
            if session == nil {
                guard f.count == 19, f.prefix(3) == Session.magic else { return }
                session = Session(secret: secret, cn: cn, dn: Data(f.suffix(16)))
                ping()
                return
            }
            guard let p = try session?.open(f), let m = try JSONSerialization.jsonObject(with: p) as? Message else { return }
            heard = Date()
            if let a = asked, m["t"] as? String == "pong" {
                asked = nil
                let s = heard.timeIntervalSince(a)
                if s > 1.5 { log(String(format: "%@: slow, %.1f s to answer", name, s)) }
            }
            stranger = false
            if let who = m["inuse"] as? String {
                if claim { claim = false; log("\(name): taking over from \(who)"); return send(["t": "use"]) }
                log("\(name): in use by \(who)")
                onElsewhere?(who)
                return
            }
            if let a = m["about"] as? Message { about = a }
            if let k = m["have"] as? [String] { has = Set(k) }
            if !live { live = true; claim = false; log("\(name): connected"); onChange?() }
            onMessage?(self, m)
        } catch {
            // Over Bluetooth, what is meant for another Mac arrives here too.
            guard !complained else { return }
            complained = true
            log("\(name): ignored a frame (\(error)). If this repeats, run scripts/install-device again.")
        }
    }

    private func ping() { send(["t": "ping", "mac": myName, "now": Int(Date().timeIntervalSince1970)]) }

    func send(_ m: Message) {
        if let f = seal(m) { write(f) }
    }

    /// Frames are numbered here, so seal them in the order they leave.
    func seal(_ m: Message) -> Data? {
        guard let s = session else { return nil }
        do { return try s.seal(JSONSerialization.data(withJSONObject: m)) } catch { log("\(name): \(error)"); return nil }
    }

    var ready: Bool { session != nil }

    /// Connected, but it never said a word this Mac can read.
    func unanswered() { if session != nil { stranger = true } }

    func closed() {
        session = nil
        asked = nil
        has = []
        about = nil
        if live { live = false; log("\(name): disconnected"); onChange?() }
    }

    func beat() {
        if session != nil {
            if asked == nil { asked = Date() }
            ping()
        }
        if live, Date().timeIntervalSince(heard) > 13 { drop(); closed() }
    }
}

final class USBLink: Link {
    private var conn: NWConnection?
    private var started = Date()

    /// The Car Thing gives this Mac an address in 10.42.1.0/24 and itself takes .2 of that /29.
    static func deviceAddress() -> (String, UInt16)? {
        if let t = ProcessInfo.processInfo.environment["AITHING_USB"]?.split(separator: ":"), t.count == 2, let p = UInt16(t[1]) {
            return (String(t[0]), p)
        }
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        for i in sequence(first: list, next: { $0?.pointee.ifa_next }) {
            guard let a = i?.pointee.ifa_addr, a.pointee.sa_family == UInt8(AF_INET) else { continue }
            let ip = a.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            if ip >> 8 == 0x0A2A01 { return ("10.42.1.\((ip & 0xF8) + 2)", 47800) }
        }
        return nil
    }

    func tick() {
        guard !paused else { return }
        if conn != nil {
            if !live, Date().timeIntervalSince(started) > 5 { unanswered(); drop() }
            return
        }
        guard let (host, port) = Self.deviceAddress() else { return }
        let c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        conn = c
        started = Date()
        c.stateUpdateHandler = { [weak self, weak c] s in
            guard let self, let c, self.conn === c else { return }
            switch s {
            case .ready: self.hello(); self.read(c)
            case .failed, .cancelled: self.drop()
            default: break
            }
        }
        c.start(queue: .main)
    }

    private func read(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 2, maximumLength: 2) { [weak self] d, _, _, _ in
            guard let self, self.conn === c else { return }
            guard let d, d.count == 2 else { return self.drop() }
            let n = Int(d[d.startIndex]) << 8 | Int(d[d.startIndex + 1])
            guard n > 0 else { return self.read(c) }
            c.receive(minimumIncompleteLength: n, maximumLength: n) { [weak self] f, _, _, _ in
                guard let self, self.conn === c else { return }
                guard let f, f.count == n else { return self.drop() }
                self.handle(f)
                self.read(c)
            }
        }
    }

    override func write(_ f: Data) {
        conn?.send(content: Data([UInt8(f.count >> 8), UInt8(f.count & 255)]) + f, completion: .contentProcessed { _ in })
    }

    override func drop() {
        let c = conn
        conn = nil
        c?.cancel()
        closed()
    }
}

final class BluetoothLink: Link {
    static let service = CBUUID(string: "7a1c0001-5e0b-4c57-9a55-a1ce75c0de01")
    static let rx = CBUUID(string: "7a1c0002-5e0b-4c57-9a55-a1ce75c0de01")
    static let tx = CBUUID(string: "7a1c0003-5e0b-4c57-9a55-a1ce75c0de01")
    private var central: CBCentralManager!
    private var device: CBPeripheral?
    private var rxChar: CBCharacteristic?
    private var queue: [Data] = []
    private var writing = false
    private var outbox = Outbox()
    private var parts = Data(), nextPart: UInt8 = 0
    private var started = Date()
    /// USB is preferred, so Bluetooth stays idle while a cable link is up.
    var wanted = true { didSet { if wanted != oldValue { wanted ? scan() : drop() } } }

    /// `hold` waits with Bluetooth, and with macOS's question about it, until `begin`.
    init(name: String, secret: Data, hold: Bool) {
        super.init(name: name, secret: secret)
        if !hold || CBCentralManager.authorization != .notDetermined { begin() }
    }

    func begin() {
        if central == nil, ProcessInfo.processInfo.environment["AITHING_NO_BLUETOOTH"] == nil {
            proxy = BluetoothProxy(self)
            central = CBCentralManager(delegate: proxy, queue: .main)
        }
    }
    private var proxy: BluetoothProxy?

    var problem: String? {
        switch central?.state {
        case .unauthorized: "Bluetooth is not allowed for The AiThing"
        case .poweredOff: "Bluetooth is off on this Mac"
        default: nil
        }
    }

    func scan() {
        guard wanted, !paused, let c = central, c.state == .poweredOn, device == nil, !c.isScanning else { return }
        log("bt: looking for the AI Thing")
        c.scanForPeripherals(withServices: [Self.service])
    }

    func tick() {
        if device == nil { scan() } else if !live, Date().timeIntervalSince(started) > 40 { unanswered(); drop() }
    }

    func found(_ p: CBPeripheral) {
        guard wanted, !paused, device == nil else { return }
        log("bt: found it, connecting")
        device = p
        started = Date()
        p.delegate = proxy
        central.stopScan()
        central.connect(p)
    }

    func ready(_ s: CBService) {
        for c in s.characteristics ?? [] {
            if c.uuid == Self.rx { rxChar = c; log("bt: fast sending \(c.properties.contains(.writeWithoutResponse) ? "on" : "off")") }
            if c.uuid == Self.tx { device?.setNotifyValue(true, for: c) }
        }
    }

    func received(_ d: Data) {
        guard let h = d.first else { return }
        if h & 0x7f == 0 { parts = Data(); nextPart = 0 }
        guard h & 0x7f == nextPart else { return }
        parts += d.dropFirst()
        nextPart += 1
        if h & 0x80 != 0 { let f = parts; parts = Data(); nextPart = 0; handle(f) }
    }

    override func send(_ m: Message) {
        guard ready else { return }
        outbox.add(m)
        pump()
    }

    override func write(_ f: Data) {
        guard let d = device else { return }
        let size = min(d.maximumWriteValueLength(for: .withoutResponse), 180) - 1
        var rest = f[...], i: UInt8 = 0
        repeat {
            let p = rest.prefix(size)
            rest = rest.dropFirst(size)
            queue.append(Data([i | (rest.isEmpty ? 0x80 : 0)]) + p)
            i += 1
        } while !rest.isEmpty
        pump()
    }

    func pump(finished: Bool = false) {
        if finished { writing = false }
        // Choose the next message only when the last one is out, so urgent ones can pass the pictures.
        if !writing, queue.isEmpty {
            while let m = outbox.next() { if let f = seal(m) { return write(f) } }
        }
        guard !writing, !queue.isEmpty, let d = device, let c = rxChar else { return }
        // Several packets fit in one radio turn when the Car Thing need not confirm each of them.
        if c.properties.contains(.writeWithoutResponse) {
            while !queue.isEmpty, d.canSendWriteWithoutResponse { d.writeValue(queue.removeFirst(), for: c, type: .withoutResponse) }
            if queue.isEmpty { pump() }
            return
        }
        writing = true
        d.writeValue(queue.removeFirst(), for: c, type: .withResponse)
    }

    override func drop() {
        let d = device
        device = nil; rxChar = nil; queue = []; outbox = Outbox(); writing = false
        if let d, let c = central, c.state == .poweredOn { c.cancelPeripheralConnection(d) }
        if let c = central, c.state == .poweredOn { c.stopScan() }
        closed()
    }

    fileprivate func isCurrent(_ p: CBPeripheral) -> Bool { p === device }
}

/// CoreBluetooth delegates must be NSObjects.
final class BluetoothProxy: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private unowned let link: BluetoothLink
    init(_ l: BluetoothLink) { link = l }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        log("bt: state \(c.state.rawValue) (5 is on, 3 is not allowed), permission \(CBCentralManager.authorization.rawValue)")
        if c.state == .poweredOn { link.scan() } else { link.drop() }
    }
    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) { link.found(p) }
    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) { p.discoverServices([BluetoothLink.service]) }
    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        log("bt: link ended (\(error?.localizedDescription ?? "closed"))")
        if link.isCurrent(p) { link.drop() }
    }
    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        log("bt: link ended (\(error?.localizedDescription ?? "closed"))")
        if link.isCurrent(p) { link.drop() }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = p.services?.first(where: { $0.uuid == BluetoothLink.service }) else { return link.drop() }
        p.discoverCharacteristics([BluetoothLink.rx, BluetoothLink.tx], for: s)
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) { link.ready(s) }
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        if let error { log("bt: \(error.localizedDescription)"); link.drop() } else if c.isNotifying { link.hello() }
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        if let v = c.value { link.received(v) }
    }
    func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) { if link.isCurrent(p) { link.pump() } }
    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        if let error { log("bt: \(error.localizedDescription)"); link.drop() } else { link.pump(finished: true) }
    }
}
