// SPDX-FileCopyrightText: 2026 Mamontov & iTG
// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import Combine
import UserNotifications

final class ApplicationDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    @Published private(set) var canStartMainWindow = LaunchMode.current != .live
        || RuntimeEnvironment.livePreferencesStore.hasAcceptedFileSharingNotice

    weak var terminationHandler: (any TerminationPreparing)?
    weak var userAttentionHandler: (any UserAttentionHandling)?
    var terminationFailurePresenter: any TerminationFailurePresenting = TerminationAlertPresenter()
    /// Asked before a quit the user asked for; `false` keeps Shatl open.
    /// See `AddTorrentQuitQuestion`.
    var quitConfirmation: () async -> Bool = { true }
    var automaticQuitIsStillValid: () -> Bool = { false }
    var automaticQuitDidCancel: () -> Void = {}
    private var requestsAutomaticQuit = false
    private var automaticQuitRequestScheduled = false
    func requestAutomaticQuit() {
        guard !automaticQuitRequestScheduled, !isPreparingForTermination,
              automaticQuitIsStillValid() else { return }
        automaticQuitRequestScheduled = true
        TerminationRequestDispatcher.schedule { [weak self] in
            guard let self else { return }
            self.automaticQuitRequestScheduled = false
            // Additions/cancellation can arrive before this run-loop turn.
            guard !self.isPreparingForTermination, self.automaticQuitIsStillValid() else { return }
            self.requestsAutomaticQuit = true
            NSApp.terminate(nil)
        }
    }
    private var isPreparingForTermination = false
    /// Set once the quit is decided and Shatl has left the screen.
    private var isLeaving = false
    private var systemIsQuitting = false
    private var relaunchRequest = RelaunchRequest()
    private var windowObserver: NSObjectProtocol?
    private let notificationCenter: MacNotificationCenterAccess?
    private var notificationCenterDelegate: UserNotificationCenterDelegate?

    override convenience init() {
        let services = DesktopServices(for: LaunchMode.current)
        self.init(notificationCenter: services.notifications)
    }

    init(notificationCenter: MacNotificationCenterAccess?) {
        self.notificationCenter = notificationCenter
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = notification
        if !canStartMainWindow {
            guard FileSharingNotice.confirm(in: RuntimeEnvironment.livePreferencesStore) else {
                NSApp.terminate(nil)
                return
            }
            canStartMainWindow = true
        }
        NSWindow.allowsAutomaticWindowTabbing = false
        if let notificationCenter {
            // The center holds a weak reference. Keep the receiver for the app's lifetime.
            let receiver = notificationCenterDelegate ?? UserNotificationCenterDelegate()
            notificationCenterDelegate = receiver
            notificationCenter.current().delegate = receiver
        }

        windowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { notification in
            guard let window = notification.object as? NSWindow else { return }
            Task { @MainActor in
                Self.configureWindowChrome(window)
            }
        }

        Task { @MainActor in
            NSApplication.shared.windows.forEach(Self.configureWindowChrome)
        }
    }

    isolated deinit {
        if let windowObserver {
            NotificationCenter.default.removeObserver(windowObserver)
        }
    }

    /// Closing the last window must not terminate the torrent client.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        _ = notification
        userAttentionHandler?.setApplicationUserAttentionActive(true)
    }

    func applicationDidResignActive(_ notification: Notification) {
        _ = notification
        userAttentionHandler?.setApplicationUserAttentionActive(false)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let terminationHandler else {
            SingleInstance.setClosing(true)
            return .terminateNow
        }
        guard !isPreparingForTermination else { return .terminateLater }

        isPreparingForTermination = true
        ExternalOpenRouter.shared.holdsOpensForQuit = true
        SingleInstance.setClosing(true)
        let incomingSource = TerminationRequestSource.current()
        let source: TerminationRequestSource = incomingSource == .system ? .system
            : (requestsAutomaticQuit ? .automatic : .user)
        systemIsQuitting = source == .system
        requestsAutomaticQuit = false
        if source != .automatic { automaticQuitDidCancel() }
        let presenter = terminationFailurePresenter
        let confirmQuit = quitConfirmation
        Task { [weak self, weak sender] in
            let shouldTerminate = await TerminationFlow.resolve(
                handler: terminationHandler,
                source: source,
                presenter: presenter,
                confirmQuit: confirmQuit,
                willFinish: { self?.leaveScreen() },
                canFinishAutomaticQuit: { self?.automaticQuitIsStillValid() ?? false },
                hasNewOpens: { ExternalOpenRouter.shared.receivedOpenDuringQuit }
            )
            if shouldTerminate {
                await self?.relaunchRequest.finish(after: source, launch: Relauncher.relaunch)
            } else {
                self?.isPreparingForTermination = false
                SingleInstance.setClosing(false)
                if source == .automatic { self?.automaticQuitDidCancel() }
                self?.deliverHeldOpens()
            }
            sender?.reply(toApplicationShouldTerminate: shouldTerminate)
        }

        return .terminateLater
    }

    /// The session is saved by now; libtorrent keeps closing its connections
    /// for up to two seconds, and the user need not watch it.
    private func leaveScreen() {
        isLeaving = true
        NSApp.windows.forEach { $0.orderOut(nil) }
        NSApp.setActivationPolicy(.prohibited)
    }

    /// Opens held while the quit was undecided belong to this copy after all.
    private func deliverHeldOpens() {
        if relaunchRequest.requested { NSApp.activate(ignoringOtherApps: true) }
        relaunchRequest = RelaunchRequest()
        ExternalOpenRouter.shared.holdsOpensForQuit = false
        ExternalOpenRouter.shared.deliverHeldOpens()
    }

    /// Clicking the Dock icon should restore the main window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if isLeaving {
            relaunchRequest.noteReopen()
            return false
        }
        userAttentionHandler?.clearUserEventBadge()

        if !flag {
            sender.activate(ignoringOtherApps: true)
            sender.windows.first?.makeKeyAndOrderFront(nil)
        }

        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        _ = receiveOpened(urls)
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        let accepted = receiveOpened(filenames.map { URL(fileURLWithPath: $0) })
        sender.reply(toOpenOrPrint: accepted ? .success : .failure)
    }

    /// While a quit runs, torrents wait for its outcome: the next copy gets
    /// them, or this one does if the user returns to Shatl.
    private func receiveOpened(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty else { return true }
        if !isLeaving, !urls.isEmpty { automaticQuitDidCancel() }
        if isPreparingForTermination || isLeaving {
            do {
                try ExternalOpenRouter.shared.hold(urls)
                relaunchRequest.noteReopen()
                return true
            } catch {
                if !systemIsQuitting { NSApp.presentError(error) }
                return false
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        ExternalOpenRouter.shared.receive(urls: urls)
        return true
    }

    static var isTranslucentInterfaceEnabled: Bool {
        if UserDefaults.standard.object(forKey: "itor.usesTranslucentInterface") == nil {
            return true
        }
        return UserDefaults.standard.bool(forKey: "itor.usesTranslucentInterface")
    }

    static func configureWindowChrome(_ window: NSWindow) {
        let className = NSStringFromClass(type(of: window))
        guard !(window is NSSavePanel),
              !(window is NSOpenPanel),
              !className.contains("StatusBar"),
              !className.contains("Popover"),
              !className.contains("MenuWindow"),
              window.level == .normal else { return }
        let isAboutWindow = className.contains("About")
            || window.title.isEmpty
            || window.title.hasPrefix("About")
            || window.title.hasPrefix("О программе")
            || window.title.hasPrefix("Über")
            || window.title.hasPrefix("Acerca")
            || window.title.hasPrefix("À propos")
            || window.title.hasPrefix("关于")
        if isAboutWindow {
            window.isOpaque = true
            window.backgroundColor = .windowBackgroundColor
            window.titlebarAppearsTransparent = false
            return
        }
        let translucent = isTranslucentInterfaceEnabled
        if window.isOpaque != !translucent {
            window.isOpaque = !translucent
        }
        let targetBg = translucent
            ? NSColor.windowBackgroundColor.withAlphaComponent(0.01)
            : .windowBackgroundColor
        if window.backgroundColor != targetBg {
            window.backgroundColor = targetBg
        }
        if window.titlebarAppearsTransparent != translucent {
            window.titlebarAppearsTransparent = translucent
        }
        if !window.isMovable {
            window.isMovable = true
        }
        if !window.isMovableByWindowBackground {
            window.isMovableByWindowBackground = true
        }
        if window.title == "iTor" {
            window.toolbarStyle = .unified
            let targetSep: NSTitlebarSeparatorStyle = translucent ? .none : .automatic
            if window.titlebarSeparatorStyle != targetSep {
                window.titlebarSeparatorStyle = targetSep
            }
        }
    }

    static func setTranslucentInterface(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "itor.usesTranslucentInterface")
        for window in NSApp.windows {
            configureWindowChrome(window)
            window.invalidateShadow()
        }
    }
}

@MainActor
enum FileSharingNotice {
    static func confirm(in store: PreferencesStore, present: (NSAlert) -> NSApplication.ModalResponse = {
        NSApp.activate(ignoringOtherApps: true)
        return $0.runModal()
    }) -> Bool {
        guard !store.hasAcceptedFileSharingNotice else { return true }
        let locale = store.load().localeOverride
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.string("file_sharing_notice.title", localeOverride: locale)
        alert.informativeText = L10n.string("file_sharing_notice.message", localeOverride: locale)
        alert.addButton(withTitle: L10n.string("file_sharing_notice.accept", localeOverride: locale))
        alert.addButton(withTitle: L10n.string("file_sharing_notice.quit", localeOverride: locale))
            .keyEquivalent = "\u{1b}"

        guard present(alert) == .alertFirstButtonReturn else { return false }
        store.acceptFileSharingNotice()
        return true
    }
}

private final class UserNotificationCenterDelegate: NSObject, UNUserNotificationCenterDelegate {
    /// The system may call it off the main thread; it touches nothing else.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        _ = center
        _ = notification
        completionHandler([.banner, .sound])
    }
}
