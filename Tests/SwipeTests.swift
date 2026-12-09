import Foundation

@main
struct SwipeTests {
    static func frame(_ y: Float, xShift: Float = 0, count: Int = 4,
                      order: [Int] = [0, 1, 2, 3]) -> FourContacts {
        var frame = FourContacts()
        for i in order.prefix(count) {
            precondition(frame.append(id: Int32(i + 1), x: 0.2 + Float(i) * 0.15 + xShift, y: y))
        }
        return frame
    }

    static func main() {
        var engine = SwipeRecognizer()
        precondition(!engine.process(frame(0.7, count: 2), time: 1))
        precondition(!engine.process(frame(0.7), time: 1.03))
        precondition(engine.process(frame(0.54, order: [3, 1, 2, 0]), time: 1.2))
        precondition(!engine.process(frame(0.35), time: 1.4))
        precondition(!engine.process(frame(0.35, count: 3), time: 1.5))
        precondition(!engine.process(frame(0.2), time: 1.6))
        precondition(!engine.process(FourContacts(), time: 1.7))
        precondition(!engine.process(frame(0.8), time: 2))
        precondition(engine.process(frame(0.6), time: 2.3))
        for (y, x, time): (Float, Float, Double) in [(0.9, 0, 1.2), (0.6, 0.15, 1.2), (0.5, 0, 2.5), (0.67, 0, 1.2)] {
            engine = SwipeRecognizer()
            precondition(!engine.process(frame(0.75), time: 1))
            precondition(!engine.process(frame(y, xShift: x), time: time))
        }
        engine = SwipeRecognizer()
        _ = engine.process(frame(0.8), time: 1)
        engine.cancel()
        precondition(!engine.process(frame(0.6), time: 1.2))
        _ = engine.process(FourContacts(), time: 2)
        _ = engine.process(frame(0.8), time: 3)
        _ = engine.process(frame(0.7, count: 3), time: 3.1)
        precondition(!engine.process(frame(0.5), time: 3.2))
        engine = SwipeRecognizer()
        _ = engine.process(frame(0.8), time: 1)
        var delayed = frame(0.65, count: 3)
        precondition(delayed.append(id: 4, x: 0.65, y: 0.76))
        precondition(!engine.process(delayed, time: 1.15))
        precondition(engine.process(frame(0.65), time: 1.25))
        engine = SwipeRecognizer()
        _ = engine.process(frame(0.8), time: 1)
        var spread = frame(0.6, count: 3)
        precondition(spread.append(id: 4, x: 0.65, y: 0.85))
        precondition(!engine.process(spread, time: 1.2))
        engine = SwipeRecognizer()
        _ = engine.process(frame(0.8), time: 1)
        engine.invalidate()
        precondition(!engine.process(frame(0.6), time: 1.2))
        var invalid = FourContacts()
        precondition(!invalid.append(id: 1, x: .nan, y: 0.5))
        precondition(invalid.append(id: 1, x: 0.5, y: 0.5))
        precondition(!invalid.append(id: 1, x: 0.4, y: 0.4))
        print("Swipe recognition tests passed.")
    }
}
