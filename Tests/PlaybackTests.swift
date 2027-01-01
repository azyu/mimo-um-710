import Foundation

func checkPlayback() {
    var layout = DashboardLayout.initial
    layout.focusOnWait = true
    layout.tiles[1].widgets = [.news, .agents]
    layout.tiles[1].accent = .orange
    layout.tiles[1].textScale = 115
    layout.tiles[1].locked = true
    let idle = DashboardScreen.sample
    var waiting = idle
    waiting["orca"] = ["counts": [1, 2, 0], "partial": true] as [String: Any]
    let focused = layout.outputLayout(snapshot: waiting)
    precondition(focused.preset == .focus && focused.tiles.map(\.frame) == DashboardLayout.frames(.focus))
    precondition(focused.tiles.map(\.widgets) == [[.agents], [.clock], [.system]])
    precondition(focused.tiles[0].accent == .orange && focused.tiles[0].textScale == 115 && focused.tiles[0].locked)
    precondition(layout.outputLayout(snapshot: idle) == layout && layout.tiles[1].widgets == [.news, .agents])
    precondition(layout.outputLayout(snapshot: [:]) == layout)
    let malformed: [Any] = [[0, 1], [-1, 2, 0], [0, 1.5, 0], ["pending"],
                            [NSNumber(value: 0), NSNumber(value: true), NSNumber(value: 0)]]
    for invalid in malformed {
        precondition(layout.outputLayout(snapshot: ["orca": ["counts": invalid]]) == layout)
    }

    var clock = Playback()
    func state(at second: Int, _ snapshot: [String: Any]) -> Playback.State {
        clock.state(for: layout.outputLayout(snapshot: snapshot), snapshot: snapshot, seconds: second)
    }
    precondition(state(at: 0, idle).widgets[1] == .news)
    precondition(state(at: 4, waiting).priority)
    precondition(state(at: 32, waiting).pages[.news] == 0)
    let resumed = state(at: 34, idle)
    precondition(!resumed.priority && resumed.widgets[1] == .agents && resumed.remaining == 6)
    precondition(state(at: 40, idle).widgets[1] == .news)
    precondition(state(at: 45, idle).pages[.news] == 0 && state(at: 46, idle).pages[.news] == 1)
    precondition(state(at: 0, idle).pages[.news] == 0)

    layout.prioritizeWaiting = false
    precondition(layout.outputLayout(snapshot: waiting) == layout && !state(at: 1, waiting).priority)
    layout.prioritizeWaiting = true
    layout.focusOnWait = false
    precondition(layout.outputLayout(snapshot: waiting) == layout && state(at: 2, waiting).widgets[1] == .agents)

    layout.focusOnWait = true
    layout.preset = .custom
    layout.tiles = [layout.tiles[1]]
    let split = layout.outputLayout(snapshot: waiting)
    precondition(split.tiles.map(\.widgets) == [[.agents], [.news]])
    precondition(split.tiles.map(\.frame) == [CGRect(x: 0, y: 0, width: 400, height: 480),
                                             CGRect(x: 400, y: 0, width: 400, height: 480)])
    clock = Playback()
    var loading = waiting
    loading.removeValue(forKey: "news")
    precondition(state(at: 2, loading).pages[.news] == 0)
    precondition(state(at: 32, waiting).pages[.news] == 0)
    precondition(state(at: 41, waiting).pages[.news] == 0 && state(at: 42, waiting).pages[.news] == 1)
    layout.tiles[0].widgets = [.agents]
    let single = layout.outputLayout(snapshot: waiting)
    precondition(single.tiles.map(\.frame) == [CGRect(x: 0, y: 0, width: 800, height: 480)])
    layout.tiles[0].widgets = [.news]
    precondition(layout.outputLayout(snapshot: waiting) == layout && !state(at: 3, waiting).priority)
    for widget in [Widget.nowPlaying, .daily, .weekly, .calendar, .geekNews] {
        layout.tiles[0].widgets = [.agents, widget]
        precondition(state(at: 20, idle).widgets == [widget])
        precondition(state(at: 21, waiting).widgets == [.agents, widget])
    }

    clock = Playback()
    layout.tiles[0].widgets = [.news, .geekNews]
    layout.settings.rotate = 15
    precondition(state(at: 0, idle).widgets == [.news])
    let next = state(at: 15, idle)
    precondition(next.widgets == [.geekNews] && next.pages[.news] == 1 && next.pages[.geekNews] == 0)
    precondition(state(at: 24, idle).pages[.geekNews] == 0)
    precondition(state(at: 25, idle).pages[.geekNews] == 1)
    let back = state(at: 30, idle)
    precondition(back.widgets == [.news] && back.pages[.news] == 1)
    precondition(state(at: 35, idle).pages[.news] == 2)
}
