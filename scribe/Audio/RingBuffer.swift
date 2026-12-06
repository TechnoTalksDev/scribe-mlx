import Synchronization

/// Fixed-size, thread-safe sample buffer. The audio thread appends; the transcriber reads snapshots.
/// When full, the oldest samples are overwritten.
nonisolated final class RingBuffer: Sendable {
    private struct Storage {
        var samples: [Float]
        var writeIndex = 0
        var count = 0
    }

    let capacity: Int
    private let storage: Mutex<Storage>

    init(capacity: Int) {
        precondition(capacity > 0)
        self.capacity = capacity
        storage = Mutex(Storage(samples: [Float](repeating: 0, count: capacity)))
    }

    var count: Int { storage.withLock { $0.count } }

    func append(_ newSamples: UnsafeBufferPointer<Float>) {
        storage.withLock { s in
            // Only the last `capacity` samples of a huge append can survive.
            let input = newSamples.count > capacity ? UnsafeBufferPointer(rebasing: newSamples.suffix(capacity)) : newSamples
            var remaining = input[...]
            while !remaining.isEmpty {
                let n = min(remaining.count, capacity - s.writeIndex)
                s.samples.withUnsafeMutableBufferPointer { dst in
                    _ = UnsafeMutableBufferPointer(rebasing: dst[s.writeIndex..<s.writeIndex + n])
                        .initialize(from: remaining.prefix(n))
                }
                s.writeIndex = (s.writeIndex + n) % capacity
                remaining = remaining.dropFirst(n)
            }
            s.count = min(s.count + input.count, capacity)
        }
    }

    func append(_ newSamples: [Float]) {
        newSamples.withUnsafeBufferPointer { append($0) }
    }

    /// The most recent `maxCount` samples (or all of them), oldest first.
    func last(_ maxCount: Int = .max) -> [Float] {
        storage.withLock { s in
            let n = min(maxCount, s.count)
            let start = (s.writeIndex - n + capacity) % capacity
            if start + n <= capacity { return Array(s.samples[start..<start + n]) }
            return Array(s.samples[start...] + s.samples[..<(start + n - capacity)])
        }
    }

    func removeAll() {
        storage.withLock { $0.writeIndex = 0; $0.count = 0 }
    }
}
