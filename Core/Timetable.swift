import Foundation

enum School {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Taipei")!
        c.firstWeekday = 2
        return c
    }()
    static let days = ["", "一", "二", "三", "四", "五", "六", "日"]
    static func day(_ date: Date) -> Date { calendar.startOfDay(for: date) }
    static func weekday(_ date: Date) -> Int { (calendar.component(.weekday, from: date) + 5) % 7 + 1 }
    static func shift(_ date: Date, _ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: day(date))! }
    static func monday(_ date: Date) -> Date { shift(date, 1 - weekday(date)) }
    static func stamp(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
    static func parse(_ s: String) -> Date? {
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1900...2200).contains(p[0]), (1...12).contains(p[1]), (1...31).contains(p[2]),
            let d = calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2])),
            stamp(d) == s
        else { return nil }
        return d
    }
    static func label(_ date: Date) -> String {
        "\(calendar.component(.month, from: date))/\(calendar.component(.day, from: date)) 週\(days[weekday(date)])"
    }
    static func time(_ date: Date) -> String {
        String(format: "%02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
    }
    static func start(_ n: Int) -> String { String(format: "%02d:10", n + 7) }
    static func end(_ n: Int) -> String { String(format: "%02d:00", n + 8) }
}

extension String {
    var clean: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

struct Course: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = ""
    var day = 1
    var start = 1
    var end = 2
    var room = ""
    var teacher = ""
    var note = ""
    var absences = 0
    var color = "#83D6FF"
    var weeks: [Int]?  // 預留指定週次
    var valid: Bool {
        !name.clean.isEmpty && (1...7).contains(day) && (1...14).contains(start) && end >= start && end <= 14
    }
    var hours: String { "\(School.start(start)) – \(School.end(end))" }
    var slot: String { "週\(School.days[day]) 第\(start)" + (end == start ? "" : "–\(end)") + "節" }
    func begins(_ date: Date) -> Date { School.day(date).addingTimeInterval(Double((start + 7) * 60 + 10) * 60) }
    func finishes(_ date: Date) -> Date { School.day(date).addingTimeInterval(Double(end + 8) * 3600) }
    func overlaps(_ other: Course) -> Bool { day == other.day && start <= other.end && other.start <= end }
    func matches(_ other: Course) -> Bool {
        day == other.day && start == other.start && end == other.end && name.clean == other.name.clean
            && room.uppercased().clean == other.room.uppercased().clean && teacher.clean == other.teacher.clean
    }
    static let colors = ["#83D6FF", "#7FE0C0", "#C7AEFF", "#FFBA85", "#FFA5C3", "#F2D883", "#9FAFFF", "#B5DF83"]
    static func order(_ a: Self, _ b: Self) -> Bool { (a.day, a.start, a.name) < (b.day, b.start, b.name) }
}

struct ExceptionDay: Codable, Equatable {
    var date: Date
    var cancelled: [UUID]
    var additions: [Course]
    var skipWake: Bool
}

struct Term: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var from: Date
    var to: Date
    var courses: [Course] = []
    var beforeImport: ImportSnapshot?
    var exceptions: [ExceptionDay] = []
    var range: String { "\(School.stamp(from)) ～ \(School.stamp(to))" }
    func contains(_ date: Date) -> Bool { from <= School.day(date) && School.day(date) <= to }
    func issue(in terms: [Term]) -> String? {
        if title.clean.isEmpty { return "請輸入學期名稱" }
        if to < from { return "結束日期不能早於開學日" }
        if let clash = terms.first(where: { $0.id != id && $0.from <= to && from <= $0.to }) {
            return "日期與「\(clash.title)」重疊"
        }
        return nil
    }
    func on(_ date: Date) -> [Course] {
        guard contains(date) else { return [] }
        return courses.filter { $0.day == School.weekday(date) }.sorted(by: Course.order)
    }
    func upcoming(after now: Date) -> (course: Course, date: Date)? {
        guard contains(now) else { return nil }
        for offset in 0...7 {
            let date = School.shift(now, offset)
            if let c = on(date).first(where: { $0.finishes(date) > now }) { return (c, date) }
        }
        return nil
    }
    static func draft(_ date: Date) -> Term {
        let year = School.calendar.component(.year, from: date)
        let month = School.calendar.component(.month, from: date)
        let y = month == 1 ? year - 1 : year
        let fall = month >= 7 || month == 1
        return Term(
            title: "\(fall ? y - 1911 : y - 1912) 學年度・\(fall ? "上" : "下")學期",
            from: School.parse(fall ? "\(y)-09-01" : "\(y)-02-15")!,
            to: School.parse(fall ? "\(y+1)-01-15" : "\(y)-06-25")!)
    }
}

