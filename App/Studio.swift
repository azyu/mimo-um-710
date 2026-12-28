import SwiftUI

// All access to the libusb handle, including teardown, runs on the same queue.
private final class PanelOutput: @unchecked Sendable {
    private let panel = MIMOPanel()
    private let queue = DispatchQueue(label: "io.github.azyu.Mimo.usb", qos: .userInitiated)

    func send(_ pixels: Data, completion: @escaping @MainActor @Sendable (String?) -> Void) {
        queue.async { [self] in
            do {
                try panel.open()
                try panel.sendFrame(pixels)
                DispatchQueue.main.async { completion(nil) }
            } catch {
                let message = error.localizedDescription
                DispatchQueue.main.async { completion(message) }
            }
        }
    }

    func close() { queue.async { self.panel.close() } }
    func drain() { queue.sync {} }
}

@MainActor
final class Studio: ObservableObject {
    @Published private(set) var saved: DashboardLayout
    @Published private(set) var draft: DashboardLayout
    @Published var selection = 0
    @Published var snap = true
    @Published var issue: String?
    @Published private(set) var preview: CGImage?
    @Published private(set) var focusedOutput: CGImage?
    @Published private(set) var playback: Playback.State?
    @Published private(set) var live = false
    @Published private(set) var streaming = false
    @Published private(set) var connected = false
    @Published private(set) var usbError: String?

    private let storage: URL
    private var undoStack: [DashboardLayout] = []
    private var redoStack: [DashboardLayout] = []
    private var numberField: AnyKeyPath?
    private var outputTime = Playback()
    private var editingTime = Playback()
    private let outputRenderer = DashboardRenderer()
    private var draftRenderer: DashboardRenderer?
    private var timer: Timer?
    var editorVisible = false {
        didSet { if editorVisible { refresh() } }
    }
    private var displayActivity: NSObjectProtocol?
    private let output = PanelOutput()
    private var previewWasLive = false
    private var busy = false
    private var generation = 0
    private var retryAt = Date.distantPast

    var dirty: Bool { draft != saved }
    var pendingSources: Bool { live && dirty && !(saved.collectors as NSDictionary).isEqual(to: draft.collectors) }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var tile: Tile { draft.tiles[selection] }
    var status: String {
        if !streaming { return live ? "실시간 미리보기" : "예시 데이터" }
        if connected { return "출력 중" }
        return usbError == nil ? "연결 중" : "재연결 대기"
    }

    init(storage: URL = URL.applicationSupportDirectory.appending(path: "Mimo/layout.json")) {
        self.storage = storage
        var layout = DashboardLayout.initial
        var failure: String?
        if FileManager.default.fileExists(atPath: storage.path) {
            do { layout = try Self.read(storage) }
            catch { failure = "저장된 설정을 열 수 없어 기본 배치를 표시합니다.\n\(error.localizedDescription)" }
        }
        draft = layout
        saved = layout
        issue = failure
        refresh()
    }

    private static func read(_ url: URL) throws -> DashboardLayout {
        guard url.isFileURL, let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= DashboardLayout.maxFileSize else { throw LayoutError("1MB 이하의 JSON 파일을 선택하세요.") }
        return try DashboardLayout(data: Data(contentsOf: url))
    }

