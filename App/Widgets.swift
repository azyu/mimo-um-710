import SwiftUI

private let ink = Color(red: 0.95, green: 0.97, blue: 1)
private let muted = Color(red: 0.61, green: 0.69, blue: 0.78)
private let seafoam = Color(red: 0.33, green: 0.90, blue: 0.69)
private let sky = Color(red: 0.38, green: 0.79, blue: 1)
private let lavender = Color(red: 0.76, green: 0.63, blue: 1)
private let amber = Color(red: 1, green: 0.74, blue: 0.33)
private let coral = Color(red: 1, green: 0.51, blue: 0.62)

extension Accent {
    var color: Color? {
        switch self {
        case .auto: nil
        case .mint: seafoam
        case .blue: sky
        case .violet: lavender
        case .orange: amber
        case .rose: coral
        case .white: ink
        }
    }
}

struct WidgetView: View {
    let widget: Widget
    let tile: Tile
    let settings: Settings
    let snapshot: [String: Any]
    let date: Date
    let page: Int

    private var side: CGFloat { min(24, max(8, CGFloat(tile.width) * 0.04)) }
    private var inset: CGFloat { min(widget == .news || widget == .geekNews ? 8 : 15, CGFloat(tile.height) * 0.08) }
    private var w: CGFloat { CGFloat(tile.width) - 2 * side }
    private var h: CGFloat { CGFloat(tile.height) - 2 * inset }
    private var scale: CGFloat { CGFloat(tile.textScale) / 100 }
    private var tint: Color? { tile.accent.color }

    var renderInputs: NSArray {
        let values: [Any?]
        switch widget {
        case .clock:
            values = [floor(date.timeIntervalSince1970), settings.location, snapshot["weather"]]
        case .calendar:
            let today = calendarMonth(date)
            values = [today.year, today.month, today.day, settings.showEvents, settings.showEvents ? snapshot["calendar"] : nil]
        case .daily:
            values = [settings.location, snapshot["weather"], snapshot["hourly"], snapshot["daily"]]
        case .weekly:
            values = [settings.location, snapshot["daily"]]
        case .agents:
            values = [snapshot["orca"], snapshot["rex"]]
        case .system:
            values = [settings.metrics, snapshot["metrics"]]
        case .news, .geekNews:
            values = [page, snapshot[widget.rawValue]]
        case .codex:
            values = [snapshot["codex"]]
        case .nowPlaying:
            let song = snapshot["now-playing"] as? [String: Any] ?? [:]
            let music = MusicLayout(self, song)
            let position = music.showProgress || music.inlineProgress ? musicPosition(song, date) : nil
            values = [song["state"], song["title"], song["artist"], song["album"], song["artwork"],
                      music.duration, position, music.offset]
        }
        return ([widget.rawValue, tile.accent.rawValue, tile.textScale] + values) as NSArray
    }

    var body: some View {
        Group {
            switch widget {
            case .clock: clock
            case .agents: agents
            case .system: system
            case .news, .geekNews: news
            case .codex: codex
            case .nowPlaying: nowPlaying
            case .daily: forecast(weekly: false)
            case .weekly: forecast(weekly: true)
            case .calendar: calendar
            }
        }
        .foregroundStyle(ink)
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .monospacedDigit()
        .frame(width: w, height: h)
    }

