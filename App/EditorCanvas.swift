import SwiftUI

private let grips: [UnitPoint] = [.topLeading, .top, .topTrailing, .leading, .trailing,
                                  .bottomLeading, .bottom, .bottomTrailing]

private func gripPoint(_ grip: UnitPoint, in frame: CGRect) -> CGPoint {
    CGPoint(x: frame.minX + frame.width * grip.x, y: frame.minY + frame.height * grip.y)
}

extension Tile {
    fileprivate func grip(at point: CGPoint, radius: CGFloat) -> UnitPoint? {
        guard !locked else { return nil }
        return grips.first {
            let p = gripPoint($0, in: frame)
            return abs(p.x - point.x) <= radius && abs(p.y - point.y) <= radius
        }
    }

    mutating func adjust(by delta: CGSize, grip: UnitPoint = .center, snap: Bool) {
        guard !locked else { return }
        func axis(_ start: Int, _ length: Int, _ shift: CGFloat, _ side: CGFloat,
                  _ minimum: Int, _ limit: Int) -> (Int, Int) {
            guard shift != 0, grip == .center || side != 0.5 else { return (start, length) }
            let end = start + length
            let edge = side == 1 ? end : start
            let step = snap ? 8 : 1
            let point = Int(((CGFloat(edge) + shift) / CGFloat(step)).rounded()) * step
            if grip == .center { return (min(limit - length, max(0, point)), length) }
            if side == 1 { return (start, min(limit, max(start + minimum, point)) - start) }
            let origin = min(end - minimum, max(0, point))
            return (origin, end - origin)
        }
        (x, width) = axis(x, width, delta.width, grip.x, 128, 800)
        (y, height) = axis(y, height, delta.height, grip.y, 40, 480)
    }
}

extension DashboardLayout {
    func tileIndex(at point: CGPoint) -> Int? {
        tiles.lastIndex { $0.frame.contains(point) }
    }

    fileprivate func divider(at point: CGPoint, radius: CGFloat) -> Int? {
        guard preset == .classic else { return nil }
        return (0...1).first { abs(CGFloat(tiles[$0 + 1].y) - point.y) <= radius }
    }

    mutating func drag(from start: CGPoint, to end: CGPoint, selection: Int, radius: CGFloat, snap: Bool) -> Int {
        let delta = CGSize(width: end.x - start.x, height: end.y - start.y)
        if preset == .custom, let grip = tiles[selection].grip(at: start, radius: radius) {
            tiles[selection].adjust(by: delta, grip: grip, snap: snap)
            return selection
        }
        if let i = divider(at: start, radius: radius) {
            if tiles[i].locked || tiles[i + 1].locked { return selection }
            moveDivider(i, to: tiles[i + 1].y + Int(delta.height.rounded()))
            return selection == i + 1 ? selection : i
        }
        guard let source = tileIndex(at: start) else { return selection }
        guard !tiles[source].locked else { return source }
        if preset == .custom {
            tiles[source].adjust(by: delta, snap: snap)
            return source
        }
        guard let target = tileIndex(at: end), source != target, !tiles[target].locked else { return source }
        var other = tiles[target]
        swap(&tiles[source].widgets, &other.widgets)
        swap(&tiles[source].accent, &other.accent)
        swap(&tiles[source].textScale, &other.textScale)
        tiles[target] = other
        return target
    }
}

