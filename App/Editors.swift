import SwiftUI

struct TermsPage: View {
    let store: Store
    @Environment(\.dismiss) var dismiss
    var body: some View {
        List {
            Button {
                store.select(nil)
                dismiss()
            } label: {
                Label(
                    "自動切換 · " + (store.active?.title ?? "假期"),
                    systemImage: store.preview == nil ? "checkmark.circle.fill" : "calendar")
            }
            Section("預覽與管理") {
                ForEach(store.table.terms) { t in
                    HStack {
                        Button {
                            store.select(t.id)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(t.title).bold()
                                Text(t.range).font(.caption).foregroundStyle(.secondary)
                            }
                        }.buttonStyle(.plain)
                        Spacer()
                        NavigationLink {
                            TermEditor(store: store, term: t, fresh: false)
                        } label: {
                            Image(systemName: "pencil").accessibilityLabel("編輯學期")
                        }.fixedSize()
                    }
                }
                NavigationLink("新增學期") { TermEditor(store: store, term: Term.draft(store.now), fresh: true) }
            }
            Text("預覽不會改變提醒。假期可先查看下學期，開學後依日期自動接續。").font(.footnote).foregroundStyle(.secondary)
        }.navigationTitle("學期").toolbar { Button("完成") { dismiss() } }
    }
}

struct TermEditor: View {
    let store: Store
    @State var term: Term
    let fresh: Bool
    @Environment(\.dismiss) var dismiss
    var body: some View {
        let issue = term.issue(in: store.table.terms)
        Form {
            TextField("學期名稱", text: $term.title)
            DatePicker("開學", selection: $term.from, displayedComponents: .date)
            DatePicker("結束", selection: $term.to, displayedComponents: .date)
            if fresh { Text("日期為參考值，請依校曆確認。結束當日仍有課。").font(.footnote).foregroundStyle(.secondary) }
            if let issue { Text(issue).foregroundStyle(.orange) }
        }
        .navigationTitle(fresh ? "建立學期" : "編輯學期")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("儲存") {
                    term.from = School.day(term.from)
                    term.to = School.day(term.to)
                    if store.put(term) {
                        store.select(term.contains(store.now) ? nil : term.id)
                        dismiss()
                        store.sheet = nil
                    }
                }.disabled(issue != nil)
            }
        }
    }
}

struct CourseEditor: View {
    @State var course: Course
    let others: [Course]
    let removable: Bool
    var allowClash = false
    let finish: (Course?) -> Bool
    @State private var deleting = false
    @Environment(\.dismiss) var dismiss
    private var clashes: [Course] { others.filter { $0.id != course.id && $0.overlaps(course) } }
    var body: some View {
        Form {
            Section("課程") {
                TextField("課名", text: $course.name)
                TextField("教室，例如 M405", text: $course.room).textInputAutocapitalization(.characters)
                if !course.room.isEmpty {
                    Text(Campus.local?.resolve(course.room).detail ?? "").font(.caption).foregroundStyle(.secondary)
                }
                TextField("授課老師", text: $course.teacher)
            }
            Section(course.hours) {
                Picker("星期", selection: $course.day) {
                    ForEach(1...7, id: \.self) { Text("週" + School.days[$0]).tag($0) }
                }
                Stepper("第 \(course.start) 節開始", value: $course.start, in: 1...14)
                    .onChange(of: course.start) { _, v in course.end = max(v, course.end) }
                Stepper("第 \(course.end) 節結束", value: $course.end, in: course.start...14)
                ForEach(clashes) { c in Text("與「\(c.name)」衝堂").foregroundStyle(.orange) }
            }
            Section("個人記錄") {
                TextField("筆記", text: $course.note, axis: .vertical)
                Stepper("缺席 \(course.absences) 次", value: $course.absences, in: 0...max(999, course.absences))
                HStack {
                    ForEach(Course.colors, id: \.self) { value in
                        Button {
                            course.color = value
                        } label: {
                            Circle().fill(Color(course: Course(color: value))).frame(maxWidth: 36)
                                .overlay {
                                    if value == course.color {
                                        Image(systemName: "checkmark").foregroundStyle(Color.ink)
                                    }
                                }
                        }.buttonStyle(.plain).accessibilityLabel("課程色 \(value)")
                    }
                }
            }
            if removable { Button("刪除這堂課", role: .destructive) { deleting = true } }
        }
        .navigationTitle(removable ? "編輯課程" : "新增課程")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("儲存") {
                    course.name = course.name.clean
                    course.room = course.room.clean.uppercased()
                    if finish(course) { dismiss() }
                }.disabled(!course.valid || (!allowClash && !clashes.isEmpty))
            }
        }
        .confirmationDialog("刪除「\(course.name)」？", isPresented: $deleting, titleVisibility: .visible) {
            Button("刪除", role: .destructive) { if finish(nil) { dismiss() } }
        }
    }
}

struct SettingsPage: View {
    let store: Store
    @State private var restoring = false
    @State private var copied = false
    @Environment(\.dismiss) var dismiss
    var body: some View {
        List {
            if let t = store.sheetTerm {
                Section(t.title) {
                    NavigationLink("編輯學期日期") { TermEditor(store: store, term: t, fresh: false) }
                    Button(copied ? "已複製 SHU1 備份碼" : "複製本學期備份碼") {
                        do {
                            UIPasteboard.general.setItems(
                                [["public.utf8-plain-text": try Legacy(t, store.table.prefs).code()]],
                                options: [.localOnly: true])
                            copied = true
                        } catch { store.failure = error.localizedDescription }
                    }
                    if let previous = t.beforeImport {
                        Button("還原到上次匯入前（\(previous.courses.count) 堂）", role: .destructive) { restoring = true }
                            .confirmationDialog(
                                "將覆蓋匯入後的課程修改，並還原匯入時有勾選的日期或提醒分鐘數。", isPresented: $restoring, titleVisibility: .visible
                            ) {
                                Button("確認還原", role: .destructive) {
                                    do {
                                        if store.save(try store.table.restoring(t.id)) { dismiss() }
                                    } catch { store.failure = error.localizedDescription }
                                }
                            }
                    }
                }
            }
            Section("關於世新課表") {
                Text("所有日期與提醒以台北時間為準。截圖只在裝置上辨識，離開匯入頁即釋放。")
                Text("校園圖與節次沿用舊版資料，步行路線僅供參考。")
            }.font(.footnote)
        }.navigationTitle("設定").toolbar { Button("完成") { dismiss() } }
    }
}
