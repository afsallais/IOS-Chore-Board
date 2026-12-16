import SwiftUI
import ChoreCore

// The web board's colours: enamel-blue station sign, yellow lettering.
extension Color {
    static let wall = Color(red: 0.024, green: 0.082, blue: 0.204)
    static let board = Color(red: 0.039, green: 0.169, blue: 0.431)
    static let frame = Color(red: 0.114, green: 0.290, blue: 0.659)
    static let cell = Color(red: 0.027, green: 0.118, blue: 0.302)
    static let ink = Color(red: 0.024, green: 0.090, blue: 0.247)
    static let paper = Color(red: 0.965, green: 0.945, blue: 0.871)
    static let muted = Color(red: 0.663, green: 0.741, blue: 0.902)
    static let hairline = Color.paper.opacity(0.18)
    static let signal = Color(red: 1.0, green: 0.776, blue: 0.118)
    static let coral = Color(red: 1.0, green: 0.478, blue: 0.349)
    static let go = Color(red: 0.357, green: 0.890, blue: 0.604)
}

extension Font {
    static func sign(_ size: CGFloat, relativeTo style: Font.TextStyle = .title2) -> Font {
        .custom("BarlowCondensed-Bold", size: size, relativeTo: style)
    }
}

extension Day {
    var long: String { date.formatted(.dateTime.weekday(.wide).day().month(.wide)) }
    var short: String { date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
}

/// Filled for the main action, outlined for the rest.
struct SignButton: ButtonStyle {
    var color = Color.signal
    var filled = true
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.sign(20, relativeTo: .body))
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(filled ? Color.ink : color)
            .background(filled ? color : .clear, in: .rect(cornerRadius: 8))
            .overlay { if !filled { RoundedRectangle(cornerRadius: 8).strokeBorder(color, lineWidth: 2) } }
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.5)
    }
}

struct Tag: View {
    let text: String
    var color = Color.signal
    var body: some View {
        Text(text)
            .font(.sign(19, relativeTo: .body))
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 10).padding(.vertical, 3)
            .background(color, in: .rect(cornerRadius: 5))
            .fixedSize()
    }
}

/// Names spelled out in split-flap tiles, one name per line, as large as the width allows.
struct FlapNames: View {
    let names: [String]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach([44, 38, 32, 27, 22, 18], id: \.self) { (width: CGFloat) in
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                        HStack(spacing: 3) {
                            ForEach(Array(name.uppercased().enumerated()), id: \.offset) { i, letter in
                                FlapTile(letter: letter, width: width, index: i)
                            }
                        }
                    }
                }
            }
            // Very long names give up on tiles rather than being cut off.
            VStack(alignment: .leading) { ForEach(names, id: \.self) { Text($0).font(.sign(34)) } }
        }
        .id(names)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(names.formatted(.list(type: .and)))
    }
}

private struct FlapTile: View {
    let letter: Character
    let width: CGFloat
    let index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(String(letter))
            .font(.custom("BarlowCondensed-Bold", fixedSize: width * 1.12))
            .foregroundStyle(Color.paper)
            .frame(width: width, height: width * 1.36)
            .background {
                VStack(spacing: 0) { Color(red: 0.063, green: 0.188, blue: 0.416); Color(red: 0.027, green: 0.102, blue: 0.267) }
            }
            .overlay { Color(red: 0.008, green: 0.039, blue: 0.122).frame(height: 1.5) }
            .clipShape(.rect(cornerRadius: width * 0.12))
            .opacity(letter == " " ? 0 : 1)
            .rotation3DEffect(.degrees(shown || reduceMotion ? 0 : -90), axis: (x: 1, y: 0, z: 0), perspective: 0.4)
            .animation(.easeOut(duration: 0.45).delay(Double(index) * 0.06), value: shown)
            .onAppear { shown = true }
    }
}

struct SyncBadge: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(text).font(.footnote).foregroundStyle(Color.muted)
        }
        .accessibilityElement(children: .combine)
    }
    private var color: Color {
        switch model.sync { case .connecting: .signal; case .live: .go; case .failed: .coral }
    }
    private var text: String {
        switch model.sync {
        case .connecting: "Connecting…"
        case .live: "Up to date"
        case .failed(let why): model.board == nil ? why : "\(why). Showing the last saved board."
        }
    }
}

/// Shown instead of a board before the first sync, or when the household isn't set up.
struct NoBoard: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Group {
            if model.board != nil {
                ContentUnavailableView("No one on the board yet", systemImage: "person.2",
                                       description: Text("Add your household under Settings, or open the web board's settings and tap Save once."))
            } else if case .failed(let why) = model.sync {
                ContentUnavailableView {
                    Label("Can't load the board", systemImage: "wifi.exclamationmark")
                } description: { Text(why) } actions: {
                    Button("Try again") { model.startSyncing() }.buttonStyle(.borderedProminent)
                }
            } else {
                ProgressView("Loading the board…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.wall)
    }
}

private struct ProblemAlert: ViewModifier {
    @Environment(AppModel.self) private var model
    func body(content: Content) -> some View {
        content.alert("That didn't work", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.problem ?? "")
        }
    }
}

extension View {
    /// Shows what went wrong with the last change. Sheets need their own, as they cover the one behind them.
    func problemAlert() -> some View { modifier(ProblemAlert()) }
}
