import AppKit
import EventKit

@MainActor
func waitForPermissions(_ ready: () -> Bool) {
    let deadline = Date().addingTimeInterval(2)
    while !ready() && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    precondition(ready(), "Permission check timed out")
}

@MainActor
func checkPermissions() {
    precondition(PermissionStatus.music(noErr) == .allowed)
    precondition(PermissionStatus.music(OSStatus(errAEEventWouldRequireUserConsent)) == .needsRequest)
    precondition(PermissionStatus.music(OSStatus(errAEEventNotPermitted)) == .denied)
    precondition(PermissionStatus.music(OSStatus(procNotFound)) == .musicClosed)
    precondition(PermissionStatus.music(OSStatus(errAETimeout)) == .unavailable)
    precondition(PermissionStatus.calendar(.writeOnly) == .needsRequest)
    precondition(PermissionStatus.calendar(.notDetermined) == .needsRequest)
    precondition(PermissionStatus.calendar(.restricted) == .restricted)
    precondition(PermissionStatus.calendar(.denied) == .denied)
    precondition(PermissionStatus.calendar(.fullAccess) == .allowed)
    precondition(WidgetPermission.music.settingsURL.query == "Privacy_Automation")
    precondition(WidgetPermission.calendar.settingsURL.query == "Privacy_Calendars")

    var queries: [WidgetPermission] = []
    var requests: [WidgetPermission] = []
    var music = PermissionStatus.musicClosed
    var held: CheckedContinuation<PermissionStatus, Never>?
    var delayMusic = false
    let manager = PermissionManager { permission, request in
        if request {
            requests.append(permission)
            return permission == .music ? .allowed : .denied
        }
        queries.append(permission)
        if permission == .calendar { return .needsRequest }
        if delayMusic { return await withCheckedContinuation { held = $0 } }
        return music
    }
    var layout = DashboardLayout.initial
    manager.refresh(widgets: layout.enabledWidgets, showEvents: true)
    manager.request(.music)
    precondition(manager.status(for: .music) == .unused && manager.status(for: .calendar) == .unused)
    layout.tiles[0].widgets += [.calendar, .nowPlaying]
    manager.refresh(widgets: layout.enabledWidgets, showEvents: false)
    waitForPermissions { manager.status(for: .music) == .musicClosed }
    precondition(queries == [.music] && requests.isEmpty && manager.status(for: .calendar) == .unused)
    music = .needsRequest
    manager.refresh(widgets: layout.enabledWidgets, showEvents: true)
    waitForPermissions { WidgetPermission.allCases.allSatisfy { manager.status(for: $0) == .needsRequest } }
    precondition(requests.isEmpty)

    // A slow status check must not overwrite the user's newer decision.
    delayMusic = true
    manager.refresh(widgets: layout.enabledWidgets, showEvents: true)
    waitForPermissions { held != nil }
    manager.request(.music)
    manager.request(.music)
    manager.request(.calendar)
    manager.refresh(widgets: layout.enabledWidgets, showEvents: true)
    waitForPermissions { manager.requesting == nil }
    held?.resume(returning: .denied)
    delayMusic = false
    precondition(requests == [.music])
    manager.request(.calendar)
    waitForPermissions { manager.requesting == nil }
    precondition(requests == [.music, .calendar] && manager.status(for: .calendar) == .denied)
    precondition(manager.status(for: .music) == .allowed)
    manager.request(.calendar)
    music = .denied
    manager.refresh(widgets: layout.enabledWidgets, showEvents: false)
    waitForPermissions { manager.status(for: .music) == .denied }
    precondition(requests == [.music, .calendar] && manager.status(for: .calendar) == .unused)
}
