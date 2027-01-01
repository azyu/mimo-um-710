import Foundation

enum Widget: String, CaseIterable, Codable {
    case clock = "clock-weather", agents, system, news, geekNews = "geeknews", codex
    case nowPlaying = "now-playing", daily = "weather-daily", weekly = "weather-weekly", calendar

    var title: String {
        switch self {
        case .clock: "시계와 날씨"
        case .agents: "에이전트"
        case .system: "시스템"
        case .news: "뉴스"
        case .geekNews: "GeekNews"
        case .codex: "Codex"
        case .nowPlaying: "지금 재생 중"
        case .daily: "일간 날씨"
        case .weekly: "주간 날씨"
        case .calendar: "캘린더"
        }
    }

    var symbol: String {
        switch self {
        case .clock: "cloud.sun"
        case .agents: "person.2"
        case .system: "waveform.path.ecg"
        case .news: "newspaper"
        case .geekNews: "chevron.left.forwardslash.chevron.right"
        case .codex: "terminal"
        case .nowPlaying: "music.note"
        case .daily: "sun.max"
        case .weekly: "cloud.sun.rain"
        case .calendar: "calendar"
        }
    }
}

enum Accent: String, CaseIterable, Codable {
    case auto, mint, blue, violet, orange, rose, white

    var title: String {
        switch self {
        case .auto: "자동"
        case .mint: "민트"
        case .blue: "파랑"
        case .violet: "보라"
        case .orange: "주황"
        case .rose: "분홍"
        case .white: "흰색"
        }
    }
}

enum Preset: String, CaseIterable, Codable {
    case classic, grid, focus, custom

    var title: String {
        switch self {
        case .classic: "3단"
        case .grid: "격자"
        case .focus: "집중"
        case .custom: "자유 배치"
        }
    }
}

struct Tile: Codable, Equatable {
    var x, y, width, height: Int
    var widgets: [Widget]
    var accent = Accent.auto
    var textScale = 100
    var locked = false

    var frame: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    var isValid: Bool {
        (128...800).contains(width) && (40...480).contains(height) &&
        (0...800-width).contains(x) && (0...480-height).contains(y) &&
        (80...125).contains(textScale) && !widgets.isEmpty && Set(widgets).count == widgets.count
    }

    func visible(at seconds: Int, rotate: Int, waiting: Bool) -> Widget {
        if waiting && widgets.contains(.agents) { return .agents }
        return widgets[(seconds / rotate) % widgets.count]
    }
}

struct Settings: Decodable, Equatable {
    struct Weather: Decodable, Equatable {
        var location: String
        var latitude, longitude: Double
    }

    var weather: Weather
    var rotate, limit, refresh, articleSeconds, interval: Int
    var category: String
    var metrics: [String]
    var showEvents: Bool
    var location: String { weather.location }
    var json: [String: Any] {
        ["rotate": rotate,
         "weather": ["location": location, "latitude": weather.latitude, "longitude": weather.longitude],
         "news": ["category": category, "limit": limit, "refresh": refresh, "rotate": articleSeconds],
         "system": ["interval": interval, "metrics": metrics],
         "calendar": ["showEvents": showEvents]]
    }
}

struct LayoutError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct DashboardLayout: Equatable {
    private struct CanvasFile: Codable {
        var version = 1
        var preset: Preset
        var tiles: [Tile]
        var prioritizeWaiting: Bool
        var focusOnWait: Bool
    }

    static let maxTiles = 16
    static let maxFileSize = 1_048_576
    static let initial = try! DashboardLayout(data: Data("{}".utf8))
    var settings: Settings
    var preset: Preset
    var tiles: [Tile]
    var prioritizeWaiting: Bool
    var focusOnWait = false

    private static func validated(_ input: [String: Any]) throws -> [String: Any] {
        var problem: NSError?
        guard let result = parseDashboardConfig(input, &problem) else {
            throw problem ?? LayoutError("대시보드 설정이 유효하지 않습니다.")
        }
        return result
    }

