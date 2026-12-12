import Foundation

struct InputError: LocalizedError {
    let message: String
    init(_ value: String) { message = value }
    var errorDescription: String? { message }
}

struct Legacy: Codable {
    struct Row: Codable {
        var id: String?
        var name: String
        var day: Int
        var start: Int
        var end: Int?
        var room: String?
        var teacher: String?
        var color: String?
        var note: String?
        var absences: Int?
        init(_ c: Course) {
            id = c.id.uuidString
            name = c.name
            day = c.day
            start = c.start
            end = c.end
            room = c.room
            teacher = c.teacher
            color = c.color
            note = c.note
            absences = c.absences
        }
        var course: Course {
            Course(
                name: name.clean, day: day, start: start, end: end ?? start,
                room: room?.clean ?? "", teacher: teacher?.clean ?? "",
                note: note ?? "", absences: max(0, absences ?? 0), color: color ?? Course.colors[0])
        }
    }
    struct Settings: Codable {
        var semStart: String?
        var semEnd: String?
        var alarmMins: Int?
        var remindMins: Int?
    }
    var courses: [Row]
    var settings: Settings?
    init(_ term: Term, _ prefs: Preferences) {
        courses = term.courses.map(Row.init)
        settings = Settings(
            semStart: School.stamp(term.from), semEnd: School.stamp(term.to),
            alarmMins: prefs.wakeLead, remindMins: prefs.noticeLead)
    }
    func code() throws -> String { "SHU1:" + (try JSONEncoder().encode(self)).base64EncodedString() }
}

struct Reading {
    var courses: [Course] = []
    var warnings: [String] = []
    var settings: Legacy.Settings?
    var backup = false

    static func read(_ raw: String) throws -> Self {
        let value = raw.clean
        if value.hasPrefix("SHU1:") || value.hasPrefix("{") {
            let data: Data
            if value.hasPrefix("SHU1:") {
                guard let bytes = Data(base64Encoded: String(value.dropFirst(5)).filter { !$0.isWhitespace })
                else { throw InputError("SHU1 備份碼不完整") }
                data = bytes
            } else {
                data = Data(value.utf8)
            }
            guard let legacy = try? JSONDecoder().decode(Legacy.self, from: data) else {
                throw InputError("無法讀取舊版 JSON，請確認備份含有 courses 欄位。")
            }
            let rows = legacy.courses.map(\.course)
            guard rows.allSatisfy(\.valid) else { throw InputError("備份含無效的課名、星期或節次，已停止匯入。") }
            return Reading(courses: rows, settings: legacy.settings, backup: true)
        }
        let lines = raw.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n").filter {
            !$0.clean.isEmpty
        }
        if let grid = Parser.grid(lines.map { $0.components(separatedBy: "\t") }) { return grid }
        var result = Reading()
        for line in lines {
            let rows = Parser.list(line)
            if rows.isEmpty { result.warnings.append(line) }
            result.courses += rows
        }
        result.tint()
        return result
    }

    mutating func tint() {
        var palette: [String: String] = [:]
        for i in courses.indices {
            let name = courses[i].name
            if palette[name] == nil { palette[name] = Course.colors[palette.count % Course.colors.count] }
            courses[i].color = palette[name]!
        }
    }
}

// 保留既有資料。只有使用者逐筆勾選的舊課可以被移除。
struct Difference {
    var added: [Course] = []
    var removed: [Course] = []
    var duplicates = 0
    var problems: [String] = []
    var result: [Course] = []
    init(old: [Course], incoming: [Course], replace: Set<UUID>, backup: Bool) {
        removed = old.filter { replace.contains($0.id) && incoming.contains(where: $0.overlaps) }
        result = old.filter { c in !removed.contains(where: { $0.id == c.id }) }
        for c in incoming {
            guard c.valid else {
                problems.append("缺少課名或節次有誤")
                continue
            }
            if result.contains(where: {
                $0.matches(c) && (!backup || ($0.note == c.note && $0.absences == c.absences && $0.color == c.color))
            }) {
                duplicates += 1
                continue
            }
            for other in result where other.overlaps(c) {
                problems.append("\(c.slot)「\(c.name)」與「\(other.name)」衝堂")
            }
            added.append(c)
            result.append(c)
        }
        result.sort(by: Course.order)
    }
    var allowed: Bool { !added.isEmpty && problems.isEmpty }
}

