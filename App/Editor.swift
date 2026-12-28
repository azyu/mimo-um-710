import SwiftUI
import UniformTypeIdentifiers

struct Editor: View {
    @ObservedObject var studio: Studio
    @State private var showSettings = false
    @State private var showFocus = false
    @State private var canvasFrame = CGRect.zero

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                Sidebar(studio: studio, showSettings: $showSettings, canvas: canvasFrame).frame(width: 190).zIndex(1)
                Divider()
                workspace
                Divider()
                Inspector(studio: studio).frame(width: 247)
            }
            .coordinateSpace(.named("editor"))
        }
        .frame(minWidth: 1020, minHeight: 624)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { studio.editorVisible = true }
        .onDisappear { studio.editorVisible = false }
        .sheet(isPresented: $showSettings) {
            SourceSettings(settings: studio.draft.settings, widgets: studio.draft.enabledWidgets) { settings in
                studio.edit { $0.settings = settings }
            }
        }
        .alert("Mimo", isPresented: Binding(get: { studio.issue != nil }, set: { if !$0 { studio.issue = nil } })) {
            Button("확인") { studio.issue = nil }
        } message: { Text(studio.issue ?? "") }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "display").font(.title2).foregroundStyle(.tint)
            Text("MIMO").font(.headline).tracking(1.5)
            Text("UM-710").foregroundStyle(.secondary)
            Divider().frame(height: 19).padding(.horizontal, 4)
            Group {
                Button("실행 취소", systemImage: "arrow.uturn.backward") { studio.undo() }
                    .keyboardShortcut("z").disabled(!studio.canUndo).help("실행 취소  ⌘Z")
                Button("다시 실행", systemImage: "arrow.uturn.forward") { studio.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!studio.canRedo).help("다시 실행  ⇧⌘Z")
                Button("불러오기", systemImage: "folder") { openLayout() }
                    .keyboardShortcut("o").help("JSON 불러오기  ⌘O")
                Menu {
                    Button("레이아웃 내보내기…") { exportLayout() }
                    Button("CLI용 3단 설정 내보내기…") { exportLayout(forCLI: true) }
                        .disabled(studio.draft.preset != .classic)
                } label: { Label("내보내기", systemImage: "square.and.arrow.up") }
                .menuStyle(.borderlessButton).fixedSize().help("JSON 내보내기")
            }
            .buttonStyle(.borderless)
            .labelStyle(.iconOnly)
            Spacer()
            if studio.dirty {
                Text("편집 중").font(.callout).foregroundStyle(.secondary)
                Button("되돌리기") { studio.edit { $0 = studio.saved } }.buttonStyle(.borderless)
            }
            Button("적용") { studio.apply() }
                .keyboardShortcut("s").disabled(!studio.dirty).help("저장하고 현재 출력에 적용  ⌘S")
            Button {
                if studio.streaming { studio.stopOutput() } else { studio.startOutput() }
            } label: {
                Label(studio.streaming ? "출력 중지" : studio.dirty ? "적용 후 출력" : "출력 시작",
                      systemImage: studio.streaming ? "stop.fill" : "play.fill")
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 20).frame(height: 52)
    }

    private var workspace: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Picker("레이아웃", selection: Binding(get: { studio.draft.preset }, set: { choice in
                    studio.edit(selecting: 0) { $0.choose(choice) }
                })) {
                    ForEach(Preset.allCases, id: \.self) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .labelsHidden().pickerStyle(.segmented).frame(maxWidth: 330)
                Spacer()
                if studio.draft.preset == .custom {
                    Toggle("8 px 맞춤", isOn: $studio.snap).toggleStyle(.checkbox)
                }
                Text("800 × 480").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            EditorCanvas(studio: studio, canvasFrame: $canvasFrame)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Circle().fill(studio.connected ? .green : studio.usbError != nil ? .orange : .secondary)
                    .frame(width: 8, height: 8)
                Text(studio.status).fontWeight(.medium)
                if studio.pendingSources {
                    Text("편집 화면은 예시 데이터 · 적용 후 수집").foregroundStyle(.secondary)
                } else if let focused = studio.focusedOutput {
                    Button("집중 화면 보기") { showFocus = true }
                        .buttonStyle(.link)
                        .popover(isPresented: $showFocus) {
                            Image(decorative: focused, scale: 1).resizable().frame(width: 480, height: 288)
                                .accessibilityLabel("패널에 출력 중인 집중 화면")
                        }
                } else if studio.connected && studio.dirty {
                    Text("저장된 배치 출력 중").foregroundStyle(.secondary)
                } else if studio.playback?.priority == true {
                    Text("대기 작업 우선 표시").foregroundStyle(.orange)
                } else if studio.draft.tiles.contains(where: { $0.widgets.count > 1 }) {
                    Text("\(studio.playback?.remaining ?? 0)초 뒤 전환").foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("실시간 데이터", isOn: Binding(get: { studio.live }, set: studio.setLive))
                    .toggleStyle(.switch).controlSize(.small).disabled(studio.streaming)
                    .help("적용된 설정의 데이터 수집을 시작하거나 예시 데이터로 돌아갑니다.")
            }.font(.callout)
            if let error = studio.usbError {
                HStack {
                    Text(error).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Spacer()
                    Button("다시 연결") { studio.reconnect() }
                }
            }
        }
        .padding(22)
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private func openLayout() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url { studio.load(url) }
    }

    private func exportLayout(forCLI: Bool = false) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = forCLI ? "config.json" : "Mimo.json"
        if forCLI { panel.message = "CLI용 파일에는 색상, 글자 크기, 대기 우선 설정이 포함되지 않습니다." }
        if panel.runModal() == .OK, let url = panel.url { studio.export(url, forCLI: forCLI) }
    }
}

