import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct ImportPage: View {
    let store: Store
    let original: Term
    @Environment(\.dismiss) private var dismiss
    @State private var source = ""
    @State private var photo: PhotosPickerItem?
    @State private var scan: Scan?
    @State private var reading = Reading()
    @State private var replace: Set<UUID> = []
    @State private var busy = false
    @State private var reviewing = false
    @State private var file = false
    @State private var editing: Course?
    @State private var message = ""
    @State private var confirming = false
    @State private var enlarged = false
    @State private var verified = false
    @State private var useDates = false
    @State private var useMinutes = false
    @State private var ai: Reading?

    private var diff: Difference {
        Difference(old: original.courses, incoming: reading.courses, replace: replace, backup: reading.backup)
    }
    private var destination: Term {
        var t = original
        if useDates, let s = reading.settings, let a = School.parse(s.semStart ?? ""),
            let b = School.parse(s.semEnd ?? "")
        {
            t.from = a
            t.to = b
        }
        return t
    }
    private func preview(_ result: Reading) {
        reading = result
        replace = []
        useDates = false
        useMinutes = false
        verified = false
        reviewing = true
        message = result.courses.isEmpty ? "沒有辨識到課程，可修改原文或手動補課。" : ""
    }
    private func parse() {
        do { preview(try Reading.read(source)) } catch { message = error.localizedDescription }
    }
    var body: some View {
        Form {
            Section { Text("\(original.title) · 原有 \(original.courses.count) 堂").font(.subheadline) }
            if !message.isEmpty { Text(message).foregroundStyle(.orange) }
            if busy { ProgressView("正在裝置上處理…") }
            if reviewing {
                if let scan { imageSection(scan) }
                review
            } else {
                inputs
            }
        }
        .disabled(busy)
        .onChange(of: useMinutes) { _, _ in verified = false }
        .onChange(of: useDates) { _, _ in verified = false }
        .navigationTitle(reviewing ? "核對課表" : "新增與匯入")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            if reviewing {
                ToolbarItem(placement: .confirmationAction) {
                    Button("確認匯入") { confirming = true }
                        .disabled(!diff.allowed || busy || !verified || destination.issue(in: store.table.terms) != nil)
                }
            }
        }
        .interactiveDismissDisabled(reviewing && !reading.courses.isEmpty)
        .confirmationDialog(
            "新增 \(diff.added.count) 堂、取代 \(diff.removed.count) 堂，保留其餘課程。", isPresented: $confirming,
            titleVisibility: .visible
        ) {
            Button("寫入「\(original.title)」") { commit() }
        }
        .sheet(item: $editing) { c in
            NavigationStack {
                CourseEditor(
                    course: c, others: reading.courses, removable: reading.courses.contains { $0.id == c.id },
                    allowClash: true
                ) { updated in
                    reading.courses.removeAll { $0.id == c.id }
                    if let updated { reading.courses.append(updated) }
                    reading.courses.sort(by: Course.order)
                    replace = []
                    verified = false
                    return true
                }
            }
        }
        .sheet(isPresented: $enlarged) {
            if let scan { OriginalImage(image: scan.image) }
        }
        .fileImporter(isPresented: $file, allowedContentTypes: [.json, .plainText]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                source = try String(contentsOf: url, encoding: .utf8)
                scan = nil
                parse()
            } catch { message = error.localizedDescription }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                busy = true
                defer {
                    busy = false
                    photo = nil
                }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        throw InputError("照片讀取失敗")
                    }
                    let result = try await Task.detached(priority: .userInitiated) { try Recognition.scan(data) }.value
                    scan = result
                    source = result.text
                    preview(result.reading)
                } catch { message = error.localizedDescription }
            }
        }
    }

    @ViewBuilder private var inputs: some View {
        Section {
            Button("手動新增一堂", systemImage: "square.and.pencil") {
                store.sheet = .edit(
                    Course(
                        day: School.weekday(store.date),
                        color: Course.colors[original.courses.count % Course.colors.count]))
            }
            PhotosPicker(selection: $photo, matching: .images) { Label("選擇課表截圖", systemImage: "photo") }
            Button("開啟 JSON 或文字檔", systemImage: "doc") { file = true }
        } footer: {
            Text("截圖由裝置上的 Vision 辨識，不會上傳。請保留星期和節次欄。")
        }
        Section {
            TextEditor(text: $source).frame(minHeight: 130).autocorrectionDisabled()
            Button("解析並預覽") { parse() }.disabled(source.clean.isEmpty)
        } header: {
            Text("貼上 SHU1、JSON、清單或 Tab 分隔的表格")
        } footer: {
            Text("每行一堂，例如「週三 3-4 傳播理論 J401」。舊備份內的 API 金鑰不會匯入。")
        }
    }
    @ViewBuilder private func imageSection(_ scan: Scan) -> some View {
        Section("原圖核對") {
            Button {
                enlarged = true
            } label: {
                Image(decorative: scan.image, scale: 1).resizable().scaledToFit().frame(maxHeight: 220)
            }
            Text("點原圖可放大。請逐一核對星期、連堂起訖與空格，辨識可能漏課。").font(.footnote)
            if Recognition.available {
                Button("用裝置端 AI 整理辨識文字", systemImage: "sparkles") {
                    Task {
                        busy = true
                        defer { busy = false }
                        do { ai = try await Recognition.assist(scan.text) } catch { message = "裝置端整理失敗，可繼續手動核對。" }
                    }
                }
                if let ai {
                    Text("AI 建議 · 點選可加入待核對清單").font(.caption)
                    if ai.courses.isEmpty { Text("沒有可用建議").foregroundStyle(.secondary) }
                    ForEach(ai.courses) { c in
                        Button("+ \(c.slot) \(c.name) \(c.room)") {
                            reading.courses.append(c)
                            verified = false
                        }.disabled(reading.courses.contains { $0.matches(c) })
                    }
                }
            } else {
                Text("裝置端 AI 目前不可用，可直接點課程校正。").font(.footnote).foregroundStyle(.secondary)
            }
            DisclosureGroup("Vision 辨識原文") { Text(scan.text).font(.caption).textSelection(.enabled) }
        }
    }

    @ViewBuilder private var review: some View {
        Section("待核對 · \(reading.courses.count) 堂") {
            ForEach(reading.courses.sorted(by: Course.order)) { c in
                Button {
                    editing = c
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(c.name).bold()
                        Text("\(c.slot) · \(c.room) \(c.teacher)").font(.footnote).foregroundStyle(.secondary)
                        if !c.note.isEmpty || c.absences > 0 { Text("缺席 \(c.absences) 次　\(c.note)").font(.caption) }
                    }
                }
            }
            Button("補上一堂", systemImage: "plus") { editing = Course() }
            Button("返回修改來源") {
                reviewing = false
                ai = nil
                message = ""
            }
        }
        if !reading.warnings.isEmpty {
            Section("未能解析 · 請核對") {
                ForEach(reading.warnings.indices, id: \.self) {
                    Text(reading.warnings[$0]).font(.footnote).foregroundStyle(.orange)
                }
            }
        }
        if let s = reading.settings {
            Section("備份設定") {
                if let a = s.semStart, let b = s.semEnd, School.parse(a) != nil, School.parse(b) != nil {
                    Toggle("採用備份日期 \(a) ～ \(b)", isOn: $useDates).tint(.gray)
                }
                if let wake = s.alarmMins, let notice = s.remindMins, (5...360).contains(wake),
                    (1...120).contains(notice)
                {
                    Toggle("更新全域起床與通知提前時間為 \(wake)／\(notice) 分鐘", isOn: $useMinutes).tint(.gray)
                }
                if let issue = destination.issue(in: store.table.terms) { Text(issue).foregroundStyle(.orange) }
            }
        }
        let affected = original.courses.filter { old in
            reading.courses.contains { c in
                old.overlaps(c)
                    && (!old.matches(c)
                        || (reading.backup
                            && (old.note != c.note || old.color != c.color || old.absences != c.absences)))
            }
        }
        if !affected.isEmpty {
            Section("選擇要取代的原課程") {
                ForEach(affected) { c in
                    Toggle(
                        "\(c.slot) \(c.name) \(c.room)",
                        isOn: Binding(
                            get: { replace.contains(c.id) },
                            set: { checked in
                                if checked { replace.insert(c.id) } else { replace.remove(c.id) }
                                verified = false
                            })).tint(.gray)
                }
            }
        }
        Section("差異預覽") {
            Text("新增 \(diff.added.count) · 取代 \(diff.removed.count) · 略過重複 \(diff.duplicates)")
            ForEach(diff.added) { Text("＋ \($0.slot) \($0.name) \($0.room)").foregroundStyle(Color.primary) }
            ForEach(diff.removed) { Text("－ \($0.slot) \($0.name) \($0.room)").foregroundStyle(.orange) }
            ForEach(diff.problems.indices, id: \.self) { Text(diff.problems[$0]).foregroundStyle(.orange) }
            Text("其餘 \(original.courses.count - diff.removed.count) 堂保留。設定可還原最近一次匯入前的課程。").font(.footnote)
            Toggle("已核對課程和節次", isOn: $verified).tint(.gray).disabled(!diff.allowed)
        }
    }

    private func commit() {
        guard diff.allowed, verified, store.table.terms.contains(original),
            destination.issue(in: store.table.terms) == nil
        else {
            message = "學期或課程已變更，請重新核對。"
            return
        }
        var t = destination
        t.beforeImport = ImportSnapshot(original, store.table.prefs, dates: useDates, minutes: useMinutes)
        t.courses = diff.result
        var next = store.table
        next.terms = next.terms.map { $0.id == t.id ? t : $0 }
        if useMinutes, let wake = reading.settings?.alarmMins, let notice = reading.settings?.remindMins {
            next.prefs.wakeLead = wake
            next.prefs.noticeLead = notice
        }
        if store.save(next) {
            store.select(t.contains(store.now) ? nil : t.id)
            dismiss()
        }
    }
}

private struct OriginalImage: View {
    let image: CGImage
    @State private var scale: CGFloat = 1
    @GestureState private var factor: CGFloat = 1
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            GeometryReader { g in
                ScrollView([.horizontal, .vertical]) {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                        .frame(width: g.size.width * min(6, max(1, scale * factor)))
                }.simultaneousGesture(
                    MagnifyGesture().updating($factor) { v, f, _ in f = v.magnification }
                        .onEnded { v in scale = min(6, max(1, scale * v.magnification)) })
            }.navigationTitle("雙指縮放原圖").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { dismiss() } }
        }
    }
}
