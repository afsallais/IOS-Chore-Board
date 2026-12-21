import XCTest
@testable import ChoreCore

/// Runs the real requests against the Firebase emulator. Skipped when no emulator is running,
/// and the emulator project is a throwaway, so these can never touch the household's data.
final class EmulatorTests: XCTestCase {
    private let anna = Person(id: 0, name: "Anna")
    private let ben = Person(id: 4, name: "Ben")
    private let today = Day("2026-12-16")!
    private var due: Day { today.dueSunday }

    private func connect() async throws -> Firestore {
        let env = ProcessInfo.processInfo.environment
        guard let store = env["FIRESTORE_EMULATOR_HOST"], let auth = env["FIREBASE_AUTH_EMULATOR_HOST"] else {
            throw XCTSkip("No Firebase emulator")
        }
        let project = FirebaseProject(emulatorProject: "demo-chore-board", firestoreHost: store, authHost: auth)
        // Start every test with an empty database.
        _ = try await HTTP.send("DELETE", "http://\(store)/emulator/v1/projects/demo-chore-board/databases/(default)/documents")
        return Firestore(project: project, auth: AnonymousAuth(project: project, savedRefreshToken: nil) { _ in })
    }

    func testTrashPointsAreGivenOnceAndTakenBack() async throws {
        let db = try await connect(), service = ChoreService(db: db)
        try await db.commit([.set("leaderboard/0", ["points": .int(7), "alertsHandled": .int(2), "awardedRefs": .array([.string("old")])])])

        try await service.setTrashDone(true, due: due, person: anna)
        try await service.setTrashDone(true, due: due, person: anna)
        var state = try await service.load(today: today)
        XCTAssertEqual(state.trashDone, [due])
        XCTAssertEqual(state.scores[0], Score(points: 17, dutiesCompleted: 1, alertsHandled: 2))
        var duty = try await db.get("duties/\(due)")?.fields
        XCTAssertNotNil(duty?["completedAt"]?.date)
        XCTAssertEqual(duty?["completedBy"], .string("Anna"))
        let refs = try await db.get("leaderboard/0")?.fields["awardedRefs"]
        XCTAssertEqual(refs, .array([.string("old"), .string("2026-12-20|assigned duty")]))

        try await service.setTrashDone(false, due: due, person: anna)
        state = try await service.load(today: today)
        XCTAssertEqual(state.trashDone, [])
        XCTAssertEqual(state.scores[0], Score(points: 7, alertsHandled: 2))
        duty = try await db.get("duties/\(due)")?.fields
        XCTAssertEqual(duty?["completedAt"], .null)
    }

