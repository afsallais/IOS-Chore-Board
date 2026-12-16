import SwiftUI

@main
struct ChoreBoardApp: App {
    var body: some Scene {
        WindowGroup { ChoreBoardView() }
    }
}

struct Chore: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    let icon: String
    var done = false
}

struct ChoreBoardView: View {
    @State private var chores = [
        Chore(title: "Take out the bins", detail: "Kitchen · before 8 PM", icon: "trash.fill"),
        Chore(title: "Sort recycling", detail: "Paper and plastics", icon: "arrow.3.trianglepath"),
        Chore(title: "Wipe the counters", detail: "Kitchen · 5 min", icon: "sparkles"),
        Chore(title: "Water the plants", detail: "Living room", icon: "leaf.fill")
    ]
    @State private var selectedDay = 2
    private var doneCount: Int { chores.filter(\.done).count }
    private let forest = Color(red: 0.19, green: 0.37, blue: 0.28)

    var body: some View {
        ZStack {
            Color(red: 0.96, green: 0.96, blue: 0.94).ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 23) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day()).uppercased())
                                .font(.system(size: 11, weight: .bold, design: .rounded)).tracking(1.2).foregroundStyle(.secondary)
                            Text("Chore Board").font(.system(size: 30, weight: .bold, design: .rounded)).foregroundStyle(Color(red: 0.12, green: 0.2, blue: 0.16))
                        }
                        Spacer()
                        Image(systemName: "person.crop.circle.fill").font(.system(size: 38)).symbolRenderingMode(.palette).foregroundStyle(.white, Color.mint)
                    }
                    HStack(spacing: 4) {
                        ForEach(0..<7) { index in
                            Button { selectedDay = index } label: {
                                VStack(spacing: 9) {
                                    Text(["M","T","W","T","F","S","S"][index]).font(.system(size: 12, weight: .semibold)).foregroundStyle(selectedDay == index ? .white.opacity(0.75) : .secondary)
                                    Text("\(16 + index)").font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(selectedDay == index ? .white : .primary)
                                }.frame(maxWidth: .infinity).padding(.vertical, 12)
                                    .background(selectedDay == index ? forest : .clear, in: RoundedRectangle(cornerRadius: 16))
                            }.buttonStyle(.plain)
                        }
                    }.padding(6).background(.white.opacity(0.8), in: RoundedRectangle(cornerRadius: 22))
                    HStack(spacing: 16) {
                        ZStack {
                            Circle().stroke(.white.opacity(0.22), lineWidth: 6)
                            Circle().trim(from: 0, to: CGFloat(doneCount) / CGFloat(chores.count)).stroke(.white, style: StrokeStyle(lineWidth: 6, lineCap: .round)).rotationEffect(.degrees(-90))
                            Text("\(Int(Double(doneCount) / Double(chores.count) * 100))%").font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(.white)
                        }.frame(width: 56, height: 56)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(doneCount == chores.count ? "All done!" : "A little progress goes a long way").font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(.white)
                            Text("\(doneCount) of \(chores.count) chores completed").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.78))
                        }
                        Spacer(minLength: 0)
                    }.padding(18).background(LinearGradient(colors: [forest, Color(red: 0.15, green: 0.29, blue: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 23))
                    HStack {
                        Text("Today's chores").font(.system(size: 23, weight: .bold, design: .rounded))
                        Spacer()
                        Text("\(chores.count - doneCount) left").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    VStack(spacing: 10) {
                        ForEach($chores) { $chore in
                            Button { withAnimation(.spring(response: 0.32)) { chore.done.toggle() } } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: chore.icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(forest).frame(width: 46, height: 46).background(forest.opacity(0.1), in: RoundedRectangle(cornerRadius: 15))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(chore.title).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(chore.done ? .secondary : .primary).strikethrough(chore.done)
                                        Text(chore.detail).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: chore.done ? "checkmark.circle.fill" : "circle").font(.system(size: 23)).foregroundStyle(chore.done ? Color.green : Color.gray.opacity(0.3))
                                }.padding(13).background(.white, in: RoundedRectangle(cornerRadius: 19))
                            }.buttonStyle(.plain)
                        }
                    }
                    Button {} label: {
                        Label("Add a chore", systemImage: "plus").font(.system(size: 16, weight: .semibold, design: .rounded))
                            .frame(maxWidth: .infinity).padding(.vertical, 16).background(.white, in: RoundedRectangle(cornerRadius: 18))
                    }.buttonStyle(.plain).foregroundStyle(forest)
                    HStack { Image(systemName: "location.fill"); Text("Next collection · Tomorrow, 7:30 AM") }
                        .font(.footnote.weight(.medium)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }.padding(.horizontal, 22).padding(.top, 14).padding(.bottom, 30)
            }
        }.preferredColorScheme(.light)
    }
}
