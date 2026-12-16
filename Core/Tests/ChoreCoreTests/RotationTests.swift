import XCTest
@testable import ChoreCore

/// Checks the app against answers produced by the web dashboard's own code
/// (see tools/make-rotation-fixture.js).
final class RotationTests: XCTestCase {
    struct Scenario: Decodable {
        struct Kitchen: Decodable {
            struct Group: Decodable { let id: Int; let members: [Int] }
            let intervalWeeks: Int, startDate: String, groups: [Group]
        }
        struct Answer: Decodable {
            let day: String, due: String, trash: Int
            let kitchenDue: String?, kitchenGroup: Int?, kitchenMembers: [Int]?
        }
        let ids: [Int], start: String, overrides: [String: Int], kitchen: Kitchen, days: [Answer]
    }

    func testMatchesTheWebDashboard() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "rotation", withExtension: "json", subdirectory: "Fixtures"))
        let scenarios = try JSONDecoder().decode([Scenario].self, from: Data(contentsOf: url))
        XCTAssertEqual(scenarios.reduce(0) { $0 + $1.days.count }, 1260)
        for s in scenarios {
            var board = BoardState()
            board.config.people = s.ids.map { Person(id: $0, name: "P\($0)") }
            board.config.trashStart = try XCTUnwrap(Day(s.start))
            board.config.kitchenIntervalWeeks = s.kitchen.intervalWeeks
            board.config.kitchenStartDate = Day(s.kitchen.startDate)
            board.config.groups = s.kitchen.groups.map { KitchenGroup(id: $0.id, name: "G", members: $0.members) }
            for (day, person) in s.overrides { board.overrides[try XCTUnwrap(Day(day))] = person }
            for a in s.days {
                let day = try XCTUnwrap(Day(a.day))
                XCTAssertEqual(day.description, a.day)
                XCTAssertEqual(day.dueSunday.description, a.due, a.day)
                XCTAssertEqual(board.trashPerson(on: day), a.trash, a.day)
                let turn = board.config.kitchenTurn(on: day)
                XCTAssertEqual(turn?.due.description, a.kitchenDue, a.day)
                XCTAssertEqual(turn?.group.id, a.kitchenGroup, a.day)
                XCTAssertEqual(turn?.group.members, a.kitchenMembers, a.day)
            }
        }
    }

    func testDayFollowsTheLocalTimeZone() throws {
        let late = Date(timeIntervalSince1970: 1797463800)   // 2026-12-16 23:30 UTC
        XCTAssertEqual(Day(date: late, timeZone: try XCTUnwrap(TimeZone(identifier: "UTC"))).description, "2026-12-16")
        XCTAssertEqual(Day(date: late, timeZone: try XCTUnwrap(TimeZone(identifier: "Europe/Amsterdam"))).description, "2026-12-17")
        XCTAssertNil(Day("2026-1-2"))
        XCTAssertNil(Day(""))
    }

    func testTimestampsWithNanoseconds() throws {
        let date = try XCTUnwrap(Timestamps.date(from: "2026-12-16T18:40:00.123456789Z"))
        XCTAssertEqual(Timestamps.string(from: date), "2026-12-16T18:40:00.123Z")
        XCTAssertNotNil(Timestamps.date(from: "2026-12-16T18:40:00Z"))
    }

    // MARK: Settings

    private let today = Day("2026-12-16")!

    private func board() -> BoardState {
        var b = BoardState()
        b.config.people = (0..<5).map { Person(id: $0, name: "P\($0)") }
        b.config.nextPersonID = 5
        b.config.kitchenIntervalWeeks = 1
        b.config.makePairs()
        return b
    }

    func testPairsPutTheOddPersonInTheLastGroup() {
        XCTAssertEqual(board().config.groups.map(\.members), [[0, 1], [2, 3, 4]])
    }

    func testAddingSomeoneKeepsThisWeeksPeopleOnDuty() throws {
        let b = board()
        let wasTrash = b.trashPerson(on: today), wasKitchen = b.config.kitchenTurn(on: today)?.group.id
        var draft = b.config
        draft.addPerson(named: " New ")
        draft.groups.insert(KitchenGroup(id: 50, name: "Extra", members: [5]), at: 0)
        let plan = try SettingsPlan(editing: draft, from: b, today: today)
        XCTAssertEqual(plan.config.people.last, Person(id: 5, name: "New"))
        XCTAssertEqual(plan.config.nextPersonID, 6)

        var after = b
        after.config = plan.config
        if let keep = plan.keepOnDuty { after.overrides[keep.due] = keep.person.id }
        XCTAssertEqual(after.trashPerson(on: today), wasTrash)
        XCTAssertEqual(after.config.kitchenTurn(on: today)?.group.id, wasKitchen)
    }

    func testBadSettingsAreRefused() {
        let b = board()
        func refuses(_ edit: (inout HouseConfig) -> Void, line: UInt = #line) {
            var draft = b.config
            edit(&draft)
            XCTAssertThrowsError(try SettingsPlan(editing: draft, from: b, today: today), line: line)
        }
        refuses { $0.people = [] }
        refuses { $0.people[0].name = "  " }
        refuses { $0.people[0].name = "p1" }
        refuses { $0.trashStart = Day("2026-12-16")! }
        refuses { $0.kitchenStartDate = Day("2026-12-16")! }
        refuses { $0.addGroup() }
        refuses { $0.groups[0].name = $0.groups[1].name }
    }
}
