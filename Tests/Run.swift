import SwiftUI

@main
struct MimoTests {
    @MainActor static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("Mimo tests failed: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    @MainActor static func run() throws {
        _ = NSApplication.shared
        try checkLayouts()
        checkPermissions()
        checkCanvas()
        checkPlayback()
        checkIncrementalRendering()
        let fiveWidgets = try DashboardLayout(data: Data(contentsOf: URL(fileURLWithPath: "five-widgets.json")))
        let daily = try DashboardLayout(data: Data(contentsOf: URL(fileURLWithPath: "daily.json")))
        precondition(fiveWidgets.preset == .custom && fiveWidgets.focusOnWait)
        precondition(daily.preset == .grid && !daily.settings.showEvents && daily.collectors["showEvents"] as? Bool == false)
        precondition(daily.tiles.map(\.widgets) == [[.nowPlaying], [.daily], [.calendar], [.weekly]])
        let feeds = try DashboardLayout(data: Data(contentsOf: URL(fileURLWithPath: "geeknews.json")))
        precondition(feeds.tiles.suffix(2).map(\.widgets) == [[.news], [.geekNews]])
        precondition(Set((fiveWidgets.tiles + daily.tiles + feeds.tiles).flatMap(\.widgets)) == Set(Widget.allCases))
        try checkDaily(daily, date: Date())
        try checkStudio(example: fiveWidgets)
        let sample = DashboardScreen.sample
        var layout = DashboardLayout.initial
        var clock = Playback()
        layout.tiles[1].widgets = [.news, .agents]
        var waiting = sample
        waiting["orca"] = ["counts": [1, 2, 3], "partial": true] as [String: Any]
        let normal = clock.state(for: layout, snapshot: sample, seconds: 0)
        let attention = clock.state(for: layout, snapshot: waiting, seconds: 5)
        let resumed = clock.state(for: layout, snapshot: sample, seconds: 14)
        precondition(normal.widgets[1] == .news && normal.remaining == 20)
        precondition(attention.widgets[1] == .agents && attention.priority)
        precondition(resumed.widgets[1] == .news && resumed.pages[.news] == 0)
        precondition(clock.state(for: layout, snapshot: sample, seconds: 19).pages[.news] == 1)
        layout.prioritizeWaiting = false
        precondition(clock.state(for: layout, snapshot: waiting, seconds: 40).widgets[1] == .news)

        let date = Date(timeIntervalSince1970: 1798428600)
        try checkSystem(fiveWidgets, date: date)
        let device = CommandLine.arguments.contains("--panel") ? MIMOPanel() : nil
        defer { device?.close() }
        layout = .initial
        var images: [Data] = []
        for preset in Preset.allCases {
            layout.choose(preset)
            if preset == .custom {
                layout = fiveWidgets
                let restored = try DashboardLayout(data: layout.data())
                precondition(restored == layout)
            }
            let state = clock.state(for: layout, snapshot: sample, seconds: 0)
            let screen = DashboardScreen(layout: layout, state: state, snapshot: sample, date: date)
            guard let image = screen.render(), let data = DashboardScreen.rgba(image) else {
                throw LayoutError("Failed to render \(preset)")
            }
            precondition(data.count == 800 * 480 * 4)
            precondition(data[0] < 30 && data[2] > data[0] && data[3] == 255)
            for tile in layout.tiles {
                var ink = 0
                for y in tile.y..<(tile.y + tile.height) {
                    for x in tile.x..<(tile.x + tile.width) {
                        if data[(y * 800 + x) * 4 + 1] > 100 { ink += 1 }
                    }
                }
                precondition(ink > 180, "\(preset) contains a blank tile")
            }
            precondition(!images.contains(data))
            images.append(data)
            if CommandLine.arguments.contains("--screenshots") {
                try savePNG(image, name: preset.rawValue)
            }
            if let device {
                try device.open()
                try device.sendFrame(data)
                try device.sendFrame(data)
                print("Transferred \(preset.rawValue) and checked static frame")
            }
        }
        if let device {
            device.close()
            try checkOutput()
            try device.open()
            try device.sendFrame(images[0])
            print("Reopened and transferred the classic layout")
        }
        print("Mimo tests passed")
    }