    private func font(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size * scale, weight: weight)
    }

    private func heading(_ title: String, _ color: Color, _ size: CGFloat) -> some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 4, height: size)
            Text(title).font(font(size, .bold)).foregroundStyle(color)
        }
    }

    private static func kst(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        formatter.dateFormat = format
        return formatter
    }

    private static let day = kst("yyyy년 M월 d일 EEEE")
    private static let time = kst("HH:mm:ss")
    private static let reset = kst("MM/dd  HH:mm")
    private static let eventDate = kst("M/d")
    private static let eventTime = kst("HH:mm")

    private var clock: some View {
        let wide = w >= 480
        let size = wide ? min(76, h * 0.87, w * 0.083) : min(76, h * 0.4, w * 0.2)
        let time = Text(Self.time.string(from: date)).font(font(max(22, size), .bold)).foregroundStyle(tint ?? ink)
        let day = Text(Self.day.string(from: date)).font(font(min(29, w * 0.065, h * 0.4)))
        return Group {
            if wide {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        day
                        if h >= 46 { weather(width: w * 0.6 - 12) }
                    }
                    Spacer(minLength: 0)
                    time.frame(width: w * 0.4, alignment: .trailing)
                }
            } else {
                VStack(spacing: min(15, h * 0.055)) {
                    if h >= 105 { day.foregroundStyle(muted) }
                    time
                    if h >= 64 { weather(width: w) }
                }
            }
        }
    }

    private func weather(width: CGFloat) -> some View {
        let data = snapshot["weather"] as? [String: String]
        let details = width >= 260 && h >= 180 && w < 480
        let size = details ? 18 : min(18, max(12, width / 22) / scale, h * 0.31)
        let layout = details ? AnyLayout(VStackLayout(spacing: 5)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            HStack(spacing: 7) {
                Text(settings.location).foregroundStyle(tint ?? sky)
                if let data {
                    Image(systemName: data["symbol"] ?? "cloud").foregroundStyle(amber)
                    Text(data["temp"] ?? "—").layoutPriority(1)
                } else { Text("—").foregroundStyle(muted) }
            }
            if let data, width >= 250 {
                HStack(spacing: 6) {
                    Image(systemName: "drop.fill").foregroundStyle(sky)
                    Text(data["humidity"] ?? "—")
                    if width >= 346 || details {
                        Image(systemName: "wind").foregroundStyle(muted)
                        Text(data["wind"] ?? "—")
                    }
                }
            }
        }
        .font(font(size))
    }

    private struct MusicLayout {
        let duration: Double
        let showProgress, inlineProgress, portrait: Bool
        let cover, size, gap, titleWidth, overflow, offset: CGFloat
        let titleFont: NSFont

        init(_ view: WidgetView, _ song: [String: Any]) {
            let w = view.w, h = view.h
            duration = (song["duration"] as? NSNumber)?.doubleValue ?? 0
            showProgress = duration > 0 && h >= 96 && w >= 160
            inlineProgress = !showProgress && duration > 0 && w >= 410
            portrait = h >= 300 && h > w
            cover = portrait ? min(w * 0.75, CGFloat(view.tile.height) / 2) : min(w * 0.38, h * (showProgress ? 0.68 : 0.96), 224)
            size = max(13, min(35, h * (h < 96 ? 0.34 : 0.15), w * 0.07))
            gap = min(22, w * 0.045)
            titleWidth = portrait ? w : w - cover - gap - (inlineProgress ? w * 0.4 + gap : 0)
            titleFont = NSFont.monospacedDigitSystemFont(ofSize: size * view.scale, weight: .bold)
            let title = song["title"] as? NSString ?? ""
            overflow = title.size(withAttributes: [.font: titleFont]).width - titleWidth
            offset = musicTitleOffset(song, view.date, overflow)
        }
    }

    @ViewBuilder private func musicTitle(_ title: String, _ music: MusicLayout) -> some View {
        let offset = music.offset
        if offset >= 0 {
            Text(title).fixedSize().offset(x: -offset)
                .frame(width: music.titleWidth, alignment: .leading).clipped()
                .mask {
                    HStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .white], startPoint: .leading, endPoint: .trailing)
                            .frame(width: min(12, offset))
                        Color.white
                        LinearGradient(colors: [.white, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: min(12, max(0, music.overflow - offset)))
                    }
                }
        } else {
            Text(title)
        }
    }

    @ViewBuilder private var nowPlaying: some View {
        let song = snapshot["now-playing"] as? [String: Any] ?? [:]
        let state = song["state"] as? String
        let color = tint ?? coral
        if let title = song["title"] as? String, state == "playing" || state == "paused" {
            let paused = state == "paused"
            let progressColor = paused ? Color.white : color
            let music = MusicLayout(self, song)
            let layout = music.portrait ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: music.gap))
            VStack(spacing: min(20, h * 0.08)) {
                layout {
                    Group {
                        if let artwork = song["artwork"] as? NSImage {
                            Image(nsImage: artwork).resizable().scaledToFit()
                        } else {
                            LinearGradient(colors: [color.opacity(0.75), lavender.opacity(0.3)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                                .overlay { Image(systemName: "music.note").font(.system(size: music.cover * 0.48, weight: .bold)) }
                                .clipShape(RoundedRectangle(cornerRadius: music.cover * 0.14))
                        }
                    }.frame(width: music.cover, height: music.cover)
                    VStack(alignment: music.portrait ? .center : .leading, spacing: min(6, h * 0.025)) {
                        HStack(spacing: 5) {
                            if paused && !music.showProgress && !music.inlineProgress {
                                Image(systemName: "pause.fill").foregroundStyle(color)
                            }
                            musicTitle(title, music)
                        }.font(Font(music.titleFont)).minimumScaleFactor(1)
                        if h >= 55, let artist = song["artist"] as? String, !artist.isEmpty {
                            Text(artist).font(font(max(13, music.size * 0.72))).foregroundStyle(color)
                        }
                        if h >= 150, let album = song["album"] as? String, !album.isEmpty {
                            Text(album).font(font(max(12, music.size * 0.56))).foregroundStyle(muted)
                        }
                    }.frame(maxWidth: .infinity, alignment: music.portrait ? .center : .leading)
                    if music.inlineProgress {
                        musicProgress(song, music.duration, progressColor).frame(width: w * 0.4)
                    }
                }
                if music.showProgress { musicProgress(song, music.duration, progressColor) }
            }
        } else {
            let caption = switch state {
            case "denied": "음악 앱 자동화 권한 필요"
            case "stopped": "재생 중인 음악 없음"
            case "unavailable": "재생 정보 없음"
            default: "음악 확인 중…"
            }
            HStack {
                Image(systemName: "music.note").foregroundStyle(color)
                Text(caption).foregroundStyle(muted)
            }.font(font(min(24, h * 0.5, w * 0.09)))
        }
    }

    private func musicProgress(_ song: [String: Any], _ duration: Double, _ color: Color) -> some View {
        let position = musicPosition(song, date)
        return HStack(spacing: 10) {
            Text(musicTime(position))
            Capsule().fill(muted.opacity(0.22)).frame(height: min(10, max(5, h * 0.044)))
                .overlay(alignment: .leading) {
                    GeometryReader { geo in
                        Capsule().fill(color).frame(width: geo.size.width * position / duration)
                    }
                }
            Text(musicTime(duration))
        }.foregroundStyle(muted).font(font(max(13, min(19, w * 0.047, h * 0.12))))
    }

    @ViewBuilder private func forecast(weekly: Bool) -> some View {
        let current = snapshot["weather"] as? [String: String]
        let days = snapshot["daily"] as? [[String: String]] ?? []
        let items = weekly ? days : snapshot["hourly"] as? [[String: String]] ?? []
        let color = tint ?? (weekly ? seafoam : sky)
        let wide = w >= 530 && h < 130
        let detailed = h >= 135 && w >= 210
        let columnWidth: CGFloat = detailed ? 42 : (weekly ? 62 : 54) * max(1, scale)
        let count = min(items.count, max(1, Int((wide ? w - 160 : w) / columnWidth)))
        let layout = wide ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 9))
        layout {
            if wide || detailed {
                VStack(alignment: .leading, spacing: 5) {
                    if detailed || h >= 56 {
                        HStack {
                            heading(weekly ? "주간 날씨" : "일간 날씨", color, min(19, w * 0.052, max(14, h * 0.14)))
                            if !wide {
                                Spacer(minLength: 4)
                                Text(settings.location).font(font(min(17, h * 0.1))).foregroundStyle(muted)
                            }
                        }
                    }
                    if !weekly {
                        HStack(spacing: 8) {
                            if let symbol = current?["symbol"] { Image(systemName: symbol).foregroundStyle(amber) }
                            Text(current?["temp"] ?? "—").fontWeight(.bold).layoutPriority(1)
                            if !wide && w >= 250 {
                                Spacer(minLength: 2)
                                HStack(spacing: 6) {
                                    Text("↓ " + (days.first?["low"] ?? "—")).foregroundStyle(sky)
                                    Text("↑ " + (days.first?["high"] ?? "—")).foregroundStyle(amber)
                                }.font(font(min(27, h * 0.14, w / (15 * scale))))
                            }
                        }.font(font(wide ? 20 : min(33, h * 0.16, w * 0.09, w / (10 * scale))))
                    } else if wide {
                        Text(settings.location).font(font(17)).foregroundStyle(color)
                    }
                }.frame(width: wide ? 142 : w, alignment: .leading)
            } else if !weekly {
                HStack(spacing: 6) {
                    if w >= 365 * scale { Text(settings.location).foregroundStyle(color) }
                    if let symbol = current?["symbol"] { Image(systemName: symbol).foregroundStyle(amber) }
                    Text(current?["temp"] ?? "—")
                    if w >= 185 * scale { Text((days.first?["low"] ?? "—") + " / " + (days.first?["high"] ?? "—")).foregroundStyle(muted) }
                }.font(font(min(23, w * 0.14, h * 0.45)))
            }
            if weekly || detailed || wide || h >= 96 {
                if count > 0 {
                    HStack(spacing: 0) {
                        ForEach(0..<count, id: \.self) { i in
                            forecastColumn(items[i], weekly: weekly, color: color, detailed: detailed)
                        }
                    }
                } else {
                    Text(weekly ? "주간 예보 없음" : "시간별 예보 없음")
                        .font(font(min(19, w * 0.11))).foregroundStyle(muted)
                }
            }
        }
    }

    private func forecastColumn(_ item: [String: String], weekly: Bool, color: Color, detailed: Bool) -> some View {
        let size = detailed ? min(22, w / (weekly ? 18 : 16), h * (weekly ? 0.1 : 0.09)) : min(17, max(13, h * 0.29))
        let symbol = item["symbol"]
        let icon = Image(systemName: symbol ?? "minus").foregroundStyle(symbol == nil ? muted : amber)
        return VStack(spacing: detailed ? min(9, h * 0.03) : 1) {
            HStack(spacing: 3) {
                Text(item["label"] ?? "—").foregroundStyle(item["label"] == "오늘" ? color : muted)
                if !detailed { icon }
            }.font(font(size * 0.86))
            if detailed { icon.font(font(size * 1.2)).frame(height: size * 1.6) }
            if weekly && detailed {
                Text(item["high"] ?? "—").font(font(min(size, w / (20 * scale)), .bold))
                Text(item["low"] ?? "—").font(font(size * 0.88)).foregroundStyle(muted)
            } else {
                let range = (item["low"] ?? "—") + "/" + (item["high"] ?? "—")
                Text(weekly ? range : item["temp"] ?? "—").font(font(size, .bold))
            }
            if detailed || h >= 62 {
                Text(item["rain"] ?? "—").foregroundStyle(sky).font(font(size * 0.79))
            }
        }.padding(.horizontal, detailed ? 4 : 3).frame(maxWidth: .infinity)
    }

    private var calendar: some View {
        let month = calendarMonth(date)
        let color = tint ?? lavender
        let showGrid = h >= (settings.showEvents && w < 340 ? 178 : 134) && w >= 168
        let beside = w >= 340 && showGrid && h <= w
        let events = settings.showEvents && (beside || h >= 74 || w >= 310)
        let gridWidth = events && beside ? w * 0.55 : w
        let agendaHeight = beside || h < 74 ? h : showGrid ? max(26, min(h - 156, 145)) : h * 0.56
        let gridHeight = events && !beside ? h - agendaHeight - 6 : h
        let layout = beside || h < 74 ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 6))
        return layout {
            if showGrid {
                let weeks = (month.leadingDays + month.days + 6) / 7
                let rowHeight = gridHeight / CGFloat(weeks + 2)
                let size = min(24, rowHeight * 0.65, gridWidth / 13)
                let todaySize = min(size, min(rowHeight, gridWidth / 7) * 0.6 / scale)
                VStack(spacing: 0) {
                    heading("\(month.year)년 \(month.month)월", color, min(23, size * 1.13))
                        .frame(maxWidth: .infinity, alignment: .leading).frame(height: rowHeight)
                    ForEach(0...weeks, id: \.self) { row in
                        HStack(spacing: 0) {
                            ForEach(0..<7, id: \.self) { column in
                                let day = (row - 1) * 7 + column - month.leadingDays + 1
                                let today = day == month.day
                                let weekday = ["일", "월", "화", "수", "목", "금", "토"][column]
                                let label = row == 0 ? weekday : (1...month.days).contains(day) ? String(day) : ""
                                let text = column == 0 ? coral : column == 6 ? sky : row == 0 ? muted : ink
                                Text(label).font(font(today ? todaySize : row == 0 ? size * 0.8 : size, today ? .bold : .semibold))
                                    .foregroundStyle(today ? Color.black : text)
                                    .frame(maxWidth: .infinity).frame(height: rowHeight)
                                    .background { if today { Circle().fill(color).padding(0.5) } }
                            }
                        }
                    }
                }.frame(width: gridWidth, height: gridHeight)
            } else {
                Text(w >= 265 ? Self.day.string(from: date) : "\(month.month)월 \(month.day)일")
                    .font(font(min(30, h * 0.4, w * 0.15), .bold)).foregroundStyle(color)
            }
            if events { schedule(color, height: agendaHeight, narrow: beside) }
        }
    }

    private func schedule(_ color: Color, height: CGFloat, narrow: Bool) -> some View {
        let data = snapshot["calendar"] as? [String: Any]
        let events = data?["events"] as? [[String: Any]] ?? []
        let caption = switch data?["state"] as? String {
        case "denied": "캘린더 권한 필요"
        case "unavailable": "일정 확인 불가"
        case "ready": "예정된 일정 없음"
        default: "일정 확인 중…"
        }
        let expanded = height >= 74
        let count = min(3, max(1, Int((height - 24) / (narrow ? 60 : 32) / scale)))
        let size = min(19, max(13, h * 0.08))
        return VStack(alignment: .leading, spacing: expanded ? 10 : 0) {
            if expanded { heading("다가오는 일정", color, size * 0.92) }
            if data?["state"] as? String != "ready" || events.isEmpty {
                Text(caption).font(font(size)).foregroundStyle(muted)
            } else {
                ForEach(0..<min(events.count, count), id: \.self) { i in
                    let event = events[i]
                    let start = event["start"] as? Date
                    let time = event["allDay"] as? Bool == true ? "종일" : start.map(Self.eventTime.string) ?? "—"
                    let layout = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                        : AnyLayout(HStackLayout(spacing: 6))
                    layout {
                        Text((start.map(Self.eventDate.string) ?? "") + "  " + time)
                            .font(font(size * 0.84)).foregroundStyle(color)
                        Text(event["title"] as? String ?? "—").font(font(size))
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var agents: some View {
        let orca = snapshot["orca"] as? [String: Any]
        let counts = orca?["counts"] as? [Int] ?? []
        let partial = orca?["partial"] as? Bool == true
        let stacked = w < 530 && h >= 120
        let height = stacked ? (h - 18) / 2 : h
        let width = stacked ? w : (w - 32) / 2
        if h < 62 || width < 140 {
            let waiting = counts.indices.contains(1) ? String(counts[1]) : "—"
            HStack {
                Text("ORCA").foregroundStyle(tint ?? lavender)
                Text("대기 \(waiting)").foregroundStyle(counts.indices.contains(1) && counts[1] > 0 ? amber : ink)
                if partial { Text("일부").foregroundStyle(amber) }
            }.font(font(min(24, w * 0.12)))
        } else {
            let layout = stacked ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 15))
            layout {
                counters("ORCA", ["Working", "Waiting", "Done"], counts, tint ?? lavender, width, height, partial)
                Rectangle().fill(muted.opacity(0.22)).frame(width: stacked ? w : 2, height: stacked ? 2 : min(140, h))
                counters("REX", ["Sessions", "Windows", "Panes"], snapshot["rex"] as? [Int] ?? [],
                         tint ?? sky, width, height, false)
            }
        }
    }

    private func counters(_ title: String, _ names: [String], _ counts: [Int], _ color: Color,
                          _ width: CGFloat, _ height: CGFloat, _ partial: Bool) -> some View {
        let number = min(48, height * 0.32, width * 0.135)
        let label = min(19, height * 0.16, width * 0.052)
        return VStack(alignment: .leading, spacing: min(10, height * 0.05)) {
            HStack {
                heading(title, color, min(22, height * 0.18, width * 0.09))
                if partial { Text("일부 집계").font(font(label * 0.89)).foregroundStyle(amber) }
            }
            HStack(spacing: 4) {
                ForEach(names.indices, id: \.self) { i in
                    let value = counts.indices.contains(i) ? counts[i] : nil
                    let waiting = names[i] == "Waiting" && (value ?? 0) > 0
                    VStack(alignment: .leading, spacing: min(6, height * 0.03)) {
                        Text(value.map(String.init) ?? "—").font(font(number, .bold)).foregroundStyle(waiting ? amber : ink)
                        Text(names[i]).font(font(label)).foregroundStyle(waiting ? amber : muted)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }.frame(width: width, height: height, alignment: .leading)
    }

    private var system: some View {
        let history = snapshot["metrics"] as? [[String: NSNumber]] ?? []
        let names = w < 175 && h < 120 ? Array(settings.metrics.prefix(1)) : settings.metrics
        let n = CGFloat(max(names.count, 1))
        let rows = w / n < 150 && h / n >= (w >= 240 ? 31 : 40)
        let layout = rows ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            ForEach(names, id: \.self) { name in
                metric(name, history, rows ? w : (w + 14) / n - 14, rows ? (h + 8) / n - 8 : h, rows)
            }
        }
    }

    private func metric(_ name: String, _ history: [[String: NSNumber]], _ width: CGFloat, _ height: CGFloat, _ row: Bool) -> some View {
        let samples = metricSamples(history, name).map(\.doubleValue)
        let (accent, format, limit): (Color, String, Double) = switch name {
        case "gpu": (lavender, "%.0f%%", 100)
        case "ram": (sky, "%.1f GiB", history.last?["ram_total"]?.doubleValue ?? 1)
        case "power": (amber, "%.1f W", max(25, ceil((samples.max() ?? 0) / 5) * 5))
        case "temp": (coral, "%.1f°C", 120)
        default: (seafoam, "%.0f%%", 100)
        }
        let color = tint ?? accent
        let title = name == "power" && width > 200 && !row ? "SYSTEM POWER" : name.uppercased()
        let value = samples.last.map { String(format: format, $0) } ?? "—"
        let horizontal = row && width >= 180
        let labelWidth = horizontal ? min(148, width * 0.5) : width
        let size = min(42, max(15, height * (horizontal ? 0.44 : 0.28)), labelWidth * 0.22)
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: 10))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: min(6, height * 0.04)))
        return layout {
            if horizontal && width >= 240 && height < 40 {
                HStack(spacing: 6) {
                    heading(title, color, 13)
                    Spacer(minLength: 0)
                    Text(value).font(font(min(21, height * 0.72), .bold))
                }.frame(width: min(178, width * 0.64))
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    if width > 100 {
                        heading(title, color, min(20, max(11, height * 0.25), width * 0.12))
                    } else {
                        Text(title).foregroundStyle(color).font(font(11))
                    }
                    Text(value).font(font(size, .bold))
                }.frame(width: labelWidth, alignment: .leading).layoutPriority(1)
            }
            if (horizontal || height >= 90) && !samples.isEmpty {
                sparkline(samples, max(limit, 1), color).frame(maxHeight: 100)
                if !row && height >= 135 && width > 125 {
                    HStack {
                        Text("↓ " + String(format: format, samples.min() ?? 0)).foregroundStyle(muted)
                        Spacer(minLength: 6)
                        Text("↑ " + String(format: format, samples.max() ?? 0)).foregroundStyle(color)
                    }.font(font(min(15, width * 0.09)))
                }
            }
        }.frame(width: width, height: height, alignment: .leading)
    }

    private func sparkline(_ samples: [Double], _ limit: Double, _ color: Color) -> some View {
        Canvas { context, size in
            let step = max(0, size.width - 8) / 29
            let baseline = max(0, size.height - 4)
            var line = Path()
            var point = CGPoint.zero
            for (i, value) in samples.enumerated() {
                let x = size.width - 4 - CGFloat(samples.count - 1 - i) * step
                point = CGPoint(x: x, y: baseline - max(0, baseline - 4) * min(1, value / limit))
                if i == 0 { line.move(to: point) } else { line.addLine(to: point) }
            }
            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
            context.fill(Path(ellipseIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)), with: .color(color))
            line.addLine(to: CGPoint(x: size.width - 4, y: baseline))
            line.addLine(to: CGPoint(x: size.width - 4 - CGFloat(samples.count - 1) * step, y: baseline))
            line.closeSubpath()
            context.fill(line, with: .linearGradient(Gradient(colors: [color.opacity(0.33), color.opacity(0.05)]),
                          startPoint: .zero, endPoint: CGPoint(x: 0, y: baseline)))
        }
    }

    @ViewBuilder private var news: some View {
        let items = snapshot[widget.rawValue] as? [[String: String]]
        if let items, !items.isEmpty {
            let size = min(24, max(14, w * 0.053))
            let rows = min(items.count, 5, max(1, Int(h / (size * 1.4 * scale))))
            let rowHeight = h / CGFloat(rows)
            let wrap = rowHeight > size * scale * 3
            VStack(spacing: 0) {
                ForEach(0..<rows, id: \.self) { row in
                    let item = items[(page * rows + row) % items.count]
                    let title = item["title"] ?? "—"
                    let source = widget == .news && w >= 255 ? item["source"] ?? "" : ""
                    let publisher = Text(source.isEmpty ? "" : "\u{00A0}[\(source)]")
                        .font(font(size * 0.77)).foregroundStyle(tint ?? seafoam)
                    Text("\(title)\(publisher)")
                        .font(font(size)).minimumScaleFactor(1)
                        .foregroundStyle(w < 255 ? tint ?? ink : ink)
                        .lineLimit(wrap ? 2 : 1).truncationMode(source.isEmpty ? .tail : .middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: min(wrap ? 86 : 54, rowHeight))
                }
            }
        } else {
            Text(items == nil ? "뉴스를 불러오는 중…" : "뉴스를 불러올 수 없습니다")
                .foregroundStyle(tint ?? muted).font(font(min(24, w * 0.065)))
        }
    }

    private var codex: some View {
        let values = snapshot["codex"] as? [Int: [String: Any]]
        let showReset = w >= 310 && h >= 84
        let stacked = w < 445 && h >= 160
        let size = min(26, max(11, h * 0.18), w * 0.07)
        return VStack(alignment: .leading, spacing: min(22, h * 0.08)) {
            if h >= 76 {
                HStack {
                    heading("CODEX", tint ?? seafoam, min(22, size))
                    if showReset && !stacked { Spacer(); Text("초기화").font(font(size * 0.75)).foregroundStyle(muted) }
                }
            }
            ForEach([300, 10080], id: \.self) { key in
                let item = values?[key]
                let used = (item?["used"] as? NSNumber)?.doubleValue
                let color = (used ?? 0) >= 80 ? amber : tint ?? seafoam
                let reset = (item?["reset"] as? Date).map(Self.reset.string) ?? "—"
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: min(14, w * 0.032)) {
                        Text(key == 300 ? "5H" : "7D").frame(width: size * 1.8, alignment: .leading)
                        Capsule().fill(muted.opacity(0.18)).frame(height: size * 0.46)
                            .overlay(alignment: .leading) {
                                GeometryReader { geo in
                                    Capsule().fill(color).frame(width: geo.size.width * (used ?? 0) / 100)
                                }
                            }
                        Text(used.map { String(format: "%.0f%%", $0) } ?? "—")
                            .foregroundStyle(color).frame(width: size * 3.1, alignment: .trailing)
                        if showReset && !stacked {
                            Text(reset).font(font(size * 0.82)).foregroundStyle(muted)
                                .frame(width: size * 5.6, alignment: .trailing)
                        }
                    }.font(font(size))
                    if stacked {
                        Text("초기화  " + reset).font(font(size * 0.65)).foregroundStyle(muted)
                    }
                }
            }
        }
    }
}
