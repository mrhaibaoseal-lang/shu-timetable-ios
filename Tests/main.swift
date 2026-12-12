import Foundation

var checks = 0
func expect(_ condition: Bool, _ context: String, line: Int = #line) {
    checks += 1
    if !condition { print("失敗 \(line) · \(context)") } else { return }
    failures += 1
}
var failures = 0
let monday = School.parse("2026-12-14")!
let sunday = School.shift(monday, 6)
expect(School.parse("2026-02-29") == nil && School.parse("2028-02-29") != nil, "非法日期")
expect(School.weekday(monday) == 1 && School.weekday(sunday) == 7 && School.monday(sunday) == monday, "臺北日期")
let a = Course(name: "新聞寫作", day: 1, start: 1, end: 2, room: "J302", teacher: "陳老師", note: "下週報告", absences: 2)
let b = Course(name: "媒體", day: 1, start: 5, end: 6, room: "CB101")
let c = Course(name: "影像", day: 7, start: 13, end: 14, room: "2107")
let t = Term(title: "甲", from: monday, to: sunday, courses: [c, b, a])
let next = Term(title: "乙", from: School.shift(monday, 21), to: School.shift(monday, 28), courses: [a])
let prefs = Preferences(wake: true, notices: true)
let table = Timetable(terms: [next, t], prefs: prefs)
expect(t.upcoming(after: a.begins(monday))?.course == a, "上課中")
expect(t.upcoming(after: a.finishes(monday))?.course == b, "下課切換")
expect(t.upcoming(after: b.finishes(monday))?.date == sunday, "跨日倒數")
expect(t.upcoming(after: c.finishes(sunday)) == nil, "學期外不倒數")
var changed = t
changed.beforeImport = ImportSnapshot(t, prefs, dates: true, minutes: true)
changed.from = School.shift(monday, 1)
changed.courses = [c]
var imported = Timetable(terms: [next, changed], prefs: prefs)
imported.prefs.noticeLead = 23
let restored = try imported.restoring(t.id)
expect(restored == table, "復原匯入的日期、課程與分鐘數")
expect((try? restored.restoring(t.id)) == nil, "只保留一次還原")
imported.terms.append(Term(title: "丙", from: monday, to: monday))
expect((try? imported.restoring(t.id)) == nil, "還原日期會撞期時攔截")
for n in 1...14 {
    let row = Course(name: "測試", start: n, end: n)
    expect(
        School.time(row.begins(monday)) == School.start(n) && School.time(row.finishes(monday)) == School.end(n),
        "節次時間 \(n)")
}
expect(t.on(sunday) == [c] && t.on(monday) == [a, b] && t.on(School.shift(sunday, 1)).isEmpty, "學期邊界")
expect(t.issue(in: [next]) == nil && Term(title: "撞期", from: sunday, to: sunday).issue(in: [t]) != nil, "重疊")
expect(
    table.current(sunday) == t && table.current(School.shift(sunday, 1)) == nil
        && table.automatic(School.shift(sunday, 1)) == next, "假期")
expect(table.current(next.from) == next, "開學即切換")
let plan = Plan(table, now: monday)
expect(plan.wakes.count == 4 && plan.notices.count == 5, "只排每天首堂鬧鐘及每門通知")
expect(plan.wakes.map { School.time($0.date) } == ["07:10", "19:10", "07:10", "07:10"], "起床")
expect(plan.notices.map { School.time($0.date) } == ["08:00", "12:00", "20:00", "08:00", "08:00"], "課前通知")
expect(plan.wakes.allSatisfy { table.current($0.date) != nil }, "假期不響")
expect(Plan(table, now: a.begins(monday)).wakes.first?.course == c, "錯過首堂不誤排中午起床")
expect(Plan(table, now: School.shift(next.to, 1)).notices.isEmpty, "結束後無通知")
let small = Plan(table, now: monday, wakeLimit: 1, noticeLimit: 3)
expect(small.moreWakes && small.moreNotices && small.wakes.count == 1 && small.notices.count == 3, "容量")
expect(Plan(Timetable(terms: [t]), now: monday).wakes.isEmpty, "預設關閉")
let encoder = JSONEncoder()
let decoded = try JSONDecoder().decode(Timetable.self, from: encoder.encode(table))
expect(decoded == table, "本地資料往返")
let code = try Legacy(t, prefs).code()
let backup = try Reading.read(code)
expect(
    backup.courses.last?.note == a.note && backup.courses.last?.absences == 2
        && backup.settings?.semStart == "2026-12-14", "備份往返")
