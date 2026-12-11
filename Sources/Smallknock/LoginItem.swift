import Foundation
import Observation
import ServiceManagement

enum LoginItemStatus: Equatable {
    case enabled, disabled, requiresApproval, unknown

    var detail: String {
        switch self {
        case .enabled: "SmallKnock will open when you log in."
        case .disabled: "SmallKnock will not open when you log in."
        case .requiresApproval: "Allow SmallKnock in System Settings → General → Login Items."
        case .unknown: "macOS could not determine the login-item status. Check System Settings."
        }
    }
}

/// Reads back the OS state after every operation, including failure and returning from approval.
/// Injected operations let tests cover each state without changing the user's login items.
@MainActor @Observable
final class LoginItemController {
    private(set) var status: LoginItemStatus = .unknown
    private(set) var errorMessage: String?
    @ObservationIgnored private let readStatus: @MainActor () -> LoginItemStatus
    @ObservationIgnored private let register: @MainActor () throws -> Void
    @ObservationIgnored private let unregister: @MainActor () throws -> Void
    @ObservationIgnored private let openSettings: @MainActor () -> Void

    init(
        readStatus: @escaping @MainActor () -> LoginItemStatus = LoginItemController.systemStatus,
        register: @escaping @MainActor () throws -> Void = { try SMAppService.mainApp.register() },
        unregister: @escaping @MainActor () throws -> Void = { try SMAppService.mainApp.unregister() },
        openSettings: @escaping @MainActor () -> Void = { SMAppService.openSystemSettingsLoginItems() }
    ) {
        self.readStatus = readStatus
        self.register = register
        self.unregister = unregister
        self.openSettings = openSettings
        refresh()
    }

    var isRequested: Bool {
        status == .enabled || status == .requiresApproval
    }

    var requiresApproval: Bool {
        status == .requiresApproval
    }

    func refresh() {
        let observed = readStatus()
        if observed != status {
            errorMessage = nil
        }
        status = observed
    }

    func setEnabled(_ enabled: Bool) {
        errorMessage = nil
        do {
            if enabled {
                try register()
            } else {
                try unregister()
            }
        } catch {
            errorMessage = "Could not \(enabled ? "enable" : "disable") Open at Login: \(error.localizedDescription)"
        }
        // An operation may partially change state before throwing. Keep its error for explanation.
        status = readStatus()
    }

    func openSystemSettings() {
        openSettings()
    }

    private static func systemStatus() -> LoginItemStatus {
        status(for: SMAppService.mainApp.status)
    }

    /// macOS reports `.notFound` for an app that has never been registered, not only for a missing one, and
    /// registering it then works. So it reads as off; a real failure surfaces when the switch is turned on.
    static func status(for status: SMAppService.Status) -> LoginItemStatus {
        switch status {
        case .enabled: .enabled
        case .notRegistered, .notFound: .disabled
        case .requiresApproval: .requiresApproval
        @unknown default: .unknown
        }
    }
}
