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
    precondition(state(at: 32, waiting).page == 0)
    let resumed = state(at: 34, idle)
    precondition(!resumed.priority && resumed.widgets[1] == .agents && resumed.remaining == 6)
    precondition(state(at: 40, idle).widgets[1] == .news)
    precondition(state(at: 45, idle).page == 0 && state(at: 46, idle).page == 1)
    precondition(state(at: 0, idle).page == 0)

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
    precondition(state(at: 2, loading).page == 0)
    precondition(state(at: 32, waiting).page == 0)
    precondition(state(at: 41, waiting).page == 0 && state(at: 42, waiting).page == 1)
    layout.tiles[0].widgets = [.agents]
    let single = layout.outputLayout(snapshot: waiting)
    precondition(single.tiles.map(\.frame) == [CGRect(x: 0, y: 0, width: 800, height: 480)])
    layout.tiles[0].widgets = [.news]
    precondition(layout.outputLayout(snapshot: waiting) == layout && !state(at: 3, waiting).priority)
    for widget in [Widget.nowPlaying, .daily, .weekly, .calendar] {
        layout.tiles[0].widgets = [.agents, widget]
        precondition(state(at: 20, idle).widgets == [widget])
        precondition(state(at: 21, waiting).widgets == [.agents, widget])
    }
}
