import AppKit
import Combine
import EventKit

enum PermissionStatus: Equatable {
    case unused, checking, needsRequest, allowed, denied, restricted, musicClosed, unavailable

    static func music(_ result: OSStatus) -> Self {
        switch result {
        case noErr: .allowed
        case OSStatus(errAEEventWouldRequireUserConsent): .needsRequest
        case OSStatus(errAEEventNotPermitted): .denied
        case OSStatus(procNotFound): .musicClosed
        default: .unavailable
        }
    }

    static func calendar(_ status: EKAuthorizationStatus) -> Self {
        switch status {
        case .notDetermined, .writeOnly: .needsRequest
        case .fullAccess: .allowed
        case .denied: .denied
        case .restricted: .restricted
        @unknown default: .unavailable
        }
    }
}

enum WidgetPermission: CaseIterable, Hashable {
    case music, calendar

    var settingsURL: URL {
        let pane = self == .music ? "Privacy_Automation" : "Privacy_Calendars"
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
    }

    @MainActor func resolve(request: Bool) async -> PermissionStatus {
        switch self {
        case .music:
            guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music")
                .first?.processIdentifier, pid > 0 else { return .musicClosed }
            // Apple Events can block until the user responds. Target only the running Music process.
            return await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let target = NSAppleEventDescriptor(processIdentifier: pid)
                    let result = AEDeterminePermissionToAutomateTarget(target.aeDesc, AEEventClass(kAECoreSuite),
                                                                       AEEventID(kAEGetData), request)
                    continuation.resume(returning: .music(result))
                }
            }
        case .calendar:
            let status = PermissionStatus.calendar(EKEventStore.authorizationStatus(for: .event))
            guard request, status == .needsRequest else { return status }
            do {
                return try await EKEventStore().requestFullAccessToEvents() ? .allowed : .denied
            } catch {
                let current = PermissionStatus.calendar(EKEventStore.authorizationStatus(for: .event))
                return current == .needsRequest ? .unavailable : current
            }
        }
    }
}

@MainActor
final class PermissionManager: ObservableObject {
    @Published private var states: [WidgetPermission: PermissionStatus] = [:]
    @Published private(set) var requesting: WidgetPermission?
    private var checks: [WidgetPermission: Task<Void, Never>] = [:]
    private let resolve: @MainActor (WidgetPermission, Bool) async -> PermissionStatus

    init(resolve: @escaping @MainActor (WidgetPermission, Bool) async -> PermissionStatus = {
        await $0.resolve(request: $1)
    }) {
        self.resolve = resolve
    }

    func status(for permission: WidgetPermission) -> PermissionStatus {
        states[permission] ?? .unused
    }

    func refresh(widgets: Set<Widget>, showEvents: Bool) {
        for permission in WidgetPermission.allCases {
            let used = permission == .music ? widgets.contains(.nowPlaying) : widgets.contains(.calendar) && showEvents
            if !used { states[permission] = nil }
            if requesting == permission {
                if used { states[permission] = .checking }
                continue
            }
            checks[permission]?.cancel()
            if used { check(permission, request: false) }
        }
    }

    func request(_ permission: WidgetPermission) {
        guard requesting == nil, status(for: permission) == .needsRequest else { return }
        requesting = permission
        checks[permission]?.cancel()
        check(permission, request: true)
    }

    private func check(_ permission: WidgetPermission, request: Bool) {
        if request || states[permission] == nil { states[permission] = .checking }
        checks[permission] = Task { [weak self, resolve] in
            guard !Task.isCancelled else { return }
            let result = await resolve(permission, request)
            guard !Task.isCancelled, let self else { return }
            if self.states[permission] != nil { self.states[permission] = result }
            if request { self.requesting = nil }
        }
    }

    func openSettings(_ permission: WidgetPermission) -> Bool {
        NSWorkspace.shared.open(permission.settingsURL)
    }
}
