import AlarmKit
import CryptoKit
import SwiftUI
import UserNotifications

private struct WakeMetadata: AlarmMetadata {}

extension Event {
    var alarmID: UUID {
        let bytes = Array(SHA256.hash(data: Data((key + summary).utf8)))
        return UUID(
            uuid: (
                bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
            ))
    }
}

struct Receipt: Identifiable {
    let id: String
    let date: Date
    let kind: Event.Kind
    let label: String
}

@MainActor @Observable final class Reminders {
    var busy = false
    var issues: [String] = []
    var actual: [Receipt] = []
    var wakeState = "檢查中"
    var noticeState = "檢查中"
    var limited = false
    private var queued: Timetable?
    private let center = UNUserNotificationCenter.current()
    private let manager = AlarmManager.shared

    // 合併快速連續編輯，前一輪結束後才套用最新課表。
    func refresh(_ table: Timetable) {
        queued = table
        guard !busy else { return }
        busy = true
        Task {
            while let next = queued {
                queued = nil
                await apply(next)
            }
            busy = false
        }
    }

    private func apply(_ table: Timetable) async {
        let p = table.prefs
        issues = []
        if p.wake && manager.authorizationState == .notDetermined {
            do { _ = try await manager.requestAuthorization() } catch {
                issues.append("鬧鐘授權失敗 · \(error.localizedDescription)")
            }
        }
        var settings = await center.notificationSettings()
        if p.notices && settings.authorizationStatus == .notDetermined {
            do { _ = try await center.requestAuthorization(options: [.alert, .sound]) } catch {
                issues.append("通知授權失敗 · \(error.localizedDescription)")
            }
            settings = await center.notificationSettings()
        }
        let wakeOK = manager.authorizationState == .authorized
        let noticesOK = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        wakeState = wakeOK ? "已授權" : manager.authorizationState == .notDetermined ? "未詢問" : "未授權"
        noticeState = noticesOK ? "已授權" : settings.authorizationStatus == .notDetermined ? "未詢問" : "未授權"
        if !wakeOK && p.wake { issues.append("未取得鬧鐘權限，無法排入起床鬧鐘。") }
        if !noticesOK && p.notices { issues.append("未取得通知權限，無法送出課前通知。") }
        if p.notices && noticesOK && settings.soundSetting != .enabled { issues.append("系統未啟用通知音效。") }
        if p.notices && noticesOK && settings.alertSetting != .enabled { issues.append("系統未啟用通知提示。") }

        let plan = Plan(table, now: Date())
        limited = plan.moreNotices || plan.moreWakes
        var receipts: [Receipt] = []
        let wakes = wakeOK ? plan.wakes : []
        let pending = noticesOK ? plan.notices : []
        if manager.authorizationState != .notDetermined {
            do {
                // 這個 App 的 AlarmKit 僅用於起床鬧鐘。保留正在響的鬧鐘。
                let scheduled = try manager.alarms.filter { $0.state == .scheduled }
                let wanted = Set(wakes.map(\.alarmID))
                for alarm in scheduled where !wanted.contains(alarm.id) {
                    do { try manager.cancel(id: alarm.id) } catch {
                        issues.append("舊鬧鐘取消失敗 · \(error.localizedDescription)")
                    }
                }
                let existing = Set(scheduled.map(\.id))
                for event in wakes where !existing.contains(event.alarmID) {
                    let stop = AlarmButton(text: "關閉", textColor: .white, systemImageName: "stop.fill")
                    let alert = AlarmPresentation.Alert(
                        title: "起床 · \(event.course.name)", stopButton: stop, secondaryButton: nil,
                        secondaryButtonBehavior: nil)
                    let attributes = AlarmAttributes(
                        presentation: AlarmPresentation(alert: alert), metadata: WakeMetadata(), tintColor: .white)
                    let config = AlarmManager.AlarmConfiguration<WakeMetadata>.alarm(
                        schedule: .fixed(event.date), attributes: attributes)
                    do { _ = try await manager.schedule(id: event.alarmID, configuration: config) } catch {
                        issues.append("從 \(School.label(event.date)) 開始的鬧鐘未排完 · \(error.localizedDescription)")
                        break
                    }
                }
                for alarm in try manager.alarms where alarm.state == .scheduled {
                    guard case .fixed(let date)? = alarm.schedule else { continue }
                    let event = wakes.first { $0.alarmID == alarm.id && $0.date == date }
                    receipts.append(
                        Receipt(id: alarm.id.uuidString, date: date, kind: .wake, label: event?.summary ?? "待移除的舊鬧鐘"))
                }
                if Set(receipts.map(\.id)) != Set(wakes.map { $0.alarmID.uuidString }) {
                    issues.append("系統鬧鐘與預期不符，請核對清單。")
                }
            } catch { issues.append("無法讀取系統鬧鐘 · \(error.localizedDescription)") }
        }

        let previous = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix("shu.") }
        let desired = Set(pending.map(\.key))
        center.removePendingNotificationRequests(
            withIdentifiers: previous.map(\.identifier).filter { !desired.contains($0) })
        for event in pending {
            let content = UNMutableNotificationContent()
            content.title = event.course.name
            content.body = event.summary
            content.sound = .default
            let components = School.calendar.dateComponents(
                [.calendar, .timeZone, .year, .month, .day, .hour, .minute], from: event.date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: event.key, content: content, trigger: trigger))
            } catch {
                issues.append("通知排程失敗 · \(error.localizedDescription)")
                break
            }
        }
        let readback = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix("shu.") }
        for request in readback {
            guard let date = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() else { continue }
            receipts.append(Receipt(id: request.identifier, date: date, kind: .notice, label: request.content.body))
        }
        let verified = receipts.filter { $0.kind == .notice }.filter { r in
            pending.contains { $0.key == r.id && $0.date == r.date && $0.summary == r.label }
        }
        if readback.count != desired.count || verified.count != desired.count { issues.append("系統通知與預期不符，請核對清單。") }
        actual = receipts.sorted { $0.date < $1.date }
    }
}

