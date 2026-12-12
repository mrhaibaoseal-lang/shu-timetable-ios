
#if ISOLATION_TESTS && targetEnvironment(simulator)
// Only compiled into the disposable simulator build, in the same file as Store.
extension Store {
    private func runIsolationProbe() {
        let environment = ProcessInfo.processInfo.environment
        guard let action = environment["SHU_PROBE"],
              let number = Int(environment["SHU_VALUE"] ?? "") else { return }
        let output = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("tmp/probe-\(action)")
        do {
            if action == "blocked" {
                guard !ready, failure != nil, !save(Timetable()) else { throw InputError("write allowed") }
                tick(Date().addingTimeInterval(172800))
                guard !reminders.busy else { throw InputError("unexpected refresh") }
            } else {
                guard ready, let context = container?.mainContext else {
                    throw InputError(failure ?? "store unavailable")
                }
                switch action {
                case "seed":
                    guard lastPayload == nil else { throw InputError("unexpected prior row") }
                    var next = Timetable()
                    next.prefs.wakeLead = number
                    guard save(next) else { throw InputError(failure ?? "save") }
                case "verify", "upgrade":
                    guard lastPayload != nil, table.prefs.wakeLead == number else {
                        throw InputError("wrong app or lost data")
                    }
                case "broken", "foreign":
                    guard lastPayload == nil else { throw InputError("not a fresh test sandbox") }
                    let row = LocalTable(action == "broken" ? Data("broken".utf8) : try JSONEncoder().encode(Timetable()))
                    if action == "foreign" { row.key = "unrelated" }
                    context.insert(row)
                    try context.save()
                default: throw InputError("bad action")
                }
            }
            try "OK".write(to: output, atomically: true, encoding: .utf8)
        } catch {
            try? error.localizedDescription.write(to: output, atomically: true, encoding: .utf8)
        }
    }
}
#endif