    @MainActor static func checkDaily(_ grid: DashboardLayout, date: Date) throws {
        var layout = grid
        let sample = DashboardScreen.sample
        var clock = Playback()
        let state = clock.state(for: grid, snapshot: sample, seconds: 0)
        func render(_ snapshot: [String: Any]) -> CGImage {
            DashboardScreen(layout: layout, state: state, snapshot: snapshot, date: date).render()!
        }
        func changedTiles(_ before: CGImage, _ after: CGImage) -> [Widget] {
            let a = DashboardScreen.rgba(before)!, b = DashboardScreen.rgba(after)!
            return grid.tiles.filter { tile in
                (tile.y..<(tile.y + tile.height)).contains { y in
                    let start = (y * 800 + tile.x) * 4
                    let row = start..<(start + tile.width * 4)
                    // Unchanged tiles can differ by one channel level from rendering roundoff.
                    return row.contains { abs(Int(a[$0]) - Int(b[$0])) > 2 }
                }
            }.flatMap(\.widgets)
        }
        let preview = render(sample)
        let affected: [String: [Widget]] = ["now-playing": [.nowPlaying], "hourly": [.daily],
                                           "daily": [.daily, .weekly], "calendar": []]
        for (key, widgets) in affected {
            var missing = sample
            missing[key] = nil
            precondition(changedTiles(preview, render(missing)) == widgets, "Unexpected tile change without \(key)")
        }
        let longTitle = "여름 저녁의 산책 — A Long Walk by the River (Live)"
        func music(_ title: String, after seconds: Double, paused: Bool = false) -> CGImage {
            var snapshot = sample
            var song = sample["now-playing"] as! [String: Any]
            song["title"] = title
            song["titleStart"] = date.addingTimeInterval(-seconds)
            song["state"] = paused ? "paused" : "playing"
            snapshot["now-playing"] = song
            return render(snapshot)
        }
        let start = music(longTitle, after: 0)
        let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        precondition(changedTiles(start, music(longTitle, after: 1)).isEmpty)
        let moved = music(longTitle, after: 4)
        precondition(changedTiles(moved, music(longTitle, after: 4.9)).isEmpty)
        precondition(changedTiles(start, moved) == (motion ? [.nowPlaying] : []))
        let a = DashboardScreen.rgba(start)!, b = DashboardScreen.rgba(moved)!
        for y in 0..<240 {
            let width = (60..<112).contains(y) ? 160 : 400
            let row = (y * 800 * 4)..<((y * 800 + width) * 4)
            precondition(row.allSatisfy { abs(Int(a[$0]) - Int(b[$0])) <= 2 }, "Scroll moved content outside the title")
        }
        for (title, paused) in [("봄", false), (longTitle, true)] {
            let first = music(title, after: 0, paused: paused)
            let next = music(title, after: 4, paused: paused)
            precondition(changedTiles(first, next).isEmpty)
        }
        layout.settings.showEvents = true
        let schedule = render(sample)
        var empty = sample
        empty["calendar"] = ["state": "ready", "events": []] as [String: Any]
        let noEvents = render(empty)
        empty["calendar"] = ["state": "denied", "events": []] as [String: Any]
        precondition(changedTiles(preview, schedule) == [.calendar])
        precondition(changedTiles(schedule, noEvents) == [.calendar])
        precondition(changedTiles(noEvents, render(empty)) == [.calendar])
        if CommandLine.arguments.contains("--screenshots") {
            try savePNG(preview, name: "daily")
            try savePNG(schedule, name: "daily-events")
        }
    }

