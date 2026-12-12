import SwiftUI

struct DateBar: View {
    @Bindable var store: Store
    var body: some View {
        HStack {
            Button("上週", systemImage: "chevron.left") { store.date = School.shift(store.date, -7) }.labelStyle(
                .iconOnly)
            DatePicker("日期", selection: $store.date, displayedComponents: .date).labelsHidden()
            Button("下週", systemImage: "chevron.right") { store.date = School.shift(store.date, 7) }.labelStyle(
                .iconOnly)
            Spacer()
            Button("回今天") { store.select(nil) }.font(.subheadline.bold())
        }.padding(.horizontal, 20)
    }
}

struct Today: View {
    let store: Store
    let term: Term
    private var today: Bool { store.date == School.day(store.now) }
    private var daily: [Course] { term.on(store.date) }
    private var next: (course: Course, date: Date)? {
        if today { return term.upcoming(after: store.now) }
        return daily.first.map { ($0, store.date) }
    }
    var body: some View {
        ScrollView {
            DateBar(store: store)
            HStack(spacing: 4) {
                ForEach(1...7, id: \.self) { d in
                    let date = School.shift(School.monday(store.date), d - 1)
                    let selected = date == store.date
                    Button {
                        store.date = date
                    } label: {
                        VStack(spacing: 6) {
                            Text(School.days[d]).font(.caption)
                            Text("\(School.calendar.component(.day,from:date))").font(.headline.monospacedDigit())
                        }.frame(maxWidth: .infinity).padding(.vertical, 10)
                            .foregroundStyle(selected ? Color.ink : Color.primary)
                            .background(selected ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 15))
                            .opacity(term.contains(date) || selected ? 1 : 0.45)
                    }
                }
            }.padding(.horizontal, 16)
            VStack(alignment: .leading, spacing: 18) {
                Hero {
                    if let next {
                        Text(status(next.course, next.date)).font(.subheadline.bold()).foregroundStyle(.secondary)
                        Text(next.course.name).font(.title.bold())
                        Text(next.course.hours).font(.headline.monospacedDigit())
                        RoomButton(store: store, course: next.course).buttonStyle(.bordered)
                    } else {
                        Text(School.label(store.date)).foregroundStyle(.secondary)
                        Text(!term.contains(store.date) ? "學期外，提醒暫停" : daily.isEmpty ? "今天沒有課" : "今天的課上完了").font(
                            .title2.bold())
                        if store.date < term.from {
                            Button("前往開學日 \(School.label(term.from))") { store.date = term.from }
                        } else {
                            Text(term.range).font(.caption)
                        }
                    }
                }
                HStack {
                    Text("當日課程").font(.headline)
                    Spacer()
                    Text("共 \(daily.count) 堂").foregroundStyle(.secondary).font(.subheadline)
                }
                if daily.isEmpty {
                    Button("新增課程", systemImage: "plus") {
                        store.sheet = .edit(Course(day: School.weekday(store.date)))
                    }.disabled(!term.contains(store.date))
                } else {
                    VStack(spacing: 14) {
                        ForEach(daily) { c in
                            HStack(spacing: 14) {
                                VStack(spacing: 6) {
                                    Text(School.start(c.start)).bold()
                                    Text(School.end(c.end)).font(.caption).foregroundStyle(.secondary)
                                }.monospacedDigit()
                                Capsule().fill(Color(course: c)).frame(width: 4, height: 52)
                                VStack(alignment: .leading, spacing: 5) {
                                    Button {
                                        store.sheet = .edit(c)
                                    } label: {
                                        HStack {
                                            Text(c.name).font(.headline)
                                            Spacer()
                                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(
                                                .secondary)
                                        }.contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                    RoomButton(store: store, course: c).font(.subheadline)
                                    if !c.note.isEmpty { Text(c.note).font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                            if c.id != daily.last?.id { Divider() }
                        }
                    }.panel()
                }
            }.padding(.horizontal, 20).padding(.top, 8)
        }
    }
    private func status(_ c: Course, _ date: Date) -> String {
        guard today else { return "\(School.label(store.date)) · 首堂課" }
        let started = store.now >= c.begins(date)
        let target = started ? c.finishes(date) : c.begins(date)
        let mins = Int(ceil(target.timeIntervalSince(store.now) / 60))
        if date != store.date {
            let duration = mins >= 1440 ? "\(mins/1440) 天 \((mins/60)%24) 小時" : "\(mins/60) 小時 \(mins%60) 分"
            return "下一堂 · \(School.label(date)) · 還有 \(duration)"
        }
        return started ? "上課中  ·  \(mins) 分鐘後下課" : "下一堂  ·  \(mins) 分鐘後開始"
    }
}

struct RoomButton: View {
    let store: Store
    let course: Course
    var body: some View {
        if course.room.isEmpty {
            Text("教室未填").font(.caption).foregroundStyle(.secondary)
        } else {
            Button {
                store.locate(course.room)
            } label: {
                Label(
                    course.room + " · " + (Campus.local?.resolve(course.room).detail ?? "校園圖"),
                    systemImage: "mappin.and.ellipse"
                )
                .multilineTextAlignment(.leading)
            }
        }
    }
}

struct Week: View {
    let store: Store
    let term: Term
    private let height: CGFloat = 57
    private var monday: Date { School.monday(store.date) }
    var body: some View {
        DateBar(store: store)
        ScrollView {
            HStack(alignment: .top, spacing: 3) {
                VStack(spacing: 0) {
                    Text("節次").frame(height: 40)
                    ForEach(1...14, id: \.self) { i in
                        VStack(spacing: 3) {
                            Text("\(i)").bold()
                            Text(School.start(i)).font(.system(size: 10)).foregroundStyle(.secondary)
                        }.frame(height: height)
                    }
                }.frame(width: 36)
                ForEach(1...7, id: \.self) { d in column(d) }
            }.font(.caption).padding(.horizontal, 8)
            Text("點空格新增，點課程編輯。灰色日期在學期外。").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func column(_ d: Int) -> some View {
        let date = School.shift(monday, d - 1)
        let active = term.contains(date)
        return VStack(spacing: 0) {
            Button {
                store.date = date
                store.page = 0
            } label: {
                VStack(spacing: 2) {
                    Text(School.days[d])
                    Text("\(School.calendar.component(.day,from:date))").bold()
                }
                .frame(maxWidth: .infinity).frame(height: 38)
                .foregroundStyle(date == School.day(store.now) ? Color.black : Color.primary)
                .background(date == School.day(store.now) ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 11))
                .frame(height: 40)
            }
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    ForEach(1...14, id: \.self) { i in
                        Button {
                            store.sheet = .edit(
                                Course(
                                    day: d, start: i, end: i,
                                    color: Course.colors[term.courses.count % Course.colors.count]))
                        } label: {
                            RoundedRectangle(cornerRadius: 7).fill(Color.panel.opacity(i == 5 ? 0.5 : 1))
                                .frame(height: height - 3).padding(.bottom, 3)
                        }.accessibilityLabel("週\(School.days[d]) 第\(i)節新增課程")
                    }
                }
                ForEach(term.on(date)) { c in block(c) }
            }.disabled(!active)
        }.frame(maxWidth: .infinity).opacity(active ? 1 : 0.33)
    }
    private func block(_ c: Course) -> some View {
        let color = Color(course: c)
        return Button {
            store.sheet = .edit(c)
        } label: {
            VStack(spacing: 3) {
                Text(c.name).font(.system(size: 12, weight: .semibold)).lineLimit(c.end == c.start ? 2 : 5)
                if !c.room.isEmpty { Text(c.room).font(.system(size: 10, weight: .medium)).lineLimit(1) }
            }.minimumScaleFactor(0.72).multilineTextAlignment(.center).padding(2)
                .frame(maxWidth: .infinity).frame(height: CGFloat(c.end - c.start + 1) * height - 3)
                .foregroundStyle(.white).background(color.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .top) { Capsule().fill(color).frame(height: 3).padding(.horizontal, 4) }
        }.offset(y: CGFloat(c.start - 1) * height)
    }
}
