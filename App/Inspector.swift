import SwiftUI

struct Inspector: View {
    @ObservedObject var studio: Studio
    @State private var showWaiting = false

    private var tile: Tile { studio.tile }
    private var custom: Bool { studio.draft.preset == .custom }
    private var index: Int { studio.selection }

    private func change(_ edit: (inout Tile) -> Void) {
        studio.edit { edit(&$0.tiles[index]) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("영역 \(index + 1)").font(.headline)
                    Spacer()
                    Text("\(tile.width) × \(tile.height) px").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    if custom {
                        Button(tile.locked ? "잠금 해제" : "위치 잠금", systemImage: tile.locked ? "lock.fill" : "lock.open") {
                            change { $0.locked.toggle() }
                        }.labelStyle(.iconOnly).buttonStyle(.borderless).help(tile.locked ? "잠금 해제" : "영역 잠금")
                    }
                }
                Group {
                    geometry
                    Divider()
                    rotation
                    Divider()
                    appearance
                    if custom { layers }
                }.disabled(tile.locked)
                Divider()
                Text("화면 전환").font(.headline)
                NumberControl(title: "공통 간격", value: Binding(get: { studio.draft.settings.rotate }, set: { value in
                    studio.edit(field: \Settings.rotate) { $0.settings.rotate = value }
                }), range: 1...86400, unit: "초")
                Toggle("대기 작업 우선 표시", isOn: Binding(get: { studio.draft.prioritizeWaiting }, set: { enabled in
                    studio.edit { $0.prioritizeWaiting = enabled }
                }))
                if studio.draft.prioritizeWaiting {
                    Toggle("대기 시 집중 배치로 전환", isOn: Binding(get: { studio.draft.focusOnWait }, set: { enabled in
                        studio.edit { $0.focusOnWait = enabled }
                    }))
                    if studio.draft.tiles.contains(where: { $0.widgets.contains(.agents) }) {
                        Text(studio.draft.focusOnWait
                             ? "Orca에 대기 또는 차단된 작업이 있으면 패널에 에이전트를 크게 표시합니다. 대기가 끝나면 원래 배치로 돌아갑니다."
                             : "Orca에 대기 또는 차단된 작업이 있으면 해당 영역에 에이전트 위젯을 고정합니다.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Button("대기 화면 미리보기") { showWaiting = true }
                            .buttonStyle(.link)
                            .popover(isPresented: $showWaiting) {
                                VStack(alignment: .leading) {
                                    Text("예시 데이터 · 대기 2건").font(.headline)
                                    if let image = DashboardScreen.waitingPreview(for: studio.draft).render() {
                                        Image(decorative: image, scale: 1).resizable().frame(width: 480, height: 288)
                                    }
                                }.padding()
                            }
                    } else {
                        Text("이 기능을 사용하려면 에이전트 위젯을 추가하세요.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(17)
        }
        .onSubmit { studio.endNumberEdit() }
        .onChange(of: index) { studio.endNumberEdit() }
    }

    @ViewBuilder private var geometry: some View {
        if custom {
            coordinate("가로 위치", \.x, 0...(800 - tile.width))
            coordinate("세로 위치", \.y, 0...(480 - tile.height))
            coordinate("너비", \.width, 128...(800 - tile.x))
            coordinate("높이", \.height, 40...(480 - tile.y))
        } else if studio.draft.preset == .classic {
            let adjacent = index == 2 ? 1 : index + 1
            let maximum = tile.height + studio.draft.tiles[adjacent].height - 40
            NumberControl(title: "높이", value: Binding(get: { tile.height }, set: { height in
                studio.edit(field: \Tile.height) { layout in
                    if index == 2 { layout.moveDivider(1, to: 480 - height) }
                    else { layout.moveDivider(index, to: tile.y + height) }
                }
            }), range: 40...maximum, unit: "px")
        } else {
            Button("자유 배치로 크기 변경") { studio.edit { $0.choose(.custom) } }.buttonStyle(.link)
        }
    }

    private func coordinate(_ label: String, _ key: WritableKeyPath<Tile, Int>, _ range: ClosedRange<Int>) -> some View {
        NumberControl(title: label, value: Binding(get: { tile[keyPath: key] }, set: { number in
            studio.edit(field: key) { $0.tiles[index][keyPath: key] = number }
        }), range: range, unit: "px")
    }

    private var rotation: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("표시 순서").font(.headline)
                Spacer()
                Menu {
                    ForEach(Widget.allCases.filter { !tile.widgets.contains($0) }, id: \.self) { widget in
                        Button(widget.title, systemImage: widget.symbol) { change { $0.widgets.append(widget) } }
                    }
                } label: { Label("추가", systemImage: "plus") }
                .menuStyle(.borderlessButton).fixedSize()
                .disabled(tile.widgets.count == Widget.allCases.count)
            }
            ForEach(tile.widgets, id: \.self) { widget in
                HStack(spacing: 7) {
                    Image(systemName: widget.symbol).foregroundStyle(.secondary).frame(width: 18)
                    Text(widget.title).lineLimit(1)
                    Spacer()
                    if tile.widgets.count > 1 {
                        Button("앞으로", systemImage: "chevron.up") { shift(widget, -1) }
                            .disabled(widget == tile.widgets.first).help("앞 순서로 이동")
                        Button("뒤로", systemImage: "chevron.down") { shift(widget, 1) }
                            .disabled(widget == tile.widgets.last).help("다음 순서로 이동")
                        Button("삭제", systemImage: "minus.circle") { change { $0.widgets.removeAll { $0 == widget } } }
                            .help("순환 목록에서 제거")
                    }
                }.buttonStyle(.borderless).labelStyle(.iconOnly)
            }
            if tile.widgets.count == 1 {
                Text("위젯을 추가하면 순서대로 표시합니다.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func shift(_ widget: Widget, _ step: Int) {
        guard let i = tile.widgets.firstIndex(of: widget), tile.widgets.indices.contains(i + step) else { return }
        change { $0.widgets.swapAt(i, i + step) }
    }

    private var appearance: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("강조색").font(.headline)
            HStack(spacing: 8) {
                ForEach(Accent.allCases, id: \.self) { accent in
                    Button { change { $0.accent = accent } } label: {
                        ZStack {
                            Circle().fill(accent.color ?? .clear)
                            if accent == .auto { Image(systemName: "circle.lefthalf.filled") }
                            Circle().strokeBorder(.primary.opacity(0.18))
                        }
                        .frame(width: 20, height: 20)
                        .padding(2)
                        .overlay(Circle().stroke(accent == tile.accent ? Color.accentColor : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain).help(accent.title).accessibilityLabel(accent.title)
                    .accessibilityAddTraits(accent == tile.accent ? .isSelected : [])
                }
            }
            NumberControl(title: "글자 크기", value: Binding(get: { tile.textScale }, set: { size in
                studio.edit(field: \Tile.textScale) { $0.tiles[index].textScale = size }
            }), range: 80...125, unit: "%")
        }
    }

    private var layers: some View {
        HStack {
            Button("앞으로", systemImage: "square.2.layers.3d.top.filled") { reorder(1) }
                .disabled(index == studio.draft.tiles.count - 1).help("앞으로 한 칸")
            Button("뒤로", systemImage: "square.2.layers.3d.bottom.filled") { reorder(-1) }
                .disabled(index == 0).help("뒤로 한 칸")
            Spacer()
            Button("영역 삭제", systemImage: "trash", role: .destructive) { studio.remove() }
                .disabled(studio.draft.tiles.count == 1).help("영역 삭제")
        }.labelStyle(.iconOnly)
    }

    private func reorder(_ step: Int) {
        let old = index
        studio.edit(selecting: old + step) { $0.tiles.swapAt(old, old + step) }
    }
}

struct NumberControl: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let unit: String

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            Spacer()
            TextField(title, value: Binding(get: { value }, set: { value = min(range.upperBound, max(range.lowerBound, $0)) }),
                      format: .number.grouping(.never))
                .labelsHidden().multilineTextAlignment(.trailing).frame(width: 57)
            Text(unit).font(.caption).foregroundStyle(.secondary).frame(width: 16)
            Stepper(title, value: $value, in: range).labelsHidden()
        }
    }
}