let oldJSON =
    ##"{"courses":[{"id":"m81ab","day":3,"start":8,"end":10,"name":"社會心理","room":"M405","teacher":"黃","note":"測試","absences":3,"color":"#06b6d4"}],"settings":{"semStart":"2025-09-01","semEnd":"2026-01-15","alarmMins":85,"remindMins":20,"geminiKey":"DO_NOT_COPY"}}"##
let old = try Reading.read("SHU1:" + Data(oldJSON.utf8).base64EncodedString())
expect(
    old.courses.first?.teacher == "黃" && old.courses.first?.color == "#06b6d4" && old.settings?.alarmMins == 85, "舊版格式")
let safe = try encoder.encode(JSONDecoder().decode(Legacy.self, from: Data(oldJSON.utf8)))
expect(!String(decoding: safe, as: UTF8.self).contains("DO_NOT_COPY"), "排除舊敏感欄位")
for value in ["SHU1:!", "{", #"{"courses":[{"name":"錯","day":0,"start":2}]}"#] {
    expect((try? Reading.read(value)) == nil, "拒絕損壞資料")
}
for line in [
    "週三第3~4節 傳播理論 J401", "傳播理論 (三)3,4/J401", "Wed 10:10-12:00 傳播理論 J401", "三/3,4/J401/傳播理論", "星期三 ３－４ 傳播理論 Ｊ４０１",
] {
    let rows = Parser.list(line)
    expect(
        rows.count == 1 && rows.first?.name == "傳播理論" && rows.first?.day == 3 && rows.first?.room == "J401"
            && rows.first?.end == 4, line)
}
expect(Parser.list("週日 11,13-14 影像").count == 2, "分段")
expect(Parser.list("週一 14-16 錯誤").isEmpty && Parser.list("週一 10:15-11:00 錯誤").isEmpty, "拒絕錯誤時段")
let grid = try Reading.read("\t一\t二\n1\t寫作 J302\t\n2\t寫作 J302\t音樂 A201")
expect(grid.courses.count == 2 && grid.courses.first?.end == 2, "格狀與連堂")
let horizontal = try Reading.read("星期\t1\t2\n週一\t寫作\t寫作\n週二\t\t音樂")
expect(horizontal.courses.count == 2 && horizontal.courses.first?.end == 2, "橫式")
let words = [
    Word(text: "一", x: 0.25, y: 0.1, height: 0.04), Word(text: "二", x: 0.65, y: 0.1, height: 0.04),
    Word(text: "1", x: 0.05, y: 0.3, height: 0.04), Word(text: "2", x: 0.05, y: 0.5, height: 0.04),
    Word(text: "寫作", x: 0.25, y: 0.38, height: 0.04), Word(text: "J302", x: 0.25, y: 0.45, height: 0.04),
]
let screenshot = LayoutReader.read(words) { _, _, _ in true }.1
expect(
    screenshot.courses.count == 1 && screenshot.courses.first?.room == "J302" && screenshot.courses.first?.end == 2,
    "截圖座標合併")
let other = Course(name: "衝堂", day: 1, start: 2, end: 3)
let clash = Difference(old: t.courses, incoming: [other], replace: [], backup: false)
expect(!clash.allowed && clash.problems.count == 1, "衝堂")
let merge = Difference(old: t.courses, incoming: [other], replace: [a.id, c.id], backup: false)
expect(merge.allowed && merge.result.contains(c) && merge.result.contains(b) && merge.removed == [a], "只取代相交項目")
let duplicate = Difference(old: t.courses, incoming: backup.courses, replace: [], backup: true)
expect(duplicate.duplicates == 3 && !duplicate.allowed && duplicate.removed.isEmpty, "再匯入相同資料")
expect(!Difference(old: [], incoming: [a, other], replace: [], backup: false).allowed, "匯入內容互撞")
let data = try Data(contentsOf: URL(fileURLWithPath: "App/campus.json"))
let campus = try JSONDecoder().decode(Campus.self, from: data)
expect(
    campus.nodes.count == 22 && campus.nodes.allSatisfy { (0...875).contains($0.pinX) && (0...775).contains($0.pinY) },
    "校園節點")
for (key, id) in [
    ("cb-101", "C"), ("N305", "U"), ("2107", "A"), ("2112", "W"), ("R1002", "R"), ("圖書館", "L"), ("01", "GATE1"),
] {
    expect(campus.resolve(key).node?.id == id, key)
}
expect(campus.resolve("Y111").node == nil && campus.resolve("R1002").detail.hasSuffix("10F"), "虛擬與樓層")
print("\(checks-failures)/\(checks) 通過")
if failures > 0 { exit(1) }
