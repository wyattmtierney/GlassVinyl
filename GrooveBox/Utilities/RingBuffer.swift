import Foundation

/// Lock-free circular buffer for real-time audio sample passing from the tap thread to the UI.
final class RingBuffer<T: FloatingPoint> {
    private var buffer: [T]
    private var writeIndex = 0
    private let capacity: Int

    init(capacity: Int) {
        self.capacity = capacity
        buffer = [T](repeating: .zero, count: capacity)
    }

    func write(_ value: T) {
        buffer[writeIndex % capacity] = value
        writeIndex += 1
    }

    func writeContentsOf(_ values: UnsafeBufferPointer<T>) {
        for value in values { write(value) }
    }

    /// Returns the last `count` samples in chronological order.
    func read(count: Int) -> [T] {
        let n = min(count, capacity)
        var result = [T](repeating: .zero, count: n)
        let tail = writeIndex
        for i in 0..<n {
            let idx = (tail - n + i + capacity * 4) % capacity
            result[i] = buffer[idx]
        }
        return result
    }
}
