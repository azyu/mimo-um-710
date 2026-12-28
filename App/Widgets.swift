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
    private var inset: CGFloat { min(15, CGFloat(tile.height) * 0.08) }
    private var w: CGFloat { CGFloat(tile.width) - 2 * side }
    private var h: CGFloat { CGFloat(tile.height) - 2 * inset }
    private var scale: CGFloat { CGFloat(tile.textScale) / 100 }
    private var tint: Color? { tile.accent.color }

    var body: some View {
        Group {
            switch widget {
            case .clock: clock
            case .agents: agents
            case .system: system
            case .news: news
            case .codex: codex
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
        let items = snapshot["news"] as? [[String: String]]
        if let items, !items.isEmpty {
            let size = min(24, max(14, w * 0.053))
            let rows = min(items.count, 5, max(1, Int(h / (size * 1.4 * scale))))
            let rowHeight = h / CGFloat(rows)
            let wrap = rowHeight > size * scale * 3
            VStack(spacing: 0) {
                ForEach(0..<rows, id: \.self) { row in
                    let item = items[(page * rows + row) % items.count]
                    HStack(spacing: 8) {
                        Text(item["title"] ?? "—").font(font(size)).minimumScaleFactor(1)
                            .foregroundStyle(w < 255 ? tint ?? ink : ink)
                            .lineLimit(wrap ? 2 : 1).frame(maxWidth: .infinity, alignment: .leading)
                        if let source = item["source"], !source.isEmpty, w >= 255 {
                            Text(source).font(font(size * 0.77)).foregroundStyle(tint ?? seafoam)
                                .frame(maxWidth: min(160, w * 0.23), alignment: .trailing)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }.frame(height: min(wrap ? 86 : 54, rowHeight))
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
