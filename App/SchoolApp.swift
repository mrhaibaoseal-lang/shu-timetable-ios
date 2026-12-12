import Combine
import SwiftData
import SwiftUI
import UserNotifications

@Model final class LocalTable {
    @Attribute(.unique) var key: String
    var payload: Data
    init(_ data: Data) {
        key = "timetable-v1"
        payload = data
    }
}

@MainActor @Observable final class Store {
    private var container: ModelContainer?
    private(set) var table = Timetable()
    var failure: String?
    var ready = false
    var preview: UUID?
    var now = Date()
    var date = School.day(Date())
    var page = 0
    var room = ""
    var sheet: Panel? {
        didSet {
            if oldValue == nil && sheet != nil { sheetTermID = term?.id }
            if sheet == nil { sheetTermID = nil }
        }
    }
    private var sheetTermID: UUID?
    var sheetTerm: Term? { table.terms.first { $0.id == sheetTermID } }
    let reminders = Reminders()
    var term: Term? { table.terms.first { $0.id == preview } ?? table.automatic(now) }
    var active: Term? { table.current(now) }

    enum Panel: Identifiable {
        case settings, terms, add
        case edit(Course)
        case createTerm
        var id: String {
            switch self {
            case .terms: "terms"
            case .settings: "settings"
            case .add: "add"
            case .edit(let c): c.id.uuidString
            case .createTerm: "create"
            }
        }
    }
    init() {
        do {
            let db = try ModelContainer(for: LocalTable.self)
            container = db
            if let saved = try db.mainContext.fetch(FetchDescriptor<LocalTable>()).first {
                table = try JSONDecoder().decode(Timetable.self, from: saved.payload)
            }
            ready = true
        } catch { failure = "讀取失敗，已停止寫入。\(error.localizedDescription)" }
    }

    @discardableResult
    func save(_ next: Timetable) -> Bool {
        guard ready, let db = container?.mainContext else { return false }
        do {
            let data = try JSONEncoder().encode(next)
            if let row = try db.fetch(FetchDescriptor<LocalTable>()).first {
                row.payload = data
            } else {
                db.insert(LocalTable(data))
            }
            try db.save()
            table = next
            reminders.refresh(next)
            return true
        } catch {
            db.rollback()
            failure = "儲存失敗。\(error.localizedDescription)"
            return false
        }
    }
    func put(_ term: Term) -> Bool {
        if let problem = term.issue(in: table.terms) {
            failure = problem
            return false
        }
        var copy = table
        copy.terms.removeAll { $0.id == term.id }
        copy.terms.append(term)
        copy.terms.sort { $0.from > $1.from }
        return save(copy)
    }
    func select(_ id: UUID?) {
        preview = id
        date = id == nil || term?.contains(now) == true ? School.day(now) : term?.from ?? School.day(now)
    }
    func tick(_ new: Date) {
        let old = School.day(now)
        now = new
        if School.day(new) != old {
            if preview == nil && date == old { date = School.day(new) }
            reminders.refresh(table)
        }
    }
    func locate(_ room: String) {
        self.room = room
        page = 2
    }
}

final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }
}

@main struct SchoolApp: App {
    @State private var store = Store()
    private let delegate = NotificationDelegate()
    init() { UNUserNotificationCenter.current().delegate = delegate }
    var body: some Scene {
        WindowGroup {
            Shell(store: store)
                .preferredColorScheme(.dark)
                .tint(.ice)
                .environment(\.locale, Locale(identifier: "zh_Hant_TW"))
                .environment(\.calendar, School.calendar)
                .environment(\.timeZone, School.calendar.timeZone)
        }
    }
}