    func testTwoPhonesTappingTogetherScoreOnce() async throws {
        let db = try await connect(), service = ChoreService(db: db), person = anna, due = due
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<3 { group.addTask { try await service.setTrashDone(true, due: due, person: person) } }
            try await group.waitForAll()
        }
        let score = try await service.load(today: today).scores[0]
        XCTAssertEqual(score, Score(points: 10, dutiesCompleted: 1))
    }

    func testExtraWork() async throws {
        let db = try await connect(), service = ChoreService(db: db)
        try await service.addExtraWork(note: "Cleaned sofa", person: ben, day: today)
        try await service.addExtraWork(note: "Cleaned floor", person: ben, day: today)
        var work = try await service.extraWork(person: 4)
        XCTAssertEqual(work.map(\.note), ["Cleaned floor", "Cleaned sofa"])
        var score = try await service.load(today: today).scores[4]
        XCTAssertEqual(score, Score(points: 10, extraDuties: 2))

        try await service.editExtraWork(id: work[1].id, note: "Cleaned the sofa")
        try await service.removeExtraWork(id: work[0].id, person: 4)
        work = try await service.extraWork(person: 4)
        XCTAssertEqual(work.map(\.note), ["Cleaned the sofa"])
        let count = try await db.get("extraDuties/2026-12-16_4")?.fields["count"]
        XCTAssertEqual(count, .int(1))

        try await service.removeExtraWork(id: work[0].id, person: 4)
        score = try await service.load(today: today).scores[4]
        XCTAssertEqual(score, Score())
        let gone = try await db.get("extraDuties/2026-12-16_4")
        XCTAssertNil(gone)
        do {
            try await service.removeExtraWork(id: work[0].id, person: 4)
            XCTFail("Removing twice should fail")
        } catch is BoardProblem {}
    }

    func testAlertsReassignAndKitchen() async throws {
        let db = try await connect(), service = ChoreService(db: db)
        let first = try await service.sendTrashAlert(due: due, onDuty: anna, reporter: ben)
        let second = try await service.sendTrashAlert(due: due, onDuty: anna, reporter: nil)
        XCTAssertTrue(first)
        XCTAssertFalse(second)
        let pending = try await service.load(today: today).pendingAlertID
        try await service.cancelAlert(id: XCTUnwrap(pending))
        let alert = try await db.get("alerts/\(XCTUnwrap(pending))")?.fields
        XCTAssertEqual(alert?["status"], .string("cancelled"))
        XCTAssertEqual(alert?["dutyPerson"], .string("Anna"))
        XCTAssertNotNil(alert?["cancelledAt"]?.date)

        var config = HouseConfig()
        config.people = [anna, ben]
        config.nextPersonID = 5
        config.makePairs()
        var state = try await service.load(today: today)
        XCTAssertNil(state.pendingAlertID)
        try await service.save(SettingsPlan(editing: config, from: state, today: today))
        let turn = try XCTUnwrap(config.kitchenTurn(on: today))
        try await service.setKitchenDone(true, turn: turn, config: config)
        try await service.reassign(due: due, to: ben)
        state = try await service.load(today: today)
        XCTAssertEqual(state.config.people, [anna, ben])
        XCTAssertEqual(state.config.groups, config.groups)
        XCTAssertEqual(state.config.nextPersonID, 5)
        XCTAssertEqual(state.trashPerson(on: today), 4)
        XCTAssertEqual(state.kitchenDone, [turn.due])

        try await service.reassign(due: due, to: nil)
        try await service.setKitchenDone(false, turn: turn, config: config)
        state = try await service.load(today: today)
        XCTAssertEqual(state.overrides, [:])
        XCTAssertEqual(state.kitchenDone, [])
    }

    func testDeviceFollowsThePersonUsingIt() async throws {
        let db = try await connect(), service = ChoreService(db: db)
        let token = "abc_DEF-1:APA91b_x-Y"     // FCM tokens contain a colon
        try await service.registerDevice(token: token, person: anna)
        try await service.registerDevice(token: token, person: ben)
        // The query the alert sender runs.
        let mine = try await db.find("devices", where: ["personIndex": .int(4)])
        XCTAssertEqual(mine.map(\.fields["token"]), [.string(token)])
        let old = try await db.find("devices", where: ["personIndex": .int(0)])
        XCTAssertTrue(old.isEmpty)
        try await service.unregisterDevice(token: token)
        let left = try await db.list("devices")
        XCTAssertTrue(left.isEmpty)
    }

    func testShoppingListWithUndo() async throws {
        let service = ChoreService(db: try await connect())
        let paper = ShoppingItem(name: "Toilet paper", addedBy: 0, createdAt: Date(timeIntervalSince1970: 100))
        var soap = ShoppingItem(name: "Dish soap", addedBy: 4, createdAt: Date(timeIntervalSince1970: 200))
        try await service.save([soap, paper])
        var list = try await service.shopping()
        XCTAssertEqual(list, [paper, soap])
        soap.name = "Dish soap, 2x"; soap.bought = true
        try await service.save([soap])
        try await service.remove([paper, soap])
        list = try await service.shopping()
        XCTAssertEqual(list, [])
        try await service.save([paper, soap])
        list = try await service.shopping()
        XCTAssertEqual(list, [paper, soap], "Undo should bring back the same items in the same order")
    }

    func testCostsAndOneReminderADay() async throws {
        let db = try await connect(), service = ChoreService(db: db)
        var config = HouseConfig()
        config.people = [anna, ben]
        let expense = Expense(title: "Bin bags", cents: 501, paidBy: 0, sharedBy: [0, 4], date: today, createdAt: Date(timeIntervalSince1970: 100))
        try await service.save(expense)
        let saved = try await service.expenses()
        XCTAssertEqual(saved, [expense])
        let debt = try XCTUnwrap(Debt.settling(saved).first)
        XCTAssertEqual(debt, Debt(from: 4, to: 0, cents: 250))

        let first = try await service.remind(debt, config: config, today: today)
        let second = try await service.remind(debt, config: config, today: today)
        let tomorrow = try await service.remind(debt, config: config, today: today + 1)
        XCTAssertTrue(first)
        XCTAssertFalse(second)
        XCTAssertTrue(tomorrow)
        let nudge = try await db.get("nudges/cost_4_0_2026-12-16")?.fields
        XCTAssertEqual(nudge?["toIndex"], .int(4))
        XCTAssertEqual(nudge?["fromName"], .string("Anna"))
        XCTAssertEqual(nudge?["status"], .string("pending"))

        try await service.remove(expense)
        let left = try await service.expenses()
        XCTAssertEqual(left, [])
    }

    func testAwaySwapsWeeksAndCancelPutsThemBack() async throws {
        let db = try await connect(), service = ChoreService(db: db)
        var config = HouseConfig()
        config.people = [anna, ben]
        config.nextPersonID = 5
        config.makePairs()
        try await service.save(SettingsPlan(editing: config, from: BoardState(), today: today))
        let start = try await service.load(today: today)
        let me = try XCTUnwrap(start.trashPerson(on: today)), other = me == 0 ? 4 : 0

        let plan = start.planning(Absence(personID: me, from: today, to: due), today: today)
        XCTAssertEqual(plan.uncovered, [])
        try await service.save(plan.absence, config: config)
        var state = try await service.load(today: today)
        XCTAssertEqual(state.absences, [plan.absence])
        XCTAssertEqual(state.trashPerson(on: due), other)
        XCTAssertEqual(state.trashPerson(on: due + 7), me)
        let week = try await service.loadWeek(today: today)
        XCTAssertEqual(week.trashPerson(on: due), other)
        XCTAssertEqual(week.trashPerson(on: due + 7), me)

        try await service.cancel(plan.absence, config: config)
        state = try await service.load(today: today)
        XCTAssertEqual(state.overrides, [:])
        XCTAssertEqual(state.absences, [])

        // Once the covering week is done, cancelling leaves the swap as it is.
        try await service.save(plan.absence, config: config)
        try await service.setTrashDone(true, due: due, person: other == 0 ? anna : ben)
        try await service.cancel(plan.absence, config: config)
        state = try await service.load(today: today)
        XCTAssertEqual(state.trashPerson(on: due + 7), me)
        XCTAssertEqual(state.absences, [])
    }

    func testKitchenSkipIsSavedAndCancelled() async throws {
        let db = try await connect(), service = ChoreService(db: db)
        var config = HouseConfig()
        config.people = [anna, ben]
        config.nextPersonID = 5
        config.makePairs()
        try await service.save(SettingsPlan(editing: config, from: BoardState(), today: today))
        var state = try await service.load(today: today)
        let first = state.planning(Absence(personID: 0, from: today, to: due), today: today).absence
        XCTAssertEqual(first.kitchenChanges, [])
        try await service.save(first, config: config)
        state = try await service.load(today: today)
        let second = state.planning(Absence(personID: 4, from: today, to: due), today: today).absence
        XCTAssertEqual(second.kitchenChanges.map(\.to), [BoardState.skipped])
        try await service.save(second, config: config)
        state = try await service.load(today: today)
        XCTAssertEqual(state.kitchenTurn(on: today)?.skipped, true)
        XCTAssertEqual(state.absences.first { $0.id == second.id }?.kitchenChanges, second.kitchenChanges)
        let week = try await service.loadWeek(today: today)
        XCTAssertEqual(week.kitchenTurn(on: today)?.skipped, true)
        try await service.cancel(second, config: config)
        state = try await service.load(today: today)
        XCTAssertEqual(state.kitchenTurn(on: today)?.skipped, false)
        XCTAssertEqual(state.kitchenDone, [])
    }

    func testSignInIsRemembered() async throws {
        _ = try await connect()
        let env = ProcessInfo.processInfo.environment
        let project = FirebaseProject(emulatorProject: "demo-chore-board", firestoreHost: "unused", authHost: env["FIREBASE_AUTH_EMULATOR_HOST"]!)
        let saved = SavedToken()
        _ = try await AnonymousAuth(project: project, savedRefreshToken: nil) { saved.value = $0 }.token()
        let refresh = try XCTUnwrap(saved.value)
        let again = try await AnonymousAuth(project: project, savedRefreshToken: refresh) { _ in }.token()
        XCTAssertFalse(again.isEmpty)
        let replaced = try await AnonymousAuth(project: project, savedRefreshToken: "nonsense") { _ in }.token()
        XCTAssertFalse(replaced.isEmpty)
    }
}

private final class SavedToken: @unchecked Sendable { var value: String? }
