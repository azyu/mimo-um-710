import SwiftUI

extension DashboardLayout {
    fileprivate func hasWaitingAgents(_ snapshot: [String: Any]) -> Bool {
        guard prioritizeWaiting, let orca = snapshot["orca"] as? [String: Any],
              let counts = orca["counts"] as? [NSNumber], counts.count == 3, counts[1].intValue > 0,
              counts.allSatisfy({ CFGetTypeID($0) != CFBooleanGetTypeID() && ($0 as? Int ?? -1) >= 0 })
        else { return false }
        return tiles.contains { $0.widgets.contains(.agents) }
    }

    func outputLayout(snapshot: [String: Any]) -> Self {
        guard focusOnWait, hasWaitingAgents(snapshot) else { return self }
        var output = self
        let order: [Widget] = [.agents, .clock, .system, .codex, .news, .geekNews, .nowPlaying, .daily, .weekly, .calendar]
        let frames = Self.frames(.focus)
        output.tiles = []
        for widget in order {
            guard var tile = tiles.first(where: { $0.widgets.contains(widget) }) else { continue }
            let frame = frames[output.tiles.count]
            tile.widgets = [widget]
            tile.x = Int(frame.minX)
            tile.y = Int(frame.minY)
            tile.width = Int(frame.width)
            tile.height = Int(frame.height)
            output.tiles.append(tile)
            if output.tiles.count == frames.count { break }
        }
        output.preset = output.tiles.count == 3 ? .focus : .custom
        if output.tiles.count == 1 { output.tiles[0].width = 800 }
        if output.tiles.count == 2 { output.tiles[1].height = 480 }
        return output
    }
}

struct Playback {
    private var start = ProcessInfo.processInfo.systemUptime
    private var last = 0
    private var reading = Set<Widget>()
    private var newsSeconds = [Widget.news: 0, .geekNews: 0]

    struct State {
        let widgets: [Widget]
        let pages: [Widget: Int]
        let remaining: Int
        let priority: Bool
    }

    mutating func state(for layout: DashboardLayout, snapshot: [String: Any], seconds: Int? = nil) -> State {
        let elapsed = seconds ?? max(0, Int(ProcessInfo.processInfo.systemUptime - start))
        if elapsed < last { newsSeconds = newsSeconds.mapValues { _ in 0 } }
        else {
            for feed in reading { newsSeconds[feed, default: 0] += elapsed - last }
        }
        last = elapsed
        let waiting = layout.hasWaitingAgents(snapshot)
        let interval = layout.settings.rotate
        let widgets = layout.tiles.map { $0.visible(at: elapsed, rotate: interval, waiting: waiting) }
        reading = Set(newsSeconds.keys.filter {
            widgets.contains($0) && (snapshot[$0.rawValue] as? [[String: String]])?.isEmpty == false
        })
        let duration = layout.settings.articleSeconds
        return State(widgets: widgets, pages: newsSeconds.mapValues { $0 / duration },
                     remaining: interval - elapsed % interval, priority: waiting)
    }
}

struct DashboardScreen: View {
    let layout: DashboardLayout
    let state: Playback.State
    let snapshot: [String: Any]
    let date: Date

    private let background = Color(red: 9/255, green: 14/255, blue: 22/255)
    private let line = Color(red: 37/255, green: 50/255, blue: 68/255)

    fileprivate func widget(at i: Int) -> WidgetView {
        WidgetView(widget: state.widgets[i], tile: layout.tiles[i], settings: layout.settings,
                   snapshot: snapshot, date: date, page: state.pages[state.widgets[i], default: 0])
    }