private struct Sidebar: View {
    @ObservedObject var studio: Studio
    @Binding var showSettings: Bool
    let canvas: CGRect
    @State private var hover: Widget?
    @GestureState private var drag: (widget: Widget, point: CGPoint)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("위젯").font(.headline).padding(.horizontal, 8)
            VStack(spacing: 2) {
                ForEach(Widget.allCases, id: \.self) { widget in
                    Button { studio.add(widget) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: widget.symbol)
                                .font(.system(size: 15, weight: .medium))
                                .frame(width: 24, height: 24)
                                .background(.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                                .foregroundStyle(.tint)
                            Text(widget.title)
                            Spacer()
                            Image(systemName: studio.draft.preset == .custom ? "plus" : "arrow.right")
                                .font(.caption).foregroundStyle(.secondary).opacity(hover == widget ? 1 : 0)
                        }
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Color.primary.opacity(hover == widget ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hover = $0 ? widget : nil }
                    .highPriorityGesture(DragGesture(minimumDistance: 5, coordinateSpace: .named("editor"))
                        .updating($drag) { value, state, _ in state = (widget, value.location) }
                        .onEnded { studio.drop(widget, at: $0.location, in: canvas) })
                    .help(studio.draft.preset == .custom ? "새 영역으로 추가" : "선택한 영역의 위젯 교체")
                }
            }
            Text(studio.draft.preset == .custom ? "클릭하거나 화면에 끌어 놓아 영역을 추가하세요." : "화면에 끌어 놓거나 클릭해 선택한 영역을 교체하세요.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
            Divider()
            Text("영역").font(.headline).padding(.horizontal, 8)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(studio.draft.tiles.indices, id: \.self) { i in
                        let tile = studio.draft.tiles[i]
                        let selected = studio.selection == i
                        Button { studio.selection = i } label: {
                            HStack(spacing: 8) {
                                Text("\(i + 1)").monospacedDigit().frame(width: 18)
                                Text(tile.widgets[0].title).lineLimit(1)
                                Spacer()
                                if tile.widgets.count > 1 { Image(systemName: "repeat") }
                                if tile.locked { Image(systemName: "lock.fill") }
                            }
                            .padding(8)
                            .background(selected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .foregroundStyle(selected ? Color.white : .primary)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            Divider()
            Button { showSettings = true } label: {
                Label("데이터 설정…", systemImage: "slider.horizontal.3")
            }.buttonStyle(.borderless).padding(.horizontal, 8)
        }
        .padding(.vertical, 12).padding(.horizontal, 11)
        .overlay(alignment: .topLeading) {
            if let drag {
                Label(drag.widget.title, systemImage: drag.widget.symbol)
                    .padding(9).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(canvas.contains(drag.point) ? Color.accentColor : .primary)
                    .fixedSize().position(drag.point).allowsHitTesting(false)
            }
        }
    }
}
