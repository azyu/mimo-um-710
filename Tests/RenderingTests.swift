import SwiftUI

@MainActor
func checkIncrementalRendering() {
    let renderer = DashboardRenderer()
    let start = Date(timeIntervalSince1970: 1709218798) // 2024-02-29 23:59:58 KST
    var layout = DashboardLayout.initial
    layout.preset = .custom
    layout.tiles = [
        Tile(x: 16, y: 20, width: 496, height: 264, widgets: [.weekly]),
        Tile(x: 320, y: 128, width: 400, height: 240, widgets: [.calendar]),
        Tile(x: 32, y: 256, width: 384, height: 192, widgets: [.nowPlaying])
    ]
    var snapshot = DashboardScreen.sample
    var song = snapshot["now-playing"] as! [String: Any]
    song["state"] = "paused"
    snapshot["now-playing"] = song

    @discardableResult
    func check(_ second: Double, line: UInt = #line) -> CGImage {
        var playback = Playback()
        let state = playback.state(for: layout, snapshot: snapshot, seconds: Int(second))
        let screen = DashboardScreen(layout: layout, state: state, snapshot: snapshot,
                                     date: start.addingTimeInterval(second))
        let image = renderer.render(screen)!
        let actual = renderer.rgba()!
        let expected = DashboardScreen.rgba(screen.render()!)!
        precondition(actual.count == expected.count, line: line)
        if actual != expected {
            // Separate passes through ImageRenderer can round a channel differently.
            let a = [UInt8](actual), b = [UInt8](expected)
            precondition(a.indices.allSatisfy { abs(Int(a[$0]) - Int(b[$0])) <= 2 },
                         "Incremental pixels differ from a full render", line: line)
        }
        return image
    }

    precondition(renderer.rgba() == nil)
    let first = check(0)
    snapshot["calendar"] = nil
    precondition(check(1) === first, "Hidden events or a paused track invalidated a static frame")
    precondition(check(2) !== first, "The calendar missed midnight in Seoul")
    snapshot["daily"] = nil
    check(2)
    layout.tiles[1].accent = .orange
    check(2)
    layout.tiles[1].x += 40
    check(2)
    layout.tiles.remove(at: 1)
    check(2)
    song["state"] = "playing"
    song["updated"] = start.addingTimeInterval(2)
    snapshot["now-playing"] = song
    let playing = check(2)
    precondition(check(7) !== playing, "Music progress did not refresh")

    layout.tiles = [Tile(x: 400, y: 80, width: 400, height: 400, widgets: [.nowPlaying])]
    song["updated"] = nil
    song["titleStart"] = start.addingTimeInterval(0.5)
    for (width, height) in [(400, 400), (400, 200), (200, 400)] {
        let art = Color(red: 0, green: 1, blue: 0).frame(width: CGFloat(width), height: CGFloat(height))
        song["artwork"] = NSImage(cgImage: ImageRenderer(content: art).cgImage!, size: .zero)
        snapshot["now-playing"] = song
        let still = check(0)
        precondition(check(1) === still, "A static song invalidated the frame")
        let data = renderer.rgba()!
        var green = 0
        for i in stride(from: 0, to: data.count, by: 4) {
            if data[i] < 40 && data[i + 1] > 240 && data[i + 2] < 40 { green += 1 }
        }
        precondition(green == width * height / 4, "Artwork lost corners or its aspect ratio")
    }
    let running = renderer.rgba()!
    song["state"] = "paused"
    snapshot["now-playing"] = song
    check(1)
    let paused = renderer.rgba()!
    let progress = ((80 + 358) * 800 + 400 + 100) * 4
    precondition(running[progress + 1] < 200 && paused[progress..<(progress + 3)].allSatisfy { $0 > 250 },
                 "Pausing should turn the filled part of the progress bar white")
    let aboveBar = 0..<((80 + 340) * 800 * 4)
    precondition(aboveBar.allSatisfy { abs(Int(running[$0]) - Int(paused[$0])) <= 2 },
                 "Pausing moved the cover or track details")
    song["state"] = "playing"
    song["title"] = "A long title that needs to scroll across the music tile"
    snapshot["now-playing"] = song
    let held = check(2.4)
    let moved = check(2.8)
    precondition((held !== moved) == !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)

    layout.tiles = [Tile(x: 0, y: 0, width: 400, height: 240, widgets: [.clock]),
                    Tile(x: 0, y: 0, width: 400, height: 240, widgets: [.calendar])]
    let covered = check(6)
    precondition(check(7) === covered, "A fully covered clock invalidated the frame")

    layout.tiles = [Tile(x: 0, y: 0, width: 400, height: 320, widgets: [.news])]
    func headlines(_ title: String, source: String = "서울신문") -> Data {
        let article = ["title": title, "source": source]
        snapshot["news"] = Array(repeating: article, count: 5)
        check(0)
        return renderer.rgba()!
    }
    let prefix = "한강 자전거길 정비 마무리, 주말부터 전 구간 "
    let open = headlines(prefix + "개방"), closed = headlines(prefix + "통제")
    let rowBytes = layout.tiles[0].height / 5 * 800 * 4
    for row in 0..<5 {
        let end = (row + 1) * rowBytes
        let secondLine = (end - rowBytes / 2)..<end
        precondition(open[secondLine] != closed[secondLine], "News row \(row) lost its second line")
    }
    let short = headlines("속보"), otherSource = headlines("속보", source: "한국일보")
    precondition((0..<64).contains { y in
        let leftHalf = y * 3200..<(y * 3200 + 200 * 4)
        return short[leftHalf] != otherSource[leftHalf]
    }, "The publisher should follow a short title in the left half of the tile")
    let long = String(repeating: "전국 주요 도로 교통 상황 ", count: 5)
    precondition(headlines(long) != headlines(long, source: "한국일보"), "Truncation hid the publisher")

    let title = "사티아 나델라 - AI 시대는 그 시대를 살아가는 사람들에게도 황금기일까?"
    let titleOnly = headlines(title, source: "")
    layout.tiles[0].widgets = [.geekNews]
    snapshot["geeknews"] = Array(repeating: ["title": title, "source": "GeekNews"], count: 5)
    snapshot["news"] = nil
    let geek = check(0)
    precondition(renderer.rgba() == titleOnly, "GeekNews should show the title without a publisher")
    snapshot["news"] = DashboardScreen.sample["news"]
    precondition(check(1) === geek, "Google News invalidated a GeekNews tile")
    snapshot["geeknews"] = DashboardScreen.sample["geeknews"]
    precondition(check(2) !== geek, "GeekNews titles did not refresh")
}