    fileprivate func tileView(at i: Int) -> some View {
        let tile = layout.tiles[i]
        return widget(at: i)
            .frame(width: CGFloat(tile.width), height: CGFloat(tile.height))
            .background(background)
            .clipped()
            .overlay(alignment: .top) {
                if tile.y > 0 { line.frame(height: 2).padding(.horizontal, 16) }
            }
            .overlay(alignment: .leading) {
                if tile.x > 0 { line.frame(width: 2).padding(.vertical, 12) }
            }
            .environment(\.colorScheme, .dark)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            background
            ForEach(layout.tiles.indices, id: \.self) { i in
                let tile = layout.tiles[i]
                tileView(at: i).offset(x: CGFloat(tile.x), y: CGFloat(tile.y))
            }
        }
        .frame(width: 800, height: 480)
    }

    @MainActor fileprivate static func rasterize(_ view: some View) -> CGImage? {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        renderer.isOpaque = true
        return renderer.cgImage
    }

    @MainActor func render() -> CGImage? { Self.rasterize(self) }

    static func waitingPreview(for draft: DashboardLayout) -> Self {
        var snapshot = sample
        snapshot["orca"] = ["counts": [3, 2, 12], "partial": false] as [String: Any]
        let layout = draft.outputLayout(snapshot: snapshot)
        var time = Playback()
        let state = time.state(for: layout, snapshot: snapshot)
        return Self(layout: layout, state: state, snapshot: snapshot, date: Date())
    }

    fileprivate static func bitmap() -> CGContext? {
        CGContext(data: nil, width: 800, height: 480, bitsPerComponent: 8, bytesPerRow: 800 * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
    }

    static func rgba(_ image: CGImage) -> Data? {
        guard image.width == 800, image.height == 480, let buffer = bitmap() else { return nil }
        buffer.draw(image, in: CGRect(x: 0, y: 0, width: 800, height: 480))
        return buffer.data.map { Data(bytes: $0, count: buffer.bytesPerRow * buffer.height) }
    }

    static let sample: [String: Any] = {
        let loads = [23, 16, 12, 28, 38, 23, 43, 81, 38, 27, 32, 40, 23, 16, 18,
                     22, 38, 32, 56, 48, 29, 37, 43, 36, 22, 13, 19, 22, 37, 28]
        let metrics = loads.enumerated().map { index, load -> [String: Double] in
            let i = Double(index)
            return ["cpu": Double(load), "gpu": Double(loads[(index + 12) % loads.count]) * 0.75,
                    "ram": 18 + i * 0.25 + sin(i / 2) * 1.2, "ram_total": 48,
                    "power": Double(load) * 0.28 + 5 + cos(i) * 2, "temp": 45 + sin(i / 3) * 4 + Double(load) * 0.12]
        }
        let now = Date()
        let label = DateFormatter()
        label.locale = Locale(identifier: "ko_KR")
        label.timeZone = TimeZone(identifier: "Asia/Seoul")
        let hours = [(8, 10, "cloud.sun.fill"), (9, 10, "sun.max.fill"), (10, 20, "cloud.sun.fill"),
                     (11, 30, "cloud.fill"), (10, 70, "cloud.rain.fill"), (9, 40, "cloud.drizzle.fill")]
        let hourly = hours.enumerated().map { index, hour in
            ["label": "\(13 + index)시",
             "temp": "\(hour.0)°", "rain": "\(hour.1)%", "symbol": hour.2]
        }
        label.dateFormat = "E"
        let days = [(3, 11, 70, "cloud.rain.fill"), (2, 9, 20, "cloud.sun.fill"), (1, 8, 0, "sun.max.fill"),
                    (-1, 6, 10, "sun.max.fill"), (0, 7, 30, "cloud.fill"), (2, 10, 50, "cloud.drizzle.fill"),
                    (4, 12, 10, "cloud.sun.fill")]
        let daily = days.enumerated().map { index, day in
            ["label": index == 0 ? "오늘" : label.string(from: now.addingTimeInterval(Double(index) * 86400)),
             "low": "\(day.0)°", "high": "\(day.1)°", "rain": "\(day.2)%", "symbol": day.3]
        }
        let events: [[String: Any]] = [
            ["title": "점심 약속", "start": now.addingTimeInterval(3600), "allDay": false],
            ["title": "전시 관람", "start": now.addingTimeInterval(10800), "allDay": false]
        ]
        return [
            "weather": ["symbol": "cloud.sun.fill", "temp": "8.4°C", "humidity": "42%", "wind": "2.1 m/s"],
            "hourly": hourly, "daily": daily,
            "now-playing": ["state": "playing", "title": "Soft Horizon", "artist": "Mimo Trio",
                            "album": "After the Rain", "position": 84, "duration": 222, "titleStart": now] as [String: Any],
            "calendar": ["state": "ready", "events": events] as [String: Any],
            "orca": ["counts": [3, 0, 12], "partial": false] as [String: Any],
            "rex": [4, 8, 16], "metrics": metrics,
            "codex": [300: ["used": 31.0, "reset": Date().addingTimeInterval(7800)],
                      10080: ["used": 68.0, "reset": Date().addingTimeInterval(190800)]],
            "geeknews": [
                ["title": "사티아 나델라 - AI 시대는 그 시대를 살아가는 사람들에게도 황금기일까?"],
                ["title": "작은 언어 모델을 노트북에서 실행하는 방법"],
                ["title": "브라우저는 한글을 어떻게 화면에 그릴까?"],
                ["title": "오픈소스 프로젝트의 첫 기여자를 위한 안내서"],
                ["title": "오래된 모니터로 나만의 대시보드 만들기"],
                ["title": "키보드로만 사용하는 작은 코드 편집기"]
            ],
            "news": [
                ["title": "서울의 아침을 여는 한강 자전거 길", "source": "생활"],
                ["title": "밤하늘을 올려다볼 시간, 이달의 별자리", "source": "과학"],
                ["title": "도심에서 만나는 작은 독립 서점 다섯 곳", "source": "문화"],
                ["title": "작업 환경을 바꾸는 데스크 셋업 이야기", "source": "기술"],
                ["title": "주말에 가볼 만한 전시와 공연", "source": "문화"],
                ["title": "숲길 따라 걷는 서울 둘레길", "source": "생활"]
            ]
        ]
    }()
}

