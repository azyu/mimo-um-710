import Foundation

func checkLayouts() throws {
    let classic = DashboardLayout.initial
    precondition(classic.tiles.map(\.height) == [80, 200, 200])
    precondition(classic.tiles.map(\.widgets) == [[.clock], [.agents], [.system]])
    precondition(classic.settings.metrics == ["cpu", "ram", "power"])
    let selected = #"{"system":{"metrics":["gpu","temp","cpu","power","ram"]}}"#
    let monitored = try DashboardLayout(data: Data(selected.utf8))
    precondition(monitored.settings.metrics == ["gpu", "temp", "cpu", "power", "ram"])
    var all = classic
    precondition(!all.settings.showEvents)
    all.settings.showEvents = true
    precondition(all.collectors["showEvents"] as? Bool == false)
    all.tiles[0].widgets = Widget.allCases
    precondition(all.collectors["showEvents"] as? Bool == true)
    precondition(all.collectors["slots"] as? [[String]] == [Widget.allCases.map(\.rawValue).sorted()])
    for original in [monitored, all] {
        for legacy in [true, false] {
            let copy = try DashboardLayout(data: original.data(forCLI: legacy))
            precondition(copy == original)
        }
    }
    for name in ["config.example.json", "mixed.json", "news.json"] {
        let original = try DashboardLayout(data: Data(contentsOf: URL(fileURLWithPath: name)))
        precondition(original.preset == .classic)
        for legacy in [true, false] {
            let copy = try DashboardLayout(data: original.data(forCLI: legacy))
            precondition(copy == original)
        }
    }
    var layout = classic
    for preset in Preset.allCases {
        layout.choose(preset)
        let restored = try DashboardLayout(data: layout.data())
        precondition(restored == layout)
        if preset != .classic { precondition((try? layout.data(forCLI: true)) == nil) }
    }
    layout = try DashboardLayout(data: Data(contentsOf: URL(fileURLWithPath: "news.json")))
    layout.choose(.grid)
    precondition(layout.tiles.map(\.widgets) == [[.clock], [.news], [.system], [.codex]])
    layout.tiles[0].locked = true
    precondition((try? layout.data()) == nil)
    layout = classic
    layout.settings.weather.location = String(repeating: "x", count: DashboardLayout.maxFileSize - 6)
    precondition((try? layout.data()) == nil)
    layout = classic
    layout.moveDivider(0, to: -30)
    layout.moveDivider(1, to: 490)
    precondition(layout.tiles.map(\.height) == [40, 400, 40])
    layout.tiles[1].widgets = [.news, .agents]
    let slot = layout.tiles[1]
    precondition(slot.visible(at: 19, rotate: 20, waiting: false) == .news)
    precondition(slot.visible(at: 20, rotate: 20, waiting: false) == .agents)
    precondition(slot.visible(at: 40, rotate: 20, waiting: false) == .news)
    precondition(slot.visible(at: 40, rotate: 20, waiting: true) == .agents)
    precondition(layout.tiles[2].visible(at: 0, rotate: 1, waiting: true) == .system)
    for invalid in [#"[]"#, #"{"rotate":false}"#, #"{"news":{"category":"bad"}}"#,
                    #"{"heights":[0,240,240]}"#, #"{"heights":[40,40,40]}"#,
                    #"{"layout":{"top":["news","news"]}}"#, #"{"system":{"metrics":[]}}"#,
                    #"{"system":{"metrics":["gpu","gpu"]}}"#, #"{"system":{"metrics":["ane"]}}"#,
                    #"{"calendar":{"showEvents":1}}"#, #"{"calendar":{"showEvents":"true"}}"#,
                    #"{"calendar":{"showEvents":null}}"#, #"{"calendar":{"unknown":true}}"#,
                    #"{"weather":{"latitude":200}}"#, #"{"canvas":false}"#, #"{"unknown":true}"#] {
        precondition((try? DashboardLayout(data: Data(invalid.utf8))) == nil)
    }
    layout.tiles[0].width = Int.max
    precondition((try? layout.data()) == nil)
    layout = classic
    layout.tiles[0].widgets = []
    precondition((try? layout.data()) == nil)
    layout = classic
    layout.settings.weather.latitude = .nan
    precondition((try? layout.data()) == nil)
}