    init(data: Data) throws {
        guard var input = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LayoutError("설정은 JSON 객체여야 합니다.")
        }
        let canvas = input.removeValue(forKey: "canvas")
        let config = try Self.validated(input)
        let decoder = JSONDecoder()
        settings = try decoder.decode(Settings.self, from: JSONSerialization.data(withJSONObject: config))
        if let canvas {
            guard input["layout"] == nil, input["heights"] == nil, canvas is [String: Any] else {
                throw LayoutError("canvas와 기존 3단 설정을 동시에 사용할 수 없습니다.")
            }
            let file = try decoder.decode(CanvasFile.self, from: JSONSerialization.data(withJSONObject: canvas))
            guard file.version == 1 else { throw LayoutError("지원하지 않는 레이아웃 버전입니다.") }
            preset = file.preset
            tiles = file.tiles
            prioritizeWaiting = file.prioritizeWaiting
            focusOnWait = file.focusOnWait
        } else {
            let heights = config["heights"] as! [Int]
            let slots = config["slots"] as! [[String]]
            preset = .classic
            prioritizeWaiting = true
            var y = 0
            tiles = heights.indices.map { index in
                defer { y += heights[index] }
                return Tile(x: 0, y: y, width: 800, height: heights[index],
                            widgets: slots[index].compactMap(Widget.init(rawValue:)))
            }
        }
        try validateTiles()
    }

    private func validateTiles() throws {
        guard (1...Self.maxTiles).contains(tiles.count), tiles.allSatisfy(\.isValid) else {
            throw LayoutError("위젯 종류, 중복, 크기 또는 위치를 확인하세요. 화면 크기는 800 × 480입니다.")
        }
        guard preset == .custom || !tiles.contains(where: \.locked) else {
            throw LayoutError("영역 잠금은 자유 배치에서만 사용할 수 있습니다.")
        }
        if preset == .classic {
            guard tiles.count == 3, tiles.allSatisfy({ $0.width == 800 }),
                  tiles[0].y == 0, tiles[1].y == tiles[0].height,
                  tiles[2].y == tiles[1].y + tiles[1].height, tiles[2].y + tiles[2].height == 480
            else { throw LayoutError("3단 레이아웃의 높이 합은 480이어야 합니다.") }
        } else if preset != .custom && tiles.map(\.frame) != Self.frames(preset) {
            throw LayoutError("선택한 배치와 위젯 위치가 일치하지 않습니다.")
        }
    }

    func data(forCLI: Bool = false) throws -> Data {
        try validateTiles()
        var input = settings.json
        if forCLI {
            guard preset == .classic else { throw LayoutError("CLI는 3단 배치만 지원합니다.") }
            input["heights"] = tiles.map(\.height)
            input["layout"] = Dictionary(uniqueKeysWithValues: zip(["top", "middle", "bottom"],
                                                                   tiles.map { $0.widgets.map(\.rawValue) }))
        }
        _ = try Self.validated(input)
        if !forCLI {
            let file = CanvasFile(preset: preset, tiles: tiles, prioritizeWaiting: prioritizeWaiting,
                                  focusOnWait: focusOnWait)
            input["canvas"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(file))
        }
        let data = try JSONSerialization.data(withJSONObject: input, options: [.prettyPrinted, .sortedKeys])
        guard data.count <= Self.maxFileSize else { throw LayoutError("설정 파일이 1MB를 초과합니다.") }
        return data
    }

    var enabledWidgets: Set<Widget> { Set(tiles.flatMap(\.widgets)) }

    var collectors: [String: Any] {
        let enabled = enabledWidgets.map(\.rawValue).sorted()
        return ["slots": [enabled], "weather": settings.json["weather"]!,
                "showEvents": settings.showEvents && enabled.contains(Widget.calendar.rawValue),
                "category": settings.category, "refresh": settings.refresh,
                "limit": settings.limit, "interval": settings.interval]
    }

    static func frames(_ preset: Preset) -> [CGRect] {
        switch preset {
        case .classic:
            [CGRect(x: 0, y: 0, width: 800, height: 80), CGRect(x: 0, y: 80, width: 800, height: 200),
             CGRect(x: 0, y: 280, width: 800, height: 200)]
        case .grid:
            (0..<4).map { CGRect(x: $0 % 2 * 400, y: $0 / 2 * 240, width: 400, height: 240) }
        case .focus:
            [CGRect(x: 0, y: 0, width: 400, height: 480), CGRect(x: 400, y: 0, width: 400, height: 240),
             CGRect(x: 400, y: 240, width: 400, height: 240)]
        case .custom: []
        }
    }

    mutating func choose(_ next: Preset) {
        guard preset != next else { return }
        preset = next
        guard next != .custom else { return }
        let defaults: [Widget] = next == .focus ? [.agents, .clock, .system] : [.clock, .agents, .system, .codex]
        var available = tiles
        tiles = Self.frames(next).enumerated().map { index, rect in
            let main = defaults[index]
            var tile = available.isEmpty
                ? Tile(x: 0, y: 0, width: 800, height: 80, widgets: [main])
                : available.remove(at: available.firstIndex { $0.widgets.first == main } ?? 0)
            tile.x = Int(rect.minX)
            tile.y = Int(rect.minY)
            tile.width = Int(rect.width)
            tile.height = Int(rect.height)
            tile.locked = false
            return tile
        }
    }

    mutating func moveDivider(_ index: Int, to y: Int) {
        guard preset == .classic, (0...1).contains(index) else { return }
        let start = tiles[index].y, end = tiles[index + 1].y + tiles[index + 1].height
        let divider = min(max(y, start + 40), end - 40)
        tiles[index].height = divider - start
        tiles[index + 1].y = divider
        tiles[index + 1].height = end - divider
    }
}
