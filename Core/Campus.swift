import Foundation

struct Landmark: Decodable, Identifiable {
    let id: String
    let name: String
    let code: String
    let num: String
    let short: String
    let pinX: Double
    let pinY: Double
    let route: [[Double]]
    let floors: String
    let walk: String
    let walkMins: Int
}

struct Campus: Decodable {
    let nodes: [Landmark]
    let buildings: [String: String]
    let special: [String: String]

    func resolve(_ raw: String) -> (node: Landmark?, detail: String) {
        let key = Parser.normalize(raw).uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard !key.isEmpty else { return (nil, "") }
        let code = Parser.captures(#"^(CB|[ABCGJLMNRSTUVWY])(B?\d{1,4}[A-Z]?)?$"#, key)
        if special[key] != nil && Int(key) != nil {
            return (nodes.first { $0.id == (key == "2112" ? "W" : "A") }, special[key]!)
        }
        if !code.isEmpty {
            let id = code[1]
            if id == "Y" { return (nil, "虛擬教室，請依教師指示上課") }
            let node = nodes.first { $0.id == (["CB": "C", "N": "U"][id] ?? id) }
            let digits = code[2].filter(\.isNumber)
            var floor = ""
            if digits.count >= 3 {
                let level = String(digits.dropLast(2))
                floor = (id == "CB" || code[2].hasPrefix("B") ? " B" : " ") + level + "F"
            }
            return (node, special[key] ?? ((buildings[id] ?? id) + floor))
        }
        let match = nodes.first { n in
            n.id == key || n.code == key || n.name.uppercased().contains(key) || n.short.uppercased().contains(key)
                || (Int(key) != nil && Int(n.num) == Int(key))
        }
        return (match, match?.name ?? "找不到教室，請核對代碼")
    }
}

// Vision 的座標在進入此處前已轉為左上原點，單位為圖片寬、高的比例。
struct Word {
    var text: String
    var x: Double
    var y: Double
    var height: Double
}

enum LayoutReader {
    static func rows(_ words: [Word]) -> [[Word]] {
        var lines: [[Word]] = []
        for word in words.sorted(by: { $0.y < $1.y }) {
            if let prev = lines.last?.first, word.y - prev.y < max(prev.height, word.height) * 0.6 {
                lines[lines.count - 1].append(word)
            } else {
                lines.append([word])
            }
        }
        return lines.map { $0.sorted { $0.x < $1.x } }
    }

    static func read(_ words: [Word], connected: (Double, Double, Double) -> Bool) -> (String, Reading) {
        let lines = rows(words)
        let text = lines.map { $0.map(\.text).joined(separator: " ") }.joined(separator: "\n")
        let plain = (try? Reading.read(text)) ?? Reading()
        let headers = lines.map { $0.filter { Parser.day($0.text) != nil } }.max { $0.count < $1.count } ?? []
        guard headers.count >= 2, let first = headers.first else { return (text, plain) }
        let width = (headers.last!.x - first.x) / Double(headers.count - 1)
        let anchors = words.filter { $0.x < first.x - width * 0.38 && $0.y > first.y && Parser.period($0.text) != nil }
            .sorted { $0.y < $1.y }
        guard anchors.count >= 2, width > 0 else { return (text, plain) }
        let gaps = zip(anchors, anchors.dropFirst()).map { $1.y - $0.y }.filter { $0 > 0.01 }.sorted()
        guard !gaps.isEmpty else { return (text, plain) }
        let step = gaps[gaps.count / 2]
        var result = Reading()
        for head in headers {
            let day = Parser.day(head.text)!
            let column = words.filter { abs($0.x - head.x) < width * 0.49 && $0.y > first.y + head.height * 0.5 }
            var i = 0
            while i < anchors.count {
                let start = i
                while i + 1 < anchors.count,
                    Parser.period(anchors[i + 1].text)! == Parser.period(anchors[i].text)! + 1,
                    connected(head.x, anchors[i].y, anchors[i + 1].y)
                { i += 1 }
                let cells = column.filter { $0.y >= anchors[start].y - step / 2 && $0.y < anchors[i].y + step / 2 }
                let value = rows(cells).map { $0.map(\.text).joined(separator: " ") }.joined(separator: " ")
                if let c = Parser.info(value, day, Parser.period(anchors[start].text)!, Parser.period(anchors[i].text)!)
                {
                    if let j = result.courses.indices.last, result.courses[j].day == c.day,
                        result.courses[j].end + 1 == c.start, result.courses[j].name == c.name,
                        result.courses[j].room == c.room
                    {
                        result.courses[j].end = c.end
                    } else {
                        result.courses.append(c)
                    }
                } else if !value.isEmpty {
                    result.warnings.append(value)
                }
                i += 1
            }
        }
        if result.courses.isEmpty { return (text, plain) }
        result.tint()
        return (text, result)
    }
}
