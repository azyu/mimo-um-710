import SwiftUI

@main
struct Mimo: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Mimo", id: "editor") {
            Editor(studio: delegate.studio)
        }
        .defaultSize(width: 1290, height: 738)
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            PanelMenu(studio: delegate.studio)
        } label: {
            Label("Mimo", systemImage: "rectangle.split.3x1")
        }
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    let studio = Studio()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Finder launches do not inherit the user's interactive shell PATH.
        let existing = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let rex = URL.applicationSupportDirectory.appending(path: "com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS")
        setenv("PATH", "\(existing):/opt/homebrew/bin:/usr/local/bin:\(rex.path)", 1)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(wake(_:)),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
        studio.begin()
    }

    @objc private func wake(_ notification: Notification) { studio.reconnect() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard studio.dirty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "변경한 레이아웃을 저장할까요?"
        alert.informativeText = "저장하지 않고 종료하면 편집한 내용이 사라집니다."
        alert.addButton(withTitle: "저장 후 종료")
        alert.addButton(withTitle: "취소").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "저장하지 않고 종료").hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn: return studio.apply() ? .terminateNow : .terminateCancel
        case .alertThirdButtonReturn: return .terminateNow
        default: return .terminateCancel
        }
    }

    func applicationWillTerminate(_ notification: Notification) { studio.finish() }
}

private struct PanelMenu: View {
    @ObservedObject var studio: Studio
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text("MIMO UM-710 · \(studio.status)")
        if let error = studio.usbError { Text(error) }
        Divider()
        Button("레이아웃 편집…") {
            openWindow(id: "editor")
            NSApp.activate()
        }
        if studio.streaming {
            Button("다시 연결") { studio.reconnect() }
            Button("출력 중지") { studio.stopOutput() }
        } else {
            Button(studio.dirty ? "적용 후 출력 시작" : "출력 시작") { studio.startOutput() }
        }
        Divider()
        Button("Mimo 종료") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