enum Parser {
    static func normalize(_ s: String) -> String {
        s.precomposedStringWithCompatibilityMapping.replacingOccurrences(of: "周", with: "週")
    }
    static func captures(_ pattern: String, _ s: String) -> [String] {
        let text = s as NSString
        guard
            let m = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
                .firstMatch(in: s, range: NSRange(location: 0, length: text.length))
        else { return [] }
        return (0..<m.numberOfRanges).map {
            m.range(at: $0).location == NSNotFound ? "" : text.substring(with: m.range(at: $0))
        }
    }
    static func day(_ text: String) -> Int? {
        let s = normalize(text).clean.lowercased()
        let m = captures(#"^(?:星期|週|禮拜)?\s*([一二三四五六日天])$"#, s)
        if !m.isEmpty { return School.days.firstIndex(of: m[1] == "天" ? "日" : m[1]) }
        return ["mon", "tue", "wed", "thu", "fri", "sat", "sun"].firstIndex(of: s).map { $0 + 1 }
    }
    static func period(_ text: String) -> Int? {
        let m = captures(#"^第?\s*(\d{1,2})\s*節?$"#, normalize(text).clean)
        if !m.isEmpty, let n = Int(m[1]), (1...14).contains(n) { return n }
        return (1...14).first { School.start($0) == text.clean }
    }
    static func info(_ raw: String, _ d: Int, _ a: Int, _ b: Int) -> Course? {
        var name = raw.clean
        let match = captures(
            #"(?<![A-Za-z0-9])((?:CB|[ABCGJLMNRSTUVWY])-?B?\d{3,4}[A-Z]?|21(?:0[1-7]|11|12))(?!\d)"#, name)
        let room = match.first ?? ""
        if !room.isEmpty { name = name.replacingOccurrences(of: room, with: "") }
        let parts = name.components(separatedBy: CharacterSet(charactersIn: "\t/|")).map(\.clean).filter { !$0.isEmpty }
        guard let title = parts.first, !["-", "—", "午休", "空堂"].contains(title) else { return nil }
        return Course(
            name: title, day: d, start: a, end: b, room: room.uppercased().replacingOccurrences(of: "-", with: ""),
            teacher: parts.dropFirst().joined(separator: " "))
    }
    static func list(_ line: String) -> [Course] {
        let s = normalize(line)
        let m = captures(
            #"(?:星期|週|禮拜|\()?\s*([一二三四五六日天]|mon|tue|wed|thu|fri|sat|sun)\)?[\s/]*第?\s*(\d{1,2}:10\s*[-~–—至]\s*\d{1,2}:00|\d{1,2}(?:\s*[-~–—至、,]\s*\d{1,2})*)\s*節?(?![\d:])"#,
            s)
        guard !m.isEmpty, let d = day(m[1]) else { return [] }
        let name = s.replacingOccurrences(of: m[0], with: "\t")
        var periods = Set<Int>()
        let spec = m[2].filter { !$0.isWhitespace }
        if spec.contains(":") {
            let times = captures(#"^(\d+):10.(\d+):00$"#, spec)
            guard !times.isEmpty, let start = Int(times[1]), let end = Int(times[2]),
                start >= 8, end <= 22, start < end
            else { return [] }
            periods.formUnion((start - 7)...(end - 8))
        } else {
            for group in spec.components(separatedBy: CharacterSet(charactersIn: ",、")) {
                let pair = group.components(separatedBy: CharacterSet(charactersIn: "-~–—至")).compactMap { Int($0) }
                guard pair.count <= 2, let a = pair.first, let b = pair.last, a >= 1, a <= b, b <= 14 else { return [] }
                periods.formUnion(a...b)
            }
        }
        return periods.sorted().filter { !periods.contains($0 - 1) }.compactMap { a in
            var b = a
            while periods.contains(b + 1) { b += 1 }
            return info(name, d, a, b)
        }
    }

    static func grid(_ matrix: [[String]]) -> Reading? {
        guard let header = matrix.first, header.count > 1 else { return nil }
        if header.compactMap(period).count >= 2, matrix.dropFirst().contains(where: { day($0.first ?? "") != nil }) {
            let transposed = header.indices.map { i in matrix.map { i < $0.count ? $0[i] : "" } }
            return grid(transposed)
        }
        let columns = header.indices.filter { day(header[$0]) != nil }
        guard !columns.isEmpty else { return nil }
        var result = Reading()
        for row in matrix.dropFirst() {
            guard let p = period(row.first ?? "") else {
                result.warnings.append(row.joined(separator: " "))
                continue
            }
            for i in row.indices.dropFirst() where !row[i].clean.isEmpty {
                guard columns.contains(i), let d = day(header[i]), let c = info(row[i], d, p, p) else {
                    result.warnings.append(row[i])
                    continue
                }
                if let j = result.courses.lastIndex(where: {
                    $0.day == d && $0.end + 1 == p && $0.name == c.name && $0.room == c.room && $0.teacher == c.teacher
                }) {
                    result.courses[j].end = p
                } else {
                    result.courses.append(c)
                }
            }
        }
        result.tint()
        return result
    }
}
