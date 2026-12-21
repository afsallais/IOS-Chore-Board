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
        for c in a.kitchenChanges { b.kitchenAssigned[c.due] = c.to }
        return b
    }

    /// Four people in two kitchen pairs; the first pair cleans this week.
    private func kitchen() -> BoardState {
        var b = board(4)
        b.config.kitchenStartDate = today.dueSunday
        b.config.makePairs()
        return b
    }

    private func cleaners(_ board: BoardState, turns: Int) -> [Int?] {
        (0..<turns).map { i in board.kitchenTurn(on: today.dueSunday + i * 7).flatMap { t -> Int? in t.skipped ? nil : t.group.id } }
    }

    private func away(_ person: Int, _ from: Day, _ to: Day, on b: BoardState) -> BoardState {
        applying(b.planning(Absence(personID: person, from: from, to: to), today: today).absence, to: b)
    }

    func testKitchenGroupSwapsOnlyWhenEveryoneInItIsAway() {
        let due = today.dueSunday, start = kitchen()
        let (a, b) = (start.config.groups[0].id, start.config.groups[1].id)
        XCTAssertEqual(cleaners(start, turns: 4), [a, b, a, b] as [Int?])
        let half = away(0, today, due, on: start)
        XCTAssertEqual(cleaners(half, turns: 4), [a, b, a, b] as [Int?])        // one of them is still around
        let both = away(1, today, due, on: half)
        XCTAssertEqual(cleaners(both, turns: 4), [b, a, a, b] as [Int?])        // the other pair covers, then gets their turn back
        XCTAssertEqual(cleaners(both, turns: 12).filter { $0 == a }.count, 6)
        XCTAssertEqual(both.kitchenSwap(on: due)?.due, due + 7)
        XCTAssertEqual(both.kitchenSwap(on: due + 7)?.due, due)
        XCTAssertEqual(both.kitchenTurn(on: due + 7)?.group.id, a)
    }

    func testKitchenIsSkippedWhenEveryoneIsAway() {
        let due = today.dueSunday
        var b = kitchen()
        for p in 0..<3 { b = away(p, due, due, on: b) }
        let (a, g) = (b.config.groups[0].id, b.config.groups[1].id)
        XCTAssertEqual(cleaners(b, turns: 2), [g, a] as [Int?])
        let all = away(3, due, due, on: b)                               // nobody cleans, and nobody owes anyone a turn
        XCTAssertEqual(cleaners(all, turns: 3), [nil, g, a] as [Int?])
        var empty = kitchen()
        for p in 0..<4 { empty = away(p, due, due, on: empty) }
        XCTAssertEqual(empty.kitchenTurn(on: due)?.skipped, true)
        XCTAssertEqual(cleaners(empty, turns: 3), [nil, g, a] as [Int?])
    }

    func testNextGroupInLineCoversEvenWhenTheAwayGroupIsStillGoneNextWeek() {
        var b = board(6)
        b.config.kitchenStartDate = today.dueSunday
        b.config.makePairs()
        let ids = b.config.groups.map(\.id)
        let (a, g, c) = (ids[0], ids[1], ids[2])
        for p in 0..<2 { b = away(p, today, today.dueSunday + 7, on: b) }   // the first pair is gone two Sundays
        XCTAssertEqual(cleaners(b, turns: 5), [g, g, c, a, a] as [Int?])
    }

    func testKitchenFixForDatesSavedWithoutSwaps() {
        var b = kitchen()
        for p in 0..<2 { b.absences.append(Absence(personID: p, from: today, to: today.dueSunday)) }   // as an older version saved them
        let (a, g) = (b.config.groups[0].id, b.config.groups[1].id)
        let turn = try! XCTUnwrap(b.kitchenTurn(on: today))
        let fix = b.kitchenFix(for: turn)
        XCTAssertEqual(fix.map(\.to), [g, a])
        for c in fix { b.kitchenAssigned[c.due] = c.to }
        b.absences[0].kitchenChanges = fix
        XCTAssertEqual(cleaners(b, turns: 3), [g, a, a] as [Int?])
        XCTAssertEqual(b.kitchenFix(for: try! XCTUnwrap(b.kitchenTurn(on: today))), [])
    }

    func testKitchenSwapLeavesDoneTurnsAlone() {
        var b = kitchen()
        b.kitchenDone = [today.dueSunday]
        b = away(0, today, today.dueSunday, on: b)
        XCTAssertEqual(b.planning(Absence(personID: 1, from: today, to: today.dueSunday), today: today).absence.kitchenChanges, [])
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
