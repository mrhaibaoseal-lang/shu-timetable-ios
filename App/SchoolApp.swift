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
    private var lastPayload: Data?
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
        #if ISOLATION_TESTS && targetEnvironment(simulator)
        defer { runIsolationProbe() }
        #endif
        do {
            // 簽名可能帶入 App Group。只開啟本 App 的專屬資料庫，不探查或遷移舊共用儲存。
            let support = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask,
                appropriateFor: nil, create: true
            ).resolvingSymlinksInPath()
            let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).resolvingSymlinksInPath()
            let privateSupport = home.appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Application Support", isDirectory: true)
            let storeURL = support.appendingPathComponent("shutimetable.store", isDirectory: false)
            guard support.path == privateSupport.path,
                storeURL.resolvingSymlinksInPath().path == storeURL.path
            else {
                failure = "無法確認課表資料庫位於本 App 的專屬資料夾，已停止讀寫。"
                return
            }

            // SwiftData 的 url: 初始化方法沒有 groupContainer: 參數，開啟前驗證實際設定。
            let configuration = ModelConfiguration(url: storeURL, cloudKitDatabase: .none)
            guard configuration.url.standardizedFileURL == storeURL.standardizedFileURL,
                configuration.groupAppContainerIdentifier == nil
            else {
                failure = "課表資料庫位置不符或使用了共用群組，已停止讀寫。"
                return
            }
            let db = try ModelContainer(for: LocalTable.self, configurations: configuration)
            db.mainContext.autosaveEnabled = false
            if let saved = try checkedRow(db.mainContext) {
                table = try JSONDecoder().decode(Timetable.self, from: saved.payload)
                lastPayload = saved.payload
            }
            container = db
            ready = true
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-showCampusMap") {
                page = 2
            }
            #endif
        } catch { failure = "讀取失敗，已停止寫入。\(error.localizedDescription)" }
    }

    private func checkedRow(_ context: ModelContext) throws -> LocalTable? {
        var query = FetchDescriptor<LocalTable>()
        query.fetchLimit = 2
        let rows = try context.fetch(query)
        guard rows.count <= 1, rows.allSatisfy({ $0.key == "timetable-v1" }) else {
            throw InputError("無法確認課表資料歸屬，已停止讀寫。")
        }
        return rows.first
    }

    @discardableResult
    func save(_ next: Timetable) -> Bool {
        guard ready, let db = container?.mainContext else { return false }
        do {
            let data = try JSONEncoder().encode(next)
            let saved = try checkedRow(db)
            guard saved?.payload == lastPayload else {
                throw InputError("資料與上次讀取不符，請重新開啟 App。")
            }
            if let row = saved {
                row.payload = data
            } else {
                db.insert(LocalTable(data))
            }
            try db.save()
            lastPayload = data
            table = next
            reminders.refresh(next)
            return true
        } catch {
            db.rollback()
            ready = false
            failure = "儲存失敗，已停止讀寫。\(error.localizedDescription)"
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
        guard ready else { return }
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
                .tint(.white)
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
                                Button("建立學期", systemImage: "plus") { store.sheet = .createTerm }
                                    .buttonStyle(.borderedProminent).foregroundStyle(.black)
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
                    }.font(.subheadline.weight(.medium)).lineLimit(1).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("設定", systemImage: "slider.horizontal.3") { store.sheet = .settings }
                .labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle)
            Button("匯入或新增", systemImage: "plus") { store.sheet = store.term == nil ? .createTerm : .add }
                .labelStyle(.iconOnly).buttonStyle(.borderedProminent).buttonBorderShape(.circle).foregroundStyle(.black)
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
    static let ink = Color.black
    static let panel = Color(white: 0.105)
    init(course: Course) {
        let hex = UInt64(course.color.dropFirst(), radix: 16) ?? 0xCECECE
        // 只調整顯示飽和度，保留舊課表與備份的原色碼。
        let r = Double((hex >> 16) & 255) / 255
        let g = Double((hex >> 8) & 255) / 255
        let b = Double(hex & 255) / 255
        let gray = (r + g + b) / 3
        func muted(_ value: Double) -> Double { gray + (value - gray) * 0.62 }
        self.init(red: muted(r), green: muted(g), blue: muted(b))
    }
}

struct Hero<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            .background(Color(white: 0.145), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}
