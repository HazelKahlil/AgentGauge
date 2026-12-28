import Foundation
import XCTest
@testable import NousCore

final class SpendLocalDayTests: XCTestCase {
    func testLocalBucketsAgreeWithCalendarAcrossMidnightAndDST() throws {
        for (zone, iso) in [
            ("America/Los_Angeles", "2025-11-02T12:00:00Z"),
            ("America/Los_Angeles", "2025-03-09T12:00:00Z"),
            ("Australia/Lord_Howe", "2025-10-05T06:00:00Z"),
            ("Asia/Kathmandu", "2024-02-29T04:00:00Z")
        ] {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            let now = try XCTUnwrap(ISO8601DateFormatter().date(from: iso))
            let start = cal.startOfDay(for: now)
            let events = (-110...112).map { i in
                TokenSpendEvent(timestamp: start.addingTimeInterval(Double(i * 900)),
                                client: .piAgent, modelID: "gpt-5.4", tokens: .init(input: i + 111))
            }
            let valid = events.filter { cal.startOfDay(for: $0.timestamp) <= start }
            let days = Dictionary(grouping: valid) { cal.startOfDay(for: $0.timestamp) }
            let hours = Dictionary(grouping: days[start] ?? []) { cal.component(.hour, from: $0.timestamp) }
            for input in [events, Array(events.reversed())] {
                let bundle = TokenSpendAggregator.ScanBundle(clientResults: [.init(client: .piAgent, events: input)])
                let r = TokenSpendAggregator.buildReport(from: bundle, span: .allTime, now: now, calendar: cal)
                XCTAssertEqual(r.days.map(\.date), days.keys.sorted(), zone)
                for day in r.days {
                    XCTAssertEqual(day.tokens.input, days[day.date]?.reduce(0) { $0 + $1.tokens.input }, zone)
                }
                for bucket in r.todayHours {
                    XCTAssertEqual(bucket.eventsCount, hours[bucket.hour]?.count ?? 0, zone)
                }
                XCTAssertEqual(r.eventsCount, valid.count)
                XCTAssertEqual(r.audit.first?.countedEvents, events.count)
            }
        }
    }
}
