import Foundation

/// The question the popover asks before a Desktop operation quits Claude (contract D6.2).
public struct DesktopConfirmation: Sendable, Equatable {
    public var title: String
    public var message: String
    public var confirmTitle: String
    /// Whether Return confirms; false when confirming moves a login no saved account owns: Return then cancels and
    /// the confirm button is destructive (DESIGN.md).
    public var confirmIsDefault = true
    /// What confirming runs; carried here so dismissing the dialog first can't lose it.
    let action: DesktopAction
}

/// A Desktop operation the user asked for.
enum DesktopAction: Sendable, Equatable {
    case switchTo(String)
    /// *Switch Anyway*: the switch, keeping a login no saved account owns in its backup (D3.2).
    case switchKeepingUnsaved(String)
    case save(String)
    case signInAnother
}

extension DesktopAction {
    /// The account a switch goes to; nil for other operations.
    var switchTarget: String? {
        switch self {
        case .switchTo(let accountId), .switchKeepingUnsaved(let accountId): accountId
        case .save, .signInAnother: nil
        }
    }
}

// Claude Desktop operations from the popover (contract D6).
extension AppModel {
    /// *Switch Desktop*.
    public func switchDesktop(to accountId: String) async {
        await runDesktop(.switchTo(accountId), confirmed: false)
    }

    /// *Save current Desktop login as…*.
    public func saveDesktopLogin(as accountId: String) async {
        await runDesktop(.save(accountId), confirmed: false)
    }

    /// *Sign in another account on Desktop…*.
    public func signInAnotherDesktopAccount() async {
        await runDesktop(.signInAnother, confirmed: false)
    }

    /// Runs the operation waiting in `desktopConfirmation`, allowed to quit Claude.
    public func confirmDesktopAction() async {
        guard let question = desktopConfirmation else { return }
        await confirmDesktopAction(question)
    }

    /// Runs the operation `question` asked about, even after the dialog closing has dropped it.
    public func confirmDesktopAction(_ question: DesktopConfirmation) async {
        cancelDesktopAction()
        await runDesktop(question.action, confirmed: true)
    }

    /// Drops the operation waiting in `desktopConfirmation`.
    public func cancelDesktopAction() {
        desktopConfirmation = nil
    }

    /// D6.4: tells the user what launch recovery did.
    func showDesktopRecovery(_ recovery: DesktopRecovery) {
        switch recovery {
        case .nothing:
            break
        case .restored:
            message = "A Claude Desktop switch was interrupted; the previous login was put back."
        case .waitingForClaude:
            message = "A Claude Desktop switch was interrupted. Quit Claude, then choose Fix in Settings › Doctor "
                + "(or reopen Switchboard) to put the previous login back."
        case .busy:
            message = "Another Claude Desktop change is running; try again when it finishes."
        case .unreadable:
            message = "A Claude Desktop switch was interrupted and couldn't be undone; its backup is kept in "
                + "Switchboard's desktop-backups folder."
        }
    }

    private func runDesktop(_ action: DesktopAction, confirmed: Bool) async {
        // A second click while one runs waits on the disabled controls instead of reporting `busy` (D6.2).
        guard !isDesktopBusy, let services = await launchedServices(), !isDesktopBusy else { return }
        isDesktopBusy = true
        defer { isDesktopBusy = false }
        let desktop = services.desktop
        do {
            switch action {
            case .switchTo(let accountId), .switchKeepingUnsaved(let accountId):
                try await desktop.switchTo(accountId: accountId, confirmed: confirmed, origin: .switchboard,
                                           keepingUnsaved: action == .switchKeepingUnsaved(accountId))
                if message?.contains("Claude Desktop") == true { message = nil }
                await deps.notifier.post(AppNotifications.desktopSwitched(to: label(accountId)))
            case .save(let accountId):
                try await desktop.saveCurrentLogin(as: accountId, confirmed: confirmed)
                message = "Saved the Claude Desktop login as \(label(accountId))."
            case .signInAnother:
                try await desktop.signInAnother(confirmed: confirmed)
                message = "Sign in to Claude Desktop, then choose Desktop › Save current Desktop login as"
            }
        } catch DesktopError.needsConfirmation {
            desktopConfirmation = confirmation(for: action)
            return
        } catch DesktopError.currentLoginNotSaved where action.switchTarget != nil {
            desktopConfirmation = switchAnyway(to: action.switchTarget ?? "")
            return
        } catch {
            await report(error, of: action)
        }
        await reload()
    }

