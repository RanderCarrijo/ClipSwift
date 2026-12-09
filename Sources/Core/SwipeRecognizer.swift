// ClipSwift: a four-contact, one-shot downward swipe recognizer.
// No AppKit, allocations, timers or side effects in the recognition loop.

struct FourContacts {
    var ids = SIMD4<Int32>(repeating: 0)
    var x = SIMD4<Float>(repeating: 0)
    var y = SIMD4<Float>(repeating: 0)
    private(set) var count = 0

    mutating func append(id: Int32, x px: Float, y py: Float) -> Bool {
        guard count < 4, px.isFinite, py.isFinite,
              (-0.15...1.15).contains(px), (-0.15...1.15).contains(py) else { return false }
        var index = count
        while index > 0 && ids[index - 1] > id {
            ids[index] = ids[index - 1]
            x[index] = x[index - 1]
            y[index] = y[index - 1]
            index -= 1
        }
        if index > 0 && ids[index - 1] == id { return false }
        ids[index] = id; x[index] = px; y[index] = py
        count += 1
        return true
    }
}

struct SwipeRecognizer {
    private var origin: FourContacts?
    private var started = 0.0
    private var last = 0.0
    private var blocked = false
    private var contactCount = 0

    // A gesture interrupted by focus changes must not paste into another app.
    mutating func cancel() {
        origin = nil
        if contactCount > 0 { blocked = true }
    }

    mutating func invalidate() {
        origin = nil
        blocked = true
    }

    mutating func process(_ contacts: FourContacts, time: Double) -> Bool {
        contactCount = contacts.count
        if contacts.count == 0 {
            self = SwipeRecognizer()
            return false
        }
        guard !blocked else { return false }
        guard time.isFinite else { invalidate(); return false }
        guard contacts.count == 4 else {
            if origin != nil { invalidate() }
            return false
        }
        guard let origin else {
            self.origin = contacts
            started = time; last = time
            return false
        }
        guard contacts.ids == origin.ids, time >= last, time - started <= 1.25 else {
            invalidate()
            return false
        }
        last = time
        let dx = contacts.x - origin.x
        let dy = origin.y - contacts.y  // MT coordinates increase upwards.
        let down = dy.sum() / 4
        let horizontal = dx.sum() / 4
        // Reject reversal, spread/pinch and diagonal/upward swipes.
        if down < -0.045 || abs(horizontal) > 0.11 {
            invalidate()
            return false
        }
        for index in 0..<4 where dy[index] < -0.045 {
            invalidate()
            return false
        }
        guard down >= 0.12 else { return false }
        guard abs(horizontal) <= down * 0.65 else { invalidate(); return false }
        for index in 0..<4 {
            if dy[index] < 0.055 {
                if down >= 0.25 { invalidate() }
                return false
            }
            guard abs(dx[index]) <= dy[index] * 0.85 else {
                invalidate()
                return false
            }
        }
        invalidate() // One action until every contact is lifted.
        return true
    }
}
