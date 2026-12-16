import SwiftUI
import ChoreCore

@MainActor @Observable
final class AppModel {
    enum Sync: Equatable { case connecting, live, failed(String) }

    private(set) var board: BoardState?
    private(set) var sync = Sync.connecting
    private(set) var today = Day(date: Date())
    private(set) var busy: Set<String> = []
    private(set) var extraWork: [ExtraWork]?
    var problem: String?

    /// The household member who uses this phone.
    var me: Int? {
        didSet {
            UserDefaults.standard.set(me, forKey: "me")
            extraWork = nil
            updateReminders()
            Task { await loadExtraWork(); await registerForPush() }
        }
    }
    let reminders = Reminders()
    let push = Push.shared

    private let backend: BoardBackend
    private var syncTask: Task<Void, Never>?
    private var lastSaved: Date?
    private static let cacheKey = "board"

    init(backend: BoardBackend) {
        self.backend = backend
        defer { push.onToken = { [weak self] in Task { await self?.registerForPush() } } }
        me = UserDefaults.standard.object(forKey: "me") == nil ? nil : UserDefaults.standard.integer(forKey: "me")
        // Show the last known board at once, so the app is useful offline.
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey) {
            board = try? JSONDecoder().decode(BoardState.self, from: data)
        }
    }

    // MARK: What's on the board

    var config: HouseConfig { board?.config ?? HouseConfig() }
    var mePerson: Person? { config.people.first { $0.id == me } }
    var needsName: Bool { !config.people.isEmpty && mePerson == nil }

    func trashPerson(on day: Day) -> Person? {
        guard let id = board?.trashPerson(on: day) else { return nil }
        return config.people.first { $0.id == id }
    }
    func names(_ group: KitchenGroup) -> String {
        group.members.map(config.name(of:)).formatted(.list(type: .and, width: .narrow))
    }

    // MARK: Syncing

    /// Checks Firestore every 30 seconds while the app is open.
    func startSyncing() {
        syncTask?.cancel()
        syncTask = Task {
            while !Task.isCancelled {
                await refresh()
                if extraWork == nil { await loadExtraWork() }
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    func stopSyncing() { syncTask?.cancel() }

    func refresh() async {
        today = Day(date: Date())
        let started = Date()
        do {
            let fresh = try await backend.load(today: today)
            // A save finished while this was loading, so this answer may be older than what's on screen.
            if let lastSaved, lastSaved > started { return }
            if fresh != board {
                board = fresh
                UserDefaults.standard.set(try? JSONEncoder().encode(fresh), forKey: Self.cacheKey)
            }
            sync = .live
            updateReminders()
            await registerForPush()
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
            sync = .failed(Self.explain(error))
        }
    }

    func loadExtraWork() async {
        guard let person = me else { return }
        if let work = try? await backend.extraWork(person: person), person == me { extraWork = work }
    }

    func updateReminders() {
        guard let board, let me else { return }
        reminders.schedule(board: board, me: me, today: today)
    }

    // MARK: Push

    func setPush(_ on: Bool) async {
        if on {
            if await push.turnOn() { await registerForPush() }
        } else {
            let token = push.registeredToken
            push.turnOff()
            if let token {
                do { try await backend.unregisterDevice(token: token) } catch { problem = Self.explain(error) }
            }
        }
    }

    /// Ties this phone to whoever is using it. Runs after every sync, but only writes when something changed.
    func registerForPush() async {
        guard push.isOn, let person = mePerson, let token = push.token, push.needsRegistering(person) else { return }
        do {
            let old = push.registeredToken
            try await backend.registerDevice(token: token, person: person)
            push.registered(person)
            if let old, old != token { try? await backend.unregisterDevice(token: old) }
        } catch {
            push.failed("Couldn't register this phone: \(Self.explain(error))")
        }
    }

    private static func explain(_ error: Error) -> String {
        if let url = error as? URLError {
            return [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(url.code)
                ? "You're offline" : "Can't reach Firebase"
        }
        if let firebase = error as? FirebaseError, firebase.code == 403 { return "Firebase refused access. \(firebase.message)" }
        return error.localizedDescription
    }

    // MARK: Changes

    /// Runs one change, then reloads. `key` marks the control as busy so it can't be tapped twice.
    @discardableResult
    private func change(_ key: String, _ work: () async throws -> Void) async -> Bool {
        guard busy.insert(key).inserted else { return false }
        defer { busy.remove(key) }
        do {
            try await work()
            lastSaved = Date()
            await refresh()
            return true
        } catch {
            problem = Self.explain(error)
            return false
        }
    }

    func setTrashDone(_ done: Bool, due: Day) async {
        guard let person = trashPerson(on: due) else { return }
        await change("trash-\(due)") { try await backend.setTrashDone(done, due: due, person: person) }
    }

    func setKitchenDone(_ done: Bool, turn: KitchenTurn) async {
        await change("kitchen-\(turn.due)") { try await backend.setKitchenDone(done, turn: turn, config: config) }
    }

    func reassign(due: Day, to person: Person?) async {
        await change("reassign-\(due)") { try await backend.reassign(due: due, to: person) }
    }

    func sendAlert() async {
        let due = today.dueSunday
        guard let person = trashPerson(on: due) else { return }
        await change("alert") {
            if try await !backend.sendTrashAlert(due: due, onDuty: person, reporter: mePerson) {
                problem = "Someone already sent an alert to \(person.name)."
            }
        }
    }

    func cancelAlert() async {
        guard let id = board?.pendingAlertID else { return }
        await change("alert") { try await backend.cancelAlert(id: id) }
    }

    func saveExtraWork(_ note: String, editing id: String?) async -> Bool {
        guard let person = mePerson else { return false }
        let saved = await change("work") {
            if let id { try await backend.editExtraWork(id: id, note: note) }
            else { try await backend.addExtraWork(note: note, person: person, day: today) }
        }
        await loadExtraWork()
        return saved
    }

    func removeExtraWork(_ work: ExtraWork) async {
        await change("work") { try await backend.removeExtraWork(id: work.id, person: work.personID) }
        await loadExtraWork()
    }

    func save(_ draft: HouseConfig) async -> Bool {
        guard let board else { return false }
        return await change("settings") { try await backend.save(SettingsPlan(editing: draft, from: board, today: today)) }
    }
}