struct Preferences: Codable, Equatable {
    var wake = false
    var notices = false
    var wakeLead = 60
    var noticeLead = 10
}

struct ImportSnapshot: Codable, Equatable {
    let courses: [Course]
    let from: Date?
    let to: Date?
    let wakeLead: Int?
    let noticeLead: Int?
    init(_ original: Term, _ prefs: Preferences, dates: Bool, minutes: Bool) {
        courses = original.courses
        from = dates ? original.from : nil
        to = dates ? original.to : nil
        wakeLead = minutes ? prefs.wakeLead : nil
        noticeLead = minutes ? prefs.noticeLead : nil
    }
}

struct Timetable: Codable, Equatable {
    var terms: [Term] = []
    var prefs = Preferences()
    func restoring(_ id: UUID) throws -> Timetable {
        guard let i = terms.firstIndex(where: { $0.id == id }), let previous = terms[i].beforeImport else {
            throw InputError("此學期沒有可還原的匯入記錄。")
        }
        var copy = self
        copy.terms[i].courses = previous.courses
        if let a = previous.from, let b = previous.to {
            copy.terms[i].from = a
            copy.terms[i].to = b
        }
        if let issue = copy.terms[i].issue(in: terms) { throw InputError(issue) }
        if let wake = previous.wakeLead, let notice = previous.noticeLead {
            copy.prefs.wakeLead = wake
            copy.prefs.noticeLead = notice
        }
        copy.terms[i].beforeImport = nil
        return copy
    }
    func current(_ date: Date) -> Term? { terms.first { $0.contains(date) } }
    func automatic(_ date: Date) -> Term? {
        current(date) ?? terms.filter { $0.from > date }.min { $0.from < $1.from }
            ?? terms.max { $0.to < $1.to }
    }
}

struct Event: Equatable {
    enum Kind: String { case wake, notice }
    let kind: Kind
    let date: Date
    let course: Course
    var key: String { "shu.\(kind.rawValue).\(Int(date.timeIntervalSince1970)).\(course.id)" }
    var summary: String { "\(course.name)  \(School.start(course.start))  \(course.room)" }
}

struct Plan {
    var wakes: [Event] = []
    var notices: [Event] = []
    var moreWakes = false
    var moreNotices = false

    init(_ table: Timetable, now: Date, wakeLimit: Int = 24, noticeLimit: Int = 56) {
        let p = table.prefs
        guard p.wake || p.notices else { return }
        // 一律按真實日期跨學期排程，畫面選取的學期不參與。
        for term in table.terms.sorted(by: { $0.from < $1.from }) where !term.courses.isEmpty {
            var date = max(School.day(now), term.from)
            while date <= term.to {
                let daily = term.on(date)
                for (index, c) in daily.enumerated() {
                    let start = c.begins(date)
                    let wake = start.addingTimeInterval(-Double(p.wakeLead) * 60)
                    let notice = start.addingTimeInterval(-Double(p.noticeLead) * 60)
                    if p.wake && index == 0 && wake > now {
                        if wakes.count < wakeLimit {
                            wakes.append(Event(kind: .wake, date: wake, course: c))
                        } else {
                            moreWakes = true
                        }
                    }
                    if p.notices && notice > now {
                        if notices.count < noticeLimit {
                            notices.append(Event(kind: .notice, date: notice, course: c))
                        } else {
                            moreNotices = true
                        }
                    }
                }
                if (!p.wake || moreWakes) && (!p.notices || moreNotices) { return }
                date = School.shift(date, 1)
            }
        }
    }
}
