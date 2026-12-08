import Foundation
import Testing
@testable import scribe

@Test func monthlyActiveSendsOncePerMonth() {
    let dec = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 15))!
    #expect(Analytics.shouldSend(lastSent: nil, now: dec))
    #expect(!Analytics.shouldSend(lastSent: "2026-12", now: dec))
    #expect(Analytics.shouldSend(lastSent: "2026-11", now: dec))
}