@MainActor
final class DashboardRenderer {
    private let buffer = DashboardScreen.bitmap()
    private var frames: [CGRect] = []
    private var inputs: [NSArray] = []
    private var image: CGImage?
    private var pixels: Data?

    func render(_ screen: DashboardScreen) -> CGImage? {
        guard let buffer else { return nil }
        let next = screen.layout.tiles.map { tile in
            CGRect(x: tile.x, y: 480 - tile.y - tile.height, width: tile.width, height: tile.height)
        }
        let values = next.indices.map { screen.widget(at: $0).renderInputs }
        if frames != next || image == nil {
            guard let full = screen.render() else { return nil }
            buffer.draw(full, in: CGRect(x: 0, y: 0, width: 800, height: 480))
        } else {
            let changed = next.indices.filter { i in
                values[i] != inputs[i] && !next.dropFirst(i + 1).contains { $0.contains(next[i]) }
            }
            if changed.isEmpty { return image }
            for i in changed {
                guard let tile = DashboardScreen.rasterize(screen.tileView(at: i)) else {
                    image = nil
                    pixels = nil
                    return nil
                }
                buffer.saveGState()
                // Each higher tile is opaque. Preserve its pixels even when the tile below changes.
                for rect in next.dropFirst(i + 1) where rect.intersects(next[i]) {
                    buffer.addRect(next[i])
                    buffer.addRect(rect)
                    buffer.clip(using: .evenOdd)
                }
                buffer.draw(tile, in: next[i])
                buffer.restoreGState()
            }
        }
        frames = next
        inputs = values
        pixels = nil
        image = buffer.makeImage()
        return image
    }

    func rgba() -> Data? {
        if let pixels { return pixels }
        guard image != nil, let buffer, let bytes = buffer.data else { return nil }
        pixels = Data(bytes: bytes, count: buffer.bytesPerRow * buffer.height)
        return pixels
    }
}
