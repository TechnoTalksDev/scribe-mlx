import Testing
@testable import scribe

struct LiveTranscriberTests {
    @Test func commonPrefixIsWordBased() {
        #expect(LiveTranscriber.commonWordPrefix("I was thinking we", "I was thinking we could") == ["I", "was", "thinking", "we"])
        #expect(LiveTranscriber.commonWordPrefix("meet at three", "meet at 3") == ["meet", "at"])
        #expect(LiveTranscriber.commonWordPrefix("", "hello").isEmpty)
    }

    @Test func quietDetection() {
        #expect(AudioLevel.isQuiet([Float](repeating: 0.001, count: 16_000)))
        var loud = [Float](repeating: 0, count: 16_000)
        for i in 8_000..<9_600 { loud[i] = i.isMultiple(of: 2) ? 0.2 : -0.2 }
        #expect(!AudioLevel.isQuiet(loud))
    }
}