    private func report(_ error: any Error, of action: DesktopAction) async {
        let text = describe(desktopError: error)
        if case DesktopError.journalNotRemoved = error {
            // The switch itself worked; only its record remains (D3.2).
            message = text
            if let accountId = action.switchTarget {
                var notification = AppNotifications.desktopSwitched(to: label(accountId))
                notification.body = text
                await deps.notifier.post(notification)
            }
            return
        }
        switch action {
        case .switchTo(let accountId), .switchKeepingUnsaved(let accountId):
            await deps.notifier.post(AppNotifications.desktopSwitchFailed(to: label(accountId), error: text))
            message = "Couldn't switch Claude Desktop to \(label(accountId)): \(text)"
        case .save(let accountId):
            message = "Couldn't save the Claude Desktop login as \(label(accountId)): \(text)"
        case .signInAnother:
            message = "Couldn't prepare Claude Desktop for another sign-in: \(text)"
        }
    }

    private func confirmation(for action: DesktopAction) -> DesktopConfirmation {
        let reply = " A reply in progress stops."
        return switch action {
        case .switchTo(let accountId), .switchKeepingUnsaved(let accountId):
            DesktopConfirmation(title: "Quit Claude?",
                                message: "Claude will quit and reopen as \(label(accountId))." + reply,
                                confirmTitle: "Quit and Switch", action: action)
        case .save(let accountId):
            DesktopConfirmation(title: "Quit Claude?",
                                message: "Claude will quit so its login can be saved as \(label(accountId)), "
                                    + "then reopen." + reply,
                                confirmTitle: "Quit and Save", action: action)
        case .signInAnother:
            DesktopConfirmation(title: "Quit Claude?",
                                message: "Claude will quit and reopen signed out so you can sign in to another "
                                    + "account. The current login is saved first." + reply,
                                confirmTitle: "Quit and Continue", action: action)
        }
    }

    /// D6.2: the question for a switch refused because the live login isn't saved; confirming also allows the quit.
    private func switchAnyway(to accountId: String) -> DesktopConfirmation {
        DesktopConfirmation(title: "Switch Anyway?",
                            message: "Claude Desktop holds a login no saved account owns. Switching keeps it only in a "
                                + "backup in Switchboard's desktop-backups folder, where the newest 10 are kept. "
                                + "Claude quits and opens as \(label(accountId)). A reply in progress stops.",
                            confirmTitle: "Switch Anyway", confirmIsDefault: false,
                            action: .switchKeepingUnsaved(accountId))
    }

    // swiftlint:disable:next cyclomatic_complexity
    func describe(desktopError error: any Error) -> String {
        guard let error = error as? DesktopError else { return "Something went wrong." }
        return switch error {
        case .busy: "Another Claude Desktop change is running."
        case .unfinishedOperation: "An earlier Claude Desktop change is unfinished; quit Claude and reopen Switchboard."
        case .invalidAccount, .unknownAccount: "The account is no longer listed."
        case .noSnapshot: "No Claude Desktop login is saved for this account."
        case .needsConfirmation: "Claude needs to quit first."
        case .quitTimedOut: "Claude didn't quit within 30 seconds; nothing was changed."
        case .claudeRunning: "Claude was opened again; nothing was changed."
        case .needsUpdate(let what):
            "Claude Desktop's files aren't in a shape Switchboard knows ("
                + Self.shortened(what, home: deps.root.home) + "); nothing was changed."
        case .currentLoginNotSaved: "Save the current Desktop login first (Desktop › Save current Desktop login as)."
        case .noLogin: "Claude Desktop isn't signed in."
        case .verifyFailed: "The login didn't copy correctly; the previous login was put back."
        case .ioFailure: "A file couldn't be copied or moved; Claude Desktop's login is as it was."
        case .storeFailed: "Switchboard's data couldn't be saved; Claude Desktop's login is as it was."
        case .journalNotRemoved:
            "Claude Desktop switched, but Switchboard couldn't clear its record of the change; the next launch "
                + "puts the previous login back."
        case .restoreFailed(let backupID):
            "The change failed and the previous login couldn't be put back; it is kept in desktop-backups/\(backupID)."
        }
    }
}

extension AccountRow {
    /// The Desktop marker and *Switch Desktop* (D6.1).
    mutating func applyDesktop(isActive: Bool, login: DesktopLogin?) {
        isDesktopActive = isActive
        canSwitchDesktop = login?.status == .ready && !isActive
        if isActive { accessibilityLabel += ", active on Desktop" }
    }
}