struct SourceSettings: View {
    @State var settings: Settings
    let widgets: Set<Widget>
    let update: (Settings) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    @StateObject var permissions = PermissionManager()

    private func refreshPermissions() {
        permissions.refresh(widgets: widgets, showEvents: settings.showEvents)
    }

    private func musicAppChanged(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if app?.bundleIdentifier == "com.apple.Music" { refreshPermissions() }
    }

    private func permissionRow(_ permission: WidgetPermission) -> some View {
        let music = permission == .music
        let title = music ? "음악 앱 자동화" : "캘린더 전체 접근"
        let path = music ? "자동화 → Mimo → 음악" : "캘린더 → Mimo"
        let status = permissions.status(for: permission)
        let showRequest = status == .needsRequest || permissions.requesting == permission
        let showSettings = status == .denied || status == .allowed || status == .unavailable
        let (text, symbol, color): (String, String, Color) = switch status {
        case .unused:
            (music ? "사용 안 함 · ‘지금 재생 중’ 위젯 없음" :
                widgets.contains(.calendar) ? "사용 안 함 · 일정 표시 꺼짐" : "사용 안 함 · 캘린더 위젯 없음",
             "minus.circle", .secondary)
        case .checking: ("확인 중…", "clock", .secondary)
        case .needsRequest: ("허용 필요", "questionmark.circle", .orange)
        case .allowed: ("허용됨", "checkmark.circle.fill", .green)
        case .denied: ("거부됨", "xmark.circle.fill", .red)
        case .restricted: ("시스템에서 제한됨", "lock.fill", .secondary)
        case .musicClosed: ("음악 앱을 실행하면 권한을 확인합니다.", "play.circle", .secondary)
        case .unavailable: ("권한 확인 불가", "exclamationmark.triangle.fill", .orange)
        }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: music ? "music.note" : "calendar")
                    .font(.title3).frame(width: 20).foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).fontWeight(.medium)
                    HStack(spacing: 4) {
                        Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
                        Text(permissions.requesting == permission ? "요청 중…" : text).foregroundStyle(.secondary)
                    }.font(.callout)
                }.accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                if showRequest {
                    Button("권한 요청") { permissions.request(permission) }
                        .accessibilityLabel("\(title) 권한 요청")
                } else if showSettings {
                    Button("시스템 설정 열기") {
                        error = permissions.openSettings(permission) ? nil :
                            "시스템 설정을 열 수 없습니다. 개인정보 보호 및 보안 → \(path)에서 직접 확인하세요."
                    }.accessibilityLabel("\(title) 시스템 설정 열기")
                }
            }
            if showSettings {
                Text("개인정보 보호 및 보안 → \(path)").font(.caption).foregroundStyle(.secondary)
            } else if music && showRequest {
                Text("음악 앱에서 현재 곡 정보와 앨범 커버를 읽습니다.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("데이터 설정").font(.title2.bold())
            Form {
                Section("권한 관리") {
                    permissionRow(.music)
                    permissionRow(.calendar)
                    Toggle("다가오는 일정 표시", isOn: $settings.showEvents)
                    Text("캘린더 위젯에 일정 제목과 시간을 표시합니다. Mimo는 일정을 변경하지 않습니다.")
                        .font(.caption).foregroundStyle(.secondary)
                }.disabled(permissions.requesting != nil)
                Section("날씨") {
                    TextField("지역 이름", text: $settings.weather.location)
                    TextField("위도", value: $settings.weather.latitude, format: .number.precision(.fractionLength(0...6)))
                    TextField("경도", value: $settings.weather.longitude, format: .number.precision(.fractionLength(0...6)))
                    Text("실시간 날씨를 켜면 10분마다 좌표를 Open-Meteo에 보냅니다.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("시스템") {
                    HStack {
                        ForEach(systemMetricNames(), id: \.self) { metric in
                            Toggle(metric.uppercased(), isOn: Binding(get: { settings.metrics.contains(metric) }, set: { enabled in
                                if enabled { settings.metrics.append(metric) }
                                else { settings.metrics.removeAll { $0 == metric } }
                            })).disabled(settings.metrics == [metric])
                        }
                    }.toggleStyle(.checkbox)
                    Text("GPU는 클럭을 반영한 사용률입니다. TEMP는 CPU 평균 온도입니다.")
                        .font(.caption).foregroundStyle(.secondary)
                    NumberControl(title: "측정 간격", value: $settings.interval, range: 1...60, unit: "초")
                }
                Section("Google 뉴스 · GeekNews") {
                    Picker("Google 뉴스 분야", selection: $settings.category) {
                        ForEach(["top", "nation", "world", "business", "technology", "science", "sports"], id: \.self) {
                            Text($0.capitalized).tag($0)
                        }
                    }
                    NumberControl(title: "기사 수", value: $settings.limit, range: 1...100, unit: "개")
                    NumberControl(title: "새로고침", value: $settings.refresh, range: 60...86400, unit: "초")
                    NumberControl(title: "페이지 전환", value: $settings.articleSeconds, range: 1...86400, unit: "초")
                }
            }.formStyle(.grouped)
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Spacer()
                Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("완료") {
                    guard !settings.location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          (-90...90).contains(settings.weather.latitude),
                          (-180...180).contains(settings.weather.longitude) else {
                        error = "지역 이름을 입력하세요. 위도는 −90~90, 경도는 −180~180 사이여야 합니다."
                        return
                    }
                    var layout = DashboardLayout.initial
                    layout.settings = settings
                    do {
                        _ = try layout.data()
                        update(settings)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 450, height: 590)
        .onChange(of: settings.showEvents, initial: true) { refreshPermissions() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification),
                   perform: musicAppChanged)
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification),
                   perform: musicAppChanged)
    }
}