    @MainActor static func checkSystem(_ custom: DashboardLayout, date: Date) throws {
        let snapshot = DashboardScreen.sample
        let history = snapshot["metrics"] as! [[String: NSNumber]]
        var clock = Playback()
        for var layout in [DashboardLayout.initial, custom] {
            layout.settings.metrics = systemMetricNames()
            let state = clock.state(for: layout, snapshot: snapshot, seconds: 0)
            let image = DashboardScreen(layout: layout, state: state, snapshot: snapshot, date: date).render()!
            let pixels = DashboardScreen.rgba(image)!
            for name in ["gpu", "temp"] {
                var partial = history
                partial[partial.count - 1][name] = nil
                var missing = snapshot
                missing["metrics"] = partial
                let changed = DashboardScreen(layout: layout, state: state, snapshot: missing, date: date).render()!
                precondition(DashboardScreen.rgba(changed) != pixels, "Missing \(name) left a stale value on screen")
            }
            if CommandLine.arguments.contains("--screenshots") {
                try savePNG(image, name: "system-\(layout.preset.rawValue)")
                if layout.focusOnWait {
                    try savePNG(DashboardScreen.waitingPreview(for: layout).render()!, name: "system-waiting")
                }
            }
        }
    }

    @MainActor static func checkOutput() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let studio = Studio(storage: directory.appending(path: "layout.json"))
        defer { studio.finish() }
        func waitForConnection() throws {
            let deadline = Date().addingTimeInterval(8)
            while !studio.connected && studio.usbError == nil && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            guard studio.connected else { throw LayoutError(studio.usbError ?? "USB connection timed out") }
        }
        studio.edit {
            $0.preset = .custom
            $0.tiles = [Tile(x: 0, y: 0, width: 800, height: 480, widgets: [.system])]
            $0.settings.interval = 1
        }
        studio.begin()
        studio.startOutput()
        try waitForConnection()
        precondition(studio.live && studio.streaming && !studio.dirty)
        let panelLayout = studio.saved
        studio.add(.news)
        precondition(studio.pendingSources && studio.saved == panelLayout)
        var notifications = 0
        let updates = studio.objectWillChange.sink { notifications += 1 }
        RunLoop.main.run(until: Date().addingTimeInterval(2.3))
        updates.cancel()
        precondition(notifications == 0, "A healthy USB stream kept updating the closed editor")
        precondition(studio.connected && dashboardSnapshot()["news"] == nil)
        print("Studio output active, local metrics available: \(dashboardSnapshot()["metrics"] != nil)")
        studio.reconnect()
        try waitForConnection()
        studio.stopOutput()
        guard !studio.connected && !studio.streaming && !studio.live else {
            throw LayoutError("Stopping output left automatic collection running")
        }
        studio.undo()
        studio.setLive(true)
        studio.startOutput()
        try waitForConnection()
        studio.stopOutput()
        precondition(studio.live && !studio.connected)
        studio.setLive(false)
        print("Verified draft isolation, reconnect, stop and live preview")
    }

    @MainActor static func checkStudio(example: DashboardLayout) throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "layout.json")
        let studio = Studio(storage: url)
        defer { studio.finish() }
        precondition(!studio.streaming && !studio.live && !studio.dirty)
        let frame = CGRect(x: 200, y: 100, width: 400, height: 240)
        studio.drop(.news, at: CGPoint(x: 149, y: 200), in: frame)
        precondition(!studio.dirty)
        studio.drop(.news, at: CGPoint(x: 264, y: 207), in: frame)
        precondition(studio.selection == 1 && studio.tile.widgets == [.news])
        studio.undo()
        studio.selection = 0
        for height in [40, 136] {
            studio.edit(field: \Tile.height) { $0.moveDivider(0, to: height) }
        }
        studio.endNumberEdit()
        studio.undo()
        precondition(!studio.dirty && !studio.canUndo)
        studio.redo()
        precondition(studio.tile.height == 136)
        studio.undo()
        studio.edit { $0.choose(.grid) }
        precondition(studio.draft.tiles.count == 4 && studio.saved == .initial && studio.canUndo)
        studio.undo()
        precondition(!studio.dirty && studio.canRedo)
        studio.redo()
        precondition(studio.apply())
        let persisted = try DashboardLayout(data: Data(contentsOf: url))
        precondition(persisted == studio.saved && !studio.dirty)
        studio.edit { $0.choose(.custom) }
        studio.drop(.news, at: CGPoint(x: 592, y: 335), in: frame)
        precondition(studio.selection == 4 && studio.tile.isValid)
        precondition(studio.tile.x == 416 && studio.tile.y == 288)
        studio.remove()
        precondition(studio.selection == 3 && studio.draft.tiles.count == 4)
        studio.undo()
        precondition(studio.draft.tiles.count == 5)
        studio.export(directory.appending(path: "export.json"))
        studio.load(URL(fileURLWithPath: "mixed.json"))
        precondition(studio.draft.tiles[1].widgets == [.agents, .news])
        studio.load(directory.appending(path: "export.json"))
        precondition(studio.draft.tiles.count == 5)
        precondition(studio.apply() && studio.issue == nil)
        let backup = try DashboardLayout(data: Data(contentsOf: directory.appending(path: "previous.json")))
        precondition(backup == persisted)
        let badFile = directory.appending(path: "broken.json")
        try Data(#"{"layout":{"middle":[]}}"#.utf8).write(to: badFile)
        studio.load(badFile)
        precondition(studio.issue != nil && !studio.dirty)
        let second = Studio(storage: url)
        precondition(second.draft == studio.saved)
        try Data("broken".utf8).write(to: url)
        let recovered = Studio(storage: url)
        precondition(recovered.issue != nil && recovered.saved == .initial)
        recovered.edit { $0.focusOnWait = true }
        precondition(recovered.apply())
        let preserved = try DashboardLayout(data: Data(contentsOf: directory.appending(path: "previous.json")))
        precondition(preserved == backup)
        let waiting = DashboardScreen.waitingPreview(for: recovered.draft)
        precondition(waiting.layout.preset == .focus && waiting.state.priority && recovered.draft.preset == .classic)
        if CommandLine.arguments.contains("--screenshots") {
            try savePNG(waiting.render()!, name: "waiting")
            studio.issue = nil
            studio.edit(selecting: 1) { $0 = .initial }
            try capture(Editor(studio: studio), size: CGSize(width: 1290, height: 738), name: "editor")
            studio.edit { $0 = example }
            try capture(Editor(studio: studio), size: CGSize(width: 1290, height: 800), name: "editor-custom")
            try capture(Editor(studio: studio), size: CGSize(width: 1020, height: 624), name: "editor-small")
            let permissions = PermissionManager { permission, _ in permission == .music ? .allowed : .needsRequest }
            var settings = studio.draft.settings
            settings.showEvents = true
            let widgets: Set<Widget> = [.nowPlaying, .calendar]
            permissions.refresh(widgets: widgets, showEvents: true)
            waitForPermissions { permissions.status(for: .calendar) == .needsRequest && permissions.status(for: .music) == .allowed }
            let sources = SourceSettings(settings: settings, widgets: widgets, update: { _ in }, permissions: permissions)
            try capture(sources.background(Color(nsColor: .windowBackgroundColor)),
                        size: CGSize(width: 450, height: 590), name: "sources")
        }
    }

    @MainActor static func capture<V: View>(_ view: V, size: CGSize, name: String) throws {
        let rect = CGRect(origin: .zero, size: size)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.frame = rect
        host.layoutSubtreeIfNeeded()
        let bitmap = host.bitmapImageRepForCachingDisplay(in: rect)!
        host.cacheDisplay(in: rect, to: bitmap)
        try savePNG(bitmap.cgImage!, name: name)
    }

    static func savePNG(_ image: CGImage, name: String) throws {
        let bitmap = NSBitmapImageRep(cgImage: image)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw LayoutError("Could not encode preview")
        }
        try png.write(to: URL(fileURLWithPath: ".build/mimo/\(name).png"))
    }
}
