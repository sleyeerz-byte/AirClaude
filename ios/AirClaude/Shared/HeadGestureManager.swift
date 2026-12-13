import CoreMotion

/// Detects a double nod with AirPods (Pro, 3rd gen, Max) using their head-tracking sensors.
/// A nod = the head pitches away from its resting angle and comes back.
/// Two nods within `window` seconds fire `onDoubleNod`.
@MainActor
final class HeadGestureManager {
    var onDoubleNod: (() -> Void)?
    var onStatus: ((Status) -> Void)?

    enum Status { case off, waitingForAirPods, active, unavailable, denied }

    var onShake: (() -> Void)?

    private let motion = CMHeadphoneMotionManager()
    // A nod moves the head down then up: the pitch rotation speed swings one way, then the
    // other. Two nods = about three alternating swings in quick succession.
    // A "no" is the same left-right (yaw). Measured from speed, so posture doesn't matter.
    private var nodSwings = SwingCounter(label: "Nod", speed: 0.9, window: 2.0, needed: 3, cooldown: 2.5)
    private var shakeSwings = SwingCounter(label: "Shake", speed: 1.2, window: 1.6, needed: 3, cooldown: 2.0)
    private var started = false
    private(set) var running = false

    func start() {
        guard !running else { return }
        guard motion.isDeviceMotionAvailable else { onStatus?(.unavailable); return }
        if CMHeadphoneMotionManager.authorizationStatus() == .denied { onStatus?(.denied); return }
        running = true
        reset()
        onStatus?(.waitingForAirPods)
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, error in
            guard let self else { return }
            MainActor.assumeIsolated {
                if let error {
                    print("[Nod] Motion error: \(error.localizedDescription)")
                    if CMHeadphoneMotionManager.authorizationStatus() == .denied { self.onStatus?(.denied) }
                    return
                }
                guard let data else { return }
                if !self.started { self.started = true; self.onStatus?(.active); print("[Nod] Head tracking on") }
                self.process(data.rotationRate)
            }
        }
    }

    func stop() {
        guard running else { return }
        running = false
        motion.stopDeviceMotionUpdates()
        reset()
        onStatus?(.off)
    }

    private func reset() {
        started = false
        nodSwings.clear()
        shakeSwings.clear()
    }

    private func process(_ r: CMRotationRate) {
        let pitch = r.x
        // Yaw axis depends on how the AirPods sit: take the stronger of the two
        let yaw = abs(r.z) >= abs(r.y) ? r.z : r.y
        // Only count the movement that clearly dominates, so a nod never reads as a "no"
        if abs(pitch) > abs(yaw) * 1.3, nodSwings.feed(pitch) { onDoubleNod?() }
        if abs(yaw) > abs(pitch) * 1.3, shakeSwings.feed(yaw) { onShake?() }
    }
}

/// Counts alternating fast swings (one way, then the other) inside a time window
private struct SwingCounter {
    let label: String
    let speed: Double, window: TimeInterval, needed: Int, cooldown: TimeInterval
    private var swings: [(time: Date, sign: Double)] = []
    private var cooldownUntil = Date.distantPast

    init(label: String, speed: Double, window: TimeInterval, needed: Int, cooldown: TimeInterval) {
        self.label = label; self.speed = speed; self.window = window
        self.needed = needed; self.cooldown = cooldown
    }

    mutating func clear() { swings.removeAll() }

    /// True when the gesture is complete
    mutating func feed(_ rate: Double) -> Bool {
        let now = Date()
        guard abs(rate) > speed, now >= cooldownUntil else { return false }
        let sign: Double = rate > 0 ? 1 : -1
        swings = swings.filter { now.timeIntervalSince($0.time) < window }
        // Same direction as the last swing = still the same movement
        if let last = swings.last, last.sign == sign { return false }
        swings.append((now, sign))
        print("[\(label)] Swing \(swings.count) (\(String(format: "%.1f", rate)) rad/s)")
        guard swings.count >= needed else { return false }
        swings.removeAll()
        cooldownUntil = now.addingTimeInterval(cooldown)
        return true
    }
}
