import XCTest
@testable import ChoreCore

final class HouseTests: XCTestCase {
    private let today = Day("2026-12-16")!

    func testReadingAmounts() {
        for (text, cents) in ["12": 1200, "12,5": 1250, "12.50": 1250, " 0,07 ": 7, "1000000": 100_000_000] { XCTAssertEqual(Money.cents(from: text), cents, text) }
        for text in ["", "0", "0,00", "-5", "1,234", "1.2.3", ",5", "5,", "12a", "٣", "1000001", "99999999999999999999"] { XCTAssertNil(Money.cents(from: text), text) }
    }

    func testSharesAlwaysAddUp() {
        for cents in [1, 2, 100, 101, 1000, 9999] {
            for people in 1...7 {
                let shares = Expense(title: "", cents: cents, paidBy: 0, sharedBy: Array(0..<people), date: today).shares
                XCTAssertEqual(shares.values.reduce(0, +), cents)
                XCTAssertLessThanOrEqual(shares.values.max()! - shares.values.min()!, 1)
            }
        }
    }

    func testSettlingUp() {
        let dinner = Expense(title: "Dinner", cents: 3000, paidBy: 0, sharedBy: [0, 1, 2], date: today)
        let soap = Expense(title: "Soap", cents: 600, paidBy: 1, sharedBy: [0, 1, 2], date: today)
        XCTAssertEqual(Debt.settling([dinner, soap]), [Debt(from: 2, to: 0, cents: 1200), Debt(from: 1, to: 0, cents: 600)])
        let paid = Expense(title: "", cents: 1200, paidBy: 2, sharedBy: [0], date: today, isPayment: true)
        XCTAssertEqual(Debt.settling([dinner, soap, paid]), [Debt(from: 1, to: 0, cents: 600)])
        XCTAssertEqual(Debt.settling([]), [])
    }

    func testSettlingBringsEveryoneToZero() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            var all = (0..<12).map { _ in
                Expense(title: "", cents: .random(in: 1...9999, using: &random), paidBy: .random(in: 0...5),
                        sharedBy: (0...5).filter { _ in Bool.random() }, date: today)
            }
            let debts = Debt.settling(all)
            XCTAssertLessThan(debts.count, 6)
            all += debts.map { Expense(title: "", cents: $0.cents, paidBy: $0.from, sharedBy: [$0.to], date: today, isPayment: true) }
            XCTAssertEqual(Debt.settling(all), [])
        }
    }

    // MARK: Away

    private func board(_ count: Int) -> BoardState {
        var b = BoardState()
        b.config.people = (0..<count).map { Person(id: $0, name: "P\($0)") }
        b.config.trashStart = today.dueSunday       // P0 is on duty this week
        return b
    }

    private func turns(_ board: BoardState, weeks: Int) -> [Int?] { (0..<weeks).map { board.trashPerson(on: today.dueSunday + $0 * 7) } }

    private func applying(_ a: Absence, to board: BoardState) -> BoardState {
        var b = board
        b.absences.append(a)
        for c in a.changes { b.overrides[c.due] = c.to }
        return b
    }

    func testAwayTurnIsMadeUpLaterAndNobodyDoesExtra() {
        let b = board(4), due = today.dueSunday
        let (a, uncovered) = b.planning(Absence(personID: 0, from: today, to: due + 7), today: today)
        let after = applying(a, to: b)
        XCTAssertEqual(uncovered, [])
        // Next week P0 is still away, so the swap is with the week after.
        XCTAssertEqual(turns(after, weeks: 4), [2, 1, 0, 3])
        XCTAssertEqual(turns(b, weeks: 12).compactMap { $0 }.sorted(), turns(after, weeks: 12).compactMap { $0 }.sorted())
    }

    func testAwayOnlyCountsWhenGoneOnTheSunday() {
        let (a, _) = board(4).planning(Absence(personID: 0, from: today, to: today + 2), today: today)
        XCTAssertEqual(a.changes, [])
    }

    func testAwaySkipsOthersWhoAreAway() {
        var b = board(3)
        let due = today.dueSunday
        b = applying(b.planning(Absence(personID: 1, from: due, to: due), today: today).absence, to: b)
        let after = applying(b.planning(Absence(personID: 0, from: due, to: due), today: today).absence, to: b)
        XCTAssertEqual(after.trashPerson(on: due), 2)
        XCTAssertEqual(after.trashPerson(on: due + 14), 0)
    }

    func testLongAbsenceCoversEveryTurn() {
        let b = board(3), due = today.dueSunday
        let (a, uncovered) = b.planning(Absence(personID: 0, from: today, to: due + 9 * 7), today: today)
        let after = applying(a, to: b)
        XCTAssertEqual(uncovered, [])
        XCTAssertFalse(turns(after, weeks: 10).contains(0))
    }

    func testDoneWeeksAndSinglePersonStay() {
        var b = board(3)
        b.trashDone = [today.dueSunday]
        XCTAssertEqual(b.planning(Absence(personID: 0, from: today, to: today.dueSunday), today: today).absence.changes, [])
        XCTAssertEqual(board(1).planning(Absence(personID: 0, from: today, to: today.dueSunday), today: today).uncovered, [today.dueSunday])
    }
}