struct Shell: View {
    @Bindable var store: Store
    @Environment(\.scenePhase) private var phase
    private let titles = ["今天", "週課表", "校園圖", "提醒"]
    var body: some View {
        TabView(selection: $store.page) {
            ForEach(0..<4, id: \.self) { i in
                Tab(titles[i], systemImage: ["house", "calendar", "map", "bell"][i], value: i) {
                    VStack(spacing: 12) {
                        header(i)
                        if !store.ready {
                            ContentUnavailableView(
                                "無法開啟資料庫", systemImage: "externaldrive.badge.exclamationmark",
                                description: Text(store.failure ?? "請重新開啟 App"))
                        } else if i == 2 {
                            MapPage(store: store)
                        } else if i == 3 {
                            ReminderPage(store: store)
                        } else if let term = store.term {
                            if i == 0 { Today(store: store, term: term) } else { Week(store: store, term: term) }
                        } else {
                            Spacer()
                            Hero {
                                Text("第一份課表").font(.title.bold())
                                Text("先設定開學與結束日期，再匯入課程或手動新增。").foregroundStyle(.secondary)
                                Button("建立學期", systemImage: "plus") { store.sheet = .createTerm }.buttonStyle(
                                    .borderedProminent)
                            }.padding()
                            Spacer()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background(Color.ink)
                }
            }
        }
        .sheet(item: $store.sheet) { panel in
            NavigationStack {
                switch panel {
                case .terms: TermsPage(store: store)
                case .createTerm: TermEditor(store: store, term: Term.draft(store.now), fresh: true)
                case .settings: SettingsPage(store: store)
                case .add:
                    if let term = store.sheetTerm { ImportPage(store: store, original: term) }
                case .edit(let c):
                    if let term = store.sheetTerm {
                        CourseEditor(
                            course: c, others: term.courses, removable: term.courses.contains(where: { $0.id == c.id })
                        ) { updated in
                            var copy = term
                            copy.courses.removeAll { $0.id == c.id }
                            if let updated { copy.courses.append(updated) }
                            return store.put(copy)
                        }
                    }
                }
            }.errorAlert(store)
        }
        .onReceive(Timer.publish(every: 15, on: .main, in: .common).autoconnect()) { store.tick($0) }
        .onChange(of: phase, initial: true) { _, value in
            if value == .active && store.ready {
                store.tick(Date())
                store.reminders.refresh(store.table)
            }
        }
        .errorAlert(store)
    }

    private func header(_ index: Int) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(titles[index]).font(.largeTitle.bold())
                Button {
                    store.sheet = .terms
                } label: {
                    HStack(spacing: 5) {
                        Text((store.preview == nil ? "" : "預覽 · ") + (store.term?.title ?? "選擇學期"))
                        Image(systemName: "chevron.down").font(.caption2.bold())
                    }.font(.subheadline.weight(.medium)).lineLimit(1)
                }
            }
            Spacer()
            Button("設定", systemImage: "slider.horizontal.3") { store.sheet = .settings }
                .labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle)
            Button("匯入或新增", systemImage: "plus") { store.sheet = store.term == nil ? .createTerm : .add }
                .labelStyle(.iconOnly).buttonStyle(.borderedProminent).buttonBorderShape(.circle)
        }.padding(.horizontal, 20).padding(.top, 6).disabled(!store.ready)
    }
}

extension View {
    func errorAlert(_ store: Store) -> some View {
        alert(
            "世新課表",
            isPresented: Binding(get: { store.ready && store.failure != nil }, set: { if !$0 { store.failure = nil } })
        ) {
            Button("好") { store.failure = nil }
        } message: {
            Text(store.failure ?? "")
        }
    }
    func panel() -> some View {
        padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 22))
    }
}

extension Color {
    static let ice = Color(red: 0.51, green: 0.84, blue: 1)
    static let ink = Color(red: 0.028, green: 0.055, blue: 0.095)
    static let panel = Color(red: 0.075, green: 0.115, blue: 0.17)
    init(course: Course) {
        let hex = UInt64(course.color.dropFirst(), radix: 16) ?? 0x83D6FF
        self.init(
            red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

struct Hero<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            .background(alignment: .bottomTrailing) {
                Canvas { ctx, size in
                    let w = size.width
                    let h = size.height
                    var path = Path()
                    for i in 0...8 {
                        let x = w * CGFloat(i) / 8
                        let y = h * (0.08 + abs(0.60 - CGFloat(i) / 8) * 0.52)
                        path.move(to: CGPoint(x: x, y: y))
                        path.addLine(to: CGPoint(x: x, y: h))
                    }
                    for i in 0...9 {
                        let y = h * (0.08 + CGFloat(i) * 0.113)
                        path.move(to: CGPoint(x: 0, y: y + h * 0.31))
                        path.addLine(to: CGPoint(x: w * 0.60, y: y))
                        path.addLine(to: CGPoint(x: w, y: y + h * 0.21))
                    }
                    ctx.stroke(path, with: .color(.ice.opacity(0.27)), lineWidth: 1)
                }.frame(width: 122, height: 128)
            }
            .background(
                LinearGradient(
                    colors: [Color(red: 0.06, green: 0.18, blue: 0.30), Color(red: 0.08, green: 0.33, blue: 0.50)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            .clipShape(RoundedRectangle(cornerRadius: 26))
            .overlay(RoundedRectangle(cornerRadius: 26).stroke(Color.ice.opacity(0.24)))
    }
}