struct EditorCanvas: View {
    @ObservedObject var studio: Studio
    @Binding var canvasFrame: CGRect
    @GestureState private var drag: DragGesture.Value?
    @FocusState private var focused: Bool
    private let tint = Color(red: 0.24, green: 0.77, blue: 1)

    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / 800, proxy.size.height / 480)
            if scale > 0 {
                canvas(scale: scale)
                    .frame(width: 800 * scale, height: 480 * scale)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("editor")) } action: { canvasFrame = $0 }
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
        }
    }

    private func canvas(scale: CGFloat) -> some View {
        func pixel(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x / scale, y: point.y / scale) }
        func proposal(_ value: DragGesture.Value) -> (DashboardLayout, Int) {
            var layout = studio.draft
            if max(abs(value.translation.width), abs(value.translation.height)) < 2 {
                return (layout, layout.tileIndex(at: pixel(value.startLocation)) ?? studio.selection)
            }
            let index = layout.drag(from: pixel(value.startLocation), to: pixel(value.location),
                                    selection: studio.selection, radius: 7 / scale, snap: studio.snap)
            return (layout, index)
        }
        let (layout, index) = drag.map(proposal) ?? (studio.draft, studio.selection)
        let selected = layout.tiles[index]
        let box = selected.frame.applying(CGAffineTransform(scaleX: scale, y: scale))
        return Color.black
            .overlay {
                if let image = studio.preview { Image(decorative: image, scale: 1).resizable() }
            }
            .overlay {
                ZStack {
                    Rectangle()
                        .fill(tint.opacity(layout == studio.draft ? 0 : 0.14))
                        .strokeBorder(tint, lineWidth: 1.5)
                        .frame(width: box.width, height: box.height)
                        .position(x: box.midX, y: box.midY)
                    if layout.preset == .custom && !selected.locked {
                        ForEach(grips.indices, id: \.self) { i in
                            Circle().fill(.white).strokeBorder(tint, lineWidth: 1.5)
                                .frame(width: 8, height: 8)
                                .position(gripPoint(grips[i], in: box))
                        }
                    }
                    if layout.preset == .classic {
                        ForEach(0...1, id: \.self) { i in
                            if !layout.tiles[i].locked && !layout.tiles[i + 1].locked {
                                Capsule().fill(tint).strokeBorder(.black.opacity(0.45), lineWidth: 1)
                                    .frame(width: 32, height: 5)
                                    .position(x: 400 * scale, y: CGFloat(layout.tiles[i + 1].y) * scale)
                            }
                        }
                    }
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onContinuousHover { phase in
                guard case .active(let point) = phase else { NSCursor.arrow.set(); return }
                let location = pixel(point)
                if let i = layout.divider(at: location, radius: 7 / scale),
                   !layout.tiles[i].locked && !layout.tiles[i + 1].locked {
                    NSCursor.resizeUpDown.set()
                } else if layout.preset == .custom, let grip = selected.grip(at: location, radius: 7 / scale) {
                    let cursor: NSCursor = grip.x == 0.5 ? .resizeUpDown : grip.y == 0.5 ? .resizeLeftRight : .crosshair
                    cursor.set()
                } else if let i = layout.tileIndex(at: location), !layout.tiles[i].locked {
                    (drag == nil ? NSCursor.openHand : NSCursor.closedHand).set()
                } else { NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .updating($drag) { value, state, _ in state = value }
                .onEnded { value in
                    focused = true
                    let (next, index) = proposal(value)
                    if next == studio.draft { studio.selection = index }
                    else { studio.edit(selecting: index) { $0 = next } }
                })
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { key in
                guard studio.draft.preset == .custom, !studio.tile.locked,
                      key.modifiers.intersection([.command, .control, .option]).isEmpty else { return .ignored }
                let step: CGFloat = key.modifiers.contains(.shift) ? 10 : 1
                let dx = key.key == .leftArrow ? -step : key.key == .rightArrow ? step : 0
                let dy = key.key == .upArrow ? -step : key.key == .downArrow ? step : 0
                studio.edit { $0.tiles[studio.selection].adjust(by: CGSize(width: dx, height: dy), snap: false) }
                return .handled
            }
            .onChange(of: studio.selection) { focused = true }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("대시보드 미리보기")
            .accessibilityValue("선택한 영역 \(index + 1), \(selected.widgets.map(\.title).joined(separator: ", "))")
    }
}
