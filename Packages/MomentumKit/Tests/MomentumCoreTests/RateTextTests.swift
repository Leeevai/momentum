import Foundation
import Testing
@testable import MomentumCore

@Suite("Rate text")
struct RateTextTests {
    private func books() -> Goal {
        var goal = checkInGoal()
        goal.kind = .books
        return goal
    }

    @Test("A books pace reads per day from one a day, per week from two a week, else per month", arguments: [
        (1.0, 1.0, "day"), (2.0, 2.0, "day"), (0.5, 3.5, "week"), (2.0 / 7, 2.0, "week"), (0.04, 1.2, "month"), (0.0, 0.0, "month"),
    ])
    func booksPace(perDay: Double, value: Double, period: String) {
        let text = books().rateText(perDay: perDay)
        let expected = "\(Formatting.number(value)) \(Formatting.unit("books", for: value)) a \(period)"
        #expect(text == expected)
    }

    @Test("A book a day reads in the singular")
    func singular() {
        #expect(books().rateText(perDay: 1) == "1 book a day")
    }
}