    func begin() {
        let clock = Timer(timeInterval: 1, target: self, selector: #selector(timerFired(_:)), userInfo: nil, repeats: true)
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    func finish() {
        timer?.invalidate()
        timer = nil
        stopOutput()
        stopDashboard()
        output.drain()
    }

    func endNumberEdit() { numberField = nil }

    func edit(selecting index: Int? = nil, field: AnyKeyPath? = nil, _ change: (inout DashboardLayout) -> Void) {
        var next = draft
        change(&next)
        guard next != draft else { return }
        if field == nil || numberField != field {
            undoStack.append(draft)
            if undoStack.count > 60 { undoStack.removeFirst() }
        }
        numberField = field
        redoStack.removeAll()
        install(next, selecting: index)
    }

    private func install(_ next: DashboardLayout, selecting index: Int? = nil) {
        selection = min(max(0, index ?? selection), next.tiles.count - 1)
        draft = next
        editingTime = Playback()
        refresh()
    }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        endNumberEdit()
        redoStack.append(draft)
        install(previous)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        endNumberEdit()
        undoStack.append(draft)
        install(next)
    }

    func drop(_ widget: Widget, at point: CGPoint, in canvas: CGRect) {
        guard canvas.contains(point) else { return }
        var pixel = CGPoint(x: (point.x - canvas.minX) * 800 / canvas.width,
                            y: (point.y - canvas.minY) * 480 / canvas.height)
        if draft.preset == .custom {
            if snap { pixel = CGPoint(x: (pixel.x / 8).rounded() * 8, y: (pixel.y / 8).rounded() * 8) }
            add(widget, at: pixel)
        } else if let index = draft.tileIndex(at: pixel) {
            place(widget, at: index)
        }
    }

    private func place(_ widget: Widget, at index: Int) {
        guard draft.tiles.indices.contains(index), !draft.tiles[index].locked else { return }
        selection = index
        edit { $0.tiles[index].widgets = [widget] }
    }

    func add(_ widget: Widget, at point: CGPoint? = nil) {
        guard draft.preset == .custom else { place(widget, at: selection); return }
        guard draft.tiles.count < DashboardLayout.maxTiles else {
            issue = "한 화면에는 영역을 최대 \(DashboardLayout.maxTiles)개까지 추가할 수 있습니다."
            return
        }
        let offset = (draft.tiles.count % 5) * 16
        let x = point.map { Int($0.x) - 192 } ?? 176 + offset
        let y = point.map { Int($0.y) - 96 } ?? 112 + offset
        let tile = Tile(x: min(416, max(0, x)), y: min(288, max(0, y)), width: 384, height: 192, widgets: [widget])
        edit(selecting: draft.tiles.count) { $0.tiles.append(tile) }
    }

    func remove() {
        guard draft.preset == .custom, draft.tiles.count > 1, !tile.locked else { return }
        edit { $0.tiles.remove(at: selection) }
    }

    func load(_ url: URL) {
        do {
            let layout = try Self.read(url)
            edit(selecting: 0) { $0 = layout }
        } catch { issue = error.localizedDescription }
    }

    func export(_ url: URL, forCLI: Bool = false) {
        do { try draft.data(forCLI: forCLI).write(to: url, options: .atomic) }
        catch { issue = error.localizedDescription }
    }

    @discardableResult func apply() -> Bool {
        do {
            let data = try draft.data()
            let files = FileManager.default
            let folder = storage.deletingLastPathComponent()
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            if files.fileExists(atPath: storage.path) {
                if (try? Self.read(storage)) != nil {
                    try Data(contentsOf: storage).write(to: folder.appending(path: "previous.json"), options: .atomic)
                } else {
                    try files.copyItem(at: storage, to: folder.appending(path: "unreadable-\(UUID().uuidString).json"))
                }
            }
            try data.write(to: storage, options: .atomic)
            let restart = pendingSources
            saved = draft
            endNumberEdit()
            outputTime = Playback()
            if restart { startDashboard(saved.collectors) }
            tick()
            return true
        } catch {
            issue = error.localizedDescription
            return false
        }
    }

    func setLive(_ enabled: Bool) {
        guard live != enabled, !streaming || enabled else { return }
        live = enabled
        if enabled { startDashboard(saved.collectors) } else { stopDashboard() }
        outputTime = Playback()
        refresh()
    }

    func startOutput() {
        guard !streaming, !dirty || apply() else { return }
        previewWasLive = live
        setLive(true)
        streaming = true
        displayActivity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                                reason: "Refresh the USB dashboard")
        retryAt = .distantPast
        tick()
    }

    func stopOutput() {
        guard streaming else { return }
        streaming = false
        if let displayActivity { ProcessInfo.processInfo.endActivity(displayActivity) }
        displayActivity = nil
        disconnect()
        if !previewWasLive { setLive(false) }
    }

    private func disconnect() {
        generation += 1
        connected = false
        focusedOutput = nil
        usbError = nil
        output.close()
    }

    func reconnect() {
        guard streaming else { return }
        disconnect()
        retryAt = .distantPast
        tick()
    }

    @objc private func timerFired(_ timer: Timer) {
        if streaming || editorVisible { tick() }
    }

    func tick() { refresh(send: streaming) }

    private func refresh(send: Bool = false) {
        let now = Date()
        let snapshot = live ? dashboardSnapshot() : DashboardScreen.sample
        let outputLayout = saved.outputLayout(snapshot: snapshot)
        let state = outputTime.state(for: outputLayout, snapshot: snapshot)
        let canSend = send && live && !busy && now >= retryAt
        let needsPreview = editorVisible || !send
        let separatePreview = dirty || outputLayout != saved
        var frame: CGImage?
        if canSend || (needsPreview && !separatePreview) {
            frame = outputRenderer.render(DashboardScreen(layout: outputLayout, state: state, snapshot: snapshot, date: now))
        }
        if separatePreview {
            let data = pendingSources ? DashboardScreen.sample : snapshot
            let edited = editingTime.state(for: draft, snapshot: data)
            if needsPreview {
                playback = edited
                if draftRenderer == nil { draftRenderer = DashboardRenderer() }
                preview = draftRenderer?.render(DashboardScreen(layout: draft, state: edited, snapshot: data, date: now))
            }
        } else if needsPreview {
            draftRenderer = nil
            playback = state
            preview = frame
        }
        guard canSend else { return }
        guard let frame, let pixels = outputRenderer.rgba() else {
            usbError = "화면을 렌더링할 수 없습니다."
            connected = false
            return
        }
        busy = true
        let epoch = generation
        output.send(pixels) { [weak self] error in
            guard let self else { return }
            self.busy = false
            guard epoch == self.generation else { return }
            let connected = error == nil
            if self.connected != connected { self.connected = connected }
            if self.usbError != error { self.usbError = error }
            let focused = self.editorVisible && connected && state.priority && outputLayout.focusOnWait ? frame : nil
            if self.focusedOutput !== focused { self.focusedOutput = focused }
            if error != nil { self.retryAt = Date().addingTimeInterval(4) }
        }
    }
}