struct ReminderPage: View {
    let store: Store
    @Environment(\.openURL) private var openURL
    private var service: Reminders { store.reminders }
    private var actual: [Receipt] { service.actual.filter { $0.date > store.now } }
    private func preference<T>(_ key: WritableKeyPath<Preferences, T>) -> Binding<T> {
        Binding(
            get: { store.table.prefs[keyPath: key] },
            set: { value in
                var next = store.table
                next.prefs[keyPath: key] = value
                store.save(next)
            })
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("自動 · \(store.active?.title ?? "假期停響")　預覽不影響排程").font(.footnote).foregroundStyle(.secondary)
                Hero {
                    Text("下一個起床鬧鐘").foregroundStyle(.secondary).font(.subheadline.bold())
                    if let next = actual.first(where: { $0.kind == .wake }) {
                        Text(School.time(next.date)).font(.system(size: 44, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text("\(School.label(next.date))　\(next.label)")
                    } else {
                        Text(service.busy ? "核對中…" : "尚無已排入的鬧鐘").font(.title3.bold())
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("每天首堂課前起床", isOn: preference(\.wake)).tint(.gray)
                    Stepper("提前 \(store.table.prefs.wakeLead) 分鐘", value: preference(\.wakeLead), in: 5...360, step: 5)
                    Text("AlarmKit · \(service.wakeState)").font(.footnote).foregroundStyle(.secondary)
                    Divider()
                    Toggle("每堂課前通知", isOn: preference(\.notices)).tint(.gray)
                    Stepper("提前 \(store.table.prefs.noticeLead) 分鐘", value: preference(\.noticeLead), in: 1...120)
                    Text("本機通知 · \(service.noticeState)").font(.footnote).foregroundStyle(.secondary)
                }.panel()
                if !service.issues.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(service.issues.indices, id: \.self) {
                            Text(service.issues[$0]).foregroundStyle(.orange)
                        }
                        Button("開啟系統設定") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }.panel()
                }
                HStack {
                    Text("系統已排入 · \(actual.count) 筆").font(.headline)
                    Spacer()
                    if service.busy { ProgressView() } else { Button("重新核對") { store.reminders.refresh(store.table) } }
                }
                if service.limited {
                    Text("分批安排最近 24 個鬧鐘、56 則通知。請在清單用完前重新打開 App 補排。").font(.footnote).foregroundStyle(.orange)
                }
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(actual) { item in
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(School.label(item.date))　\(School.time(item.date))").monospacedDigit().bold()
                                Text(item.label).font(.subheadline).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: item.kind == .wake ? "alarm" : "bell").foregroundStyle(.primary)
                        }
                        Divider()
                    }
                }
            }.padding(.horizontal, 20)
        }
    }
}
