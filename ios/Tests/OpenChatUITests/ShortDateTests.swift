import Foundation
import Testing
@testable import OpenChatUI

@Suite("ShortDate")
struct ShortDateTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Denver")!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    @Test("Recent times are relative and older dates drop the year only when it's the current one")
    func formats() {
        let now = date(2026, 12, 9)
        #expect(ShortDate.text(for: now.addingTimeInterval(-20), now: now, calendar: calendar) == "now")
        #expect(ShortDate.text(for: now.addingTimeInterval(-5 * 60), now: now, calendar: calendar) == "5m")
        #expect(ShortDate.text(for: now.addingTimeInterval(-3 * 3_600), now: now, calendar: calendar) == "3h")
        #expect(ShortDate.text(for: date(2026, 4, 26), now: now, calendar: calendar) == "Apr 26")
        #expect(ShortDate.text(for: date(2025, 12, 3), now: now, calendar: calendar) == "Dec 3, 2025")
    }
}
