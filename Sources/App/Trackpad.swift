import Foundation
import Darwin
import os

private let log = Logger(subsystem: "dev.rander.clipswift", category: "trackpad")

// Private MultitouchSupport 96-byte touch frame layout. No C bridging header is needed.
// Private APIs can change. Missing symbols/invalid samples disable the gesture.
private typealias FrameCallback = @convention(c) (
    UnsafeMutableRawPointer?, UnsafeRawPointer?, Int32, Double, Int32
) -> Void
private typealias CreateDevices = @convention(c) () -> Unmanaged<CFMutableArray>?
private typealias Register = @convention(c) (UnsafeMutableRawPointer?, FrameCallback?) -> Void
private typealias Start = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Void
private typealias Stop = @convention(c) (UnsafeMutableRawPointer?) -> Void

private let frameCallback: FrameCallback = { device, bytes, count, time, _ in
    Trackpad.shared.receive(device: device, bytes: bytes, count: count, time: time)
}

final class Trackpad {
    static let shared = Trackpad()
    private let lock = NSLock()
    private var library: UnsafeMutableRawPointer?
    private var devices: CFMutableArray?
    private var active: UnsafeMutableRawPointer?
    private var register: Register?
    private var unregister: Register?
    private var startDevice: Start?
    private var stopDevice: Stop?
    private var recognizer = SwipeRecognizer()
    private var generation: UInt64 = 0
    private var loggedReject = false
    var onSwipe: (() -> Void)? // Main thread only.

    private init() {}
    var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return active != nil
    }

    private func symbol<T>(_ name: String, _: T.Type) -> T? {
        guard let library, let address = dlsym(library, name) else { return nil }
        return unsafeBitCast(address, to: T.self)
    }

    // Start/stop are main-thread operations. Keep the CF device array alive.
    @discardableResult
    func start() -> Bool {
        if isRunning { return true }
        if library == nil {
            library = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW | RTLD_LOCAL)
        }
        guard let create = symbol("MTDeviceCreateList", CreateDevices.self),
              let register = symbol("MTRegisterContactFrameCallback", Register.self),
              let unregister = symbol("MTUnregisterContactFrameCallback", Register.self),
              let start = symbol("MTDeviceStart", Start.self),
              let stop = symbol("MTDeviceStop", Stop.self),
              let list = create()?.takeRetainedValue(),
              CFArrayGetCount(list) > 0,
              let raw = CFArrayGetValueAtIndex(list, 0) else { return false }
        let device = UnsafeMutableRawPointer(mutating: raw)
        self.register = register; self.unregister = unregister
        self.startDevice = start; self.stopDevice = stop; devices = list
        lock.lock()
        active = device; recognizer = SwipeRecognizer(); generation &+= 1; loggedReject = false
        lock.unlock()
        register(device, frameCallback)
        start(device, 0)
        return true
    }

    func stop() {
        lock.lock()
        let old = active
        active = nil; recognizer = SwipeRecognizer(); generation &+= 1; loggedReject = false
        lock.unlock()
        if let old { stopDevice?(old); unregister?(old, frameCallback) }
        devices = nil
        // Keep the loaded framework resident for late system callbacks.
    }

    func cancel() {
        lock.lock(); defer { lock.unlock() }
        recognizer.cancel(); generation &+= 1
    }

    fileprivate func receive(device: UnsafeMutableRawPointer?, bytes: UnsafeRawPointer?, count: Int32, time: Double) {
        lock.lock()
        guard let device, device == active else { lock.unlock(); return }
        guard count >= 0, count <= 16, count == 0 || bytes != nil else {
            recognizer.invalidate()
            let shouldLog = !loggedReject; loggedReject = true
            lock.unlock()
            if shouldLog { log.error("trackpad invalid frame count=\(count, privacy: .public)") }
            return
        }
        if count == 0 { loggedReject = false }
        var contacts = FourContacts()
        if let bytes {
            for index in 0..<Int(count) {
                let offset = index * 96
                let state = bytes.load(fromByteOffset: offset + 20, as: Int32.self)
                guard state >= 0, state <= 7 else {
                    recognizer.invalidate()
                    let shouldLog = !loggedReject; loggedReject = true
                    lock.unlock()
                    if shouldLog { log.error("trackpad unexpected state=\(state, privacy: .public)") }
                    return
                }
                guard state == 3 || state == 4 else { continue }
                let id = bytes.load(fromByteOffset: offset + 16, as: Int32.self)
                let x = bytes.load(fromByteOffset: offset + 32, as: Float.self)
                let y = bytes.load(fromByteOffset: offset + 36, as: Float.self)
                guard contacts.append(id: id, x: x, y: y) else {
                    recognizer.invalidate()
                    let shouldLog = !loggedReject; loggedReject = true
                    lock.unlock()
                    if shouldLog { log.notice("trackpad contact rejected count=\(contacts.count, privacy: .public) x=\(x, privacy: .public) y=\(y, privacy: .public)") }
                    return
                }
            }
        }
        let fire = recognizer.process(contacts, time: time)
        let token = generation
        lock.unlock()
        guard fire else { return }
        let detected = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let valid = self.active != nil && self.generation == token
            self.lock.unlock()
            guard valid, ProcessInfo.processInfo.systemUptime - detected < 0.2 else {
                log.notice("swipe dropped valid=\(valid, privacy: .public)")
                return
            }
            log.notice("swipe detected")
            self.onSwipe?()
        }
    }
}
