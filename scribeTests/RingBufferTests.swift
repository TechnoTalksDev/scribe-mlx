import Testing
@testable import scribe

struct RingBufferTests {
    @Test func keepsOrderBeforeWrapping() {
        let ring = RingBuffer(capacity: 5)
        ring.append([1, 2, 3])
        #expect(ring.count == 3)
        #expect(ring.last() == [1, 2, 3])
        #expect(ring.last(2) == [2, 3])
    }

    @Test func overwritesOldestWhenFull() {
        let ring = RingBuffer(capacity: 5)
        ring.append([1, 2, 3, 4])
        ring.append([5, 6, 7])
        #expect(ring.count == 5)
        #expect(ring.last() == [3, 4, 5, 6, 7])
        #expect(ring.last(3) == [5, 6, 7])
    }

    @Test func appendLargerThanCapacityKeepsTail() {
        let ring = RingBuffer(capacity: 4)
        ring.append([1, 2])
        ring.append([3, 4, 5, 6, 7, 8, 9])
        #expect(ring.last() == [6, 7, 8, 9])
    }

    @Test func manySmallAppendsAcrossTheSeam() {
        let ring = RingBuffer(capacity: 7)
        for i in 0..<20 { ring.append([Float(i)]) }
        #expect(ring.last() == (13..<20).map(Float.init))
    }

    @Test func removeAllEmpties() {
        let ring = RingBuffer(capacity: 3)
        ring.append([1, 2, 3, 4])
        ring.removeAll()
        #expect(ring.count == 0)
        #expect(ring.last().isEmpty)
        ring.append([9])
        #expect(ring.last() == [9])
    }
}
