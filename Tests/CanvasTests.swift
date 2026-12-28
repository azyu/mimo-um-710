import SwiftUI

func checkCanvas() {
    var layout = DashboardLayout.initial
    func drag(_ a: CGPoint, _ b: CGPoint, _ selection: Int = 0, snap: Bool = true) -> Int {
        layout.drag(from: a, to: b, selection: selection, radius: 7, snap: snap)
    }
    _ = drag(CGPoint(x: 300, y: 82), CGPoint(x: 300, y: 102))
    precondition(layout.tiles.map(\.height) == [100, 180, 200])
    _ = drag(CGPoint(x: 200, y: 280), CGPoint(x: 200, y: 630))
    precondition(layout.tiles.map(\.height) == [100, 340, 40])
    layout.tiles[1].locked = true
    _ = drag(CGPoint(x: 100, y: 100), .zero)
    precondition(layout.tiles[0].height == 100)
    _ = drag(CGPoint(x: 100, y: 50), CGPoint(x: 100, y: 210))
    precondition(layout.tiles[0].widgets == [.clock])
    layout.choose(.grid)
    precondition(drag(CGPoint(x: 30, y: 50), CGPoint(x: 402, y: 299)) == 3)
    precondition(layout.tiles[0].widgets == [.codex] && layout.tiles[3].widgets == [.clock])
    precondition(layout.tiles.map(\.frame) == DashboardLayout.frames(.grid))
    layout.choose(.focus)
    layout.tiles[0].accent = .orange
    layout.tiles[0].widgets = [.agents, .news]
    precondition(drag(CGPoint(x: 300, y: 120), CGPoint(x: 650, y: 330)) == 2)
    precondition(layout.tiles.map(\.frame) == DashboardLayout.frames(.focus))
    precondition(layout.tiles[2].widgets == [.agents, .news] && layout.tiles[2].accent == .orange)
    layout.choose(.custom)
    _ = drag(CGPoint(x: 150, y: 120), CGPoint(x: 171, y: 240))
    precondition(layout.tiles[0].x == 24 && layout.tiles[0].y == 0)
    precondition(layout.tileIndex(at: CGPoint(x: 410, y: 100)) == 1)
    _ = drag(CGPoint(x: 24, y: 0), CGPoint(x: 380, y: 478))
    precondition(layout.tiles[0].frame == CGRect(x: 296, y: 440, width: 128, height: 40))
    _ = drag(CGPoint(x: 424, y: 480), CGPoint(x: 1200, y: 800))
    precondition(layout.tiles[0].frame == CGRect(x: 296, y: 440, width: 504, height: 40))
    var tile = Tile(x: 200, y: 100, width: 288, height: 120, widgets: [.system])
    tile.adjust(by: CGSize(width: -1, height: 10), snap: false)
    precondition(tile.x == 199 && tile.y == 110)
    tile.adjust(by: CGSize(width: 81, height: -99), grip: .trailing, snap: true)
    precondition(tile.frame == CGRect(x: 199, y: 110, width: 369, height: 120))
    tile.locked = true
    let original = tile
    tile.adjust(by: CGSize(width: -77, height: -23), grip: .top, snap: true)
    precondition(tile == original)
    for grip in [UnitPoint.topLeading, .top, .topTrailing, .leading, .trailing, .bottomLeading, .bottom, .bottomTrailing] {
        for offset: CGFloat in [-1000, 1000] {
            var resized = original
            resized.locked = false
            resized.adjust(by: CGSize(width: offset, height: offset), grip: grip, snap: true)
            precondition(resized.isValid && resized.frame != original.frame)
            if grip.x != 1 { precondition(resized.frame.maxX == original.frame.maxX) }
            if grip.x != 0 { precondition(resized.x == original.x) }
            if grip.y != 1 { precondition(resized.frame.maxY == original.frame.maxY) }
            if grip.y != 0 { precondition(resized.y == original.y) }
        }
    }
}
