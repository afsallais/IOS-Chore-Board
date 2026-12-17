import SwiftUI
import WidgetKit
import ChoreCore

struct Entry: TimelineEntry {
    let date: Date
    let board: BoardState?
    var today: Day { Day(date: date) }
}

struct Provider: TimelineProvider {
    private static let cacheKey = "week"
    private static let service = ChoreService.household()

    private var cached: BoardState? {
        UserDefaults.standard.data(forKey: Self.cacheKey).flatMap { try? JSONDecoder().decode(BoardState.self, from: $0) }
    }

    /// Made-up names for the widget gallery.
    private var sample: BoardState {
        var b = BoardState()
        b.config.people = ["Maya", "Jonas", "Priya", "Tom"].enumerated().map { Person(id: $0, name: $1) }
        b.config.trashStart = Day(date: Date()).dueSunday
        b.config.makePairs()
        return b
    }

    func placeholder(in context: Context) -> Entry { Entry(date: Date(), board: sample) }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: Date(), board: cached ?? sample))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        Task {
            let now = Date()
            let fresh = try? await Self.service.loadWeek(today: Day(date: now))
            if let fresh { UserDefaults.standard.set(try? JSONEncoder().encode(fresh), forKey: Self.cacheKey) }
            let board = fresh ?? cached
            // Redraw at midnight for "due tomorrow", and look again in half an hour.
            let midnight = Calendar.current.startOfDay(for: now).addingTimeInterval(26 * 3600)
            let nextDay = Calendar.current.startOfDay(for: midnight)
            completion(Timeline(entries: [Entry(date: now, board: board), Entry(date: nextDay, board: board)],
                                policy: .after(now.addingTimeInterval(fresh == nil ? 15 * 60 : 30 * 60))))
        }
    }
}

struct ChoreWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry

    var body: some View {
        switch family {
        case .accessoryInline:
            Label(line, systemImage: "trash.fill")
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Label("Trash", systemImage: "trash.fill").font(.headline).widgetAccentable()
                Text(who ?? "Open the app once").font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.6)
                if who != nil { Text(status).font(.caption) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .containerBackground(.clear, for: .widget)
        default:
            WidgetBoard(board: entry.board, today: entry.today, size: family == .systemSmall ? .small : .medium)
                .containerBackground(Color.board, for: .widget)
        }
    }

    private var who: String? { entry.board.flatMap { b in b.trashPerson(on: entry.today).map(b.config.name(of:)) } }
    private var status: String {
        let due = entry.today.dueSunday
        return WidgetBoard.status(due: due, today: entry.today, done: entry.board?.trashDone.contains(due) == true)
    }
    private var line: String { who.map { "\($0) · \(status)" } ?? "Chore Board" }
}

@main
struct ChoreWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ChoreWidget", provider: Provider()) { ChoreWidgetView(entry: $0) }
            .configurationDisplayName("Whose turn?")
            .description("This week's trash and kitchen duty.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryInline, .accessoryRectangular])
    }
}
