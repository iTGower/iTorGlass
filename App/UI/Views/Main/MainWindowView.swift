import UniformTypeIdentifiers
// SPDX-FileCopyrightText: 2026 Mamontov & iTG
// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import Combine
import SwiftUI

struct MainWindowView: View {
    @State private var dragCache = DownloadDragOfferCache()
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @State private var searchText = ""
    @State private var isSidebarVisible = true
    @State private var showsRestoreStatus = false
    @State private var restoreStatusShownAt: Date?
    @State private var restoreStatusTask: Task<Void, Never>?
    @State private var displayedSessionPersistenceIssue: SessionPersistenceIssue?
    @State private var isCheckingSessionPersistence = false
    private let notificationAuthorization: MacNotificationAuthorizationRequester?
    @State private var didRequestNativeNotificationAuthorization = false
    /// The stage the window shows; it follows `currentStage` one step at a
    /// time, see `MainWindowStageStep`.
    @State private var displayedStage: MainWindowStage?
    @State private var stageChangeTask: Task<Void, Never>?
    /// What the window answers to a download dragged over it; `nil` with no
    /// such drag. While it is set, the drop screen takes the content's place.
    @State private var dropOffer: DraggedDownloadOffer?
    @State private var dropExitTask: Task<Void, Never>?
    /// The content height of the locked onboarding window; until the lock
    /// knows the window, the onboarding takes the height it is given.
    @State private var onboardingContentHeight: CGFloat?
    
    init(notificationAuthorization: MacNotificationAuthorizationRequester? = nil) {
        self.notificationAuthorization = notificationAuthorization
    }
    
    private var currentStage: MainWindowStage {
        MainWindowStage.current(
            hasLoadedInitialSession: store.hasLoadedInitialSession,
            sessionLoadIssue: displayedSessionLoadIssue,
            hasRows: showsRows
        )
    }
    
    /// In Debug the list may stand aside for the empty state, see
    /// `AppStore.debugShowsEmptyList`.
    private var showsRows: Bool {
#if DEBUG
        if store.debugShowsEmptyList { return false }
#endif
        return !store.torrentRowIDs.isEmpty
    }
    
    private var displayedSessionLoadIssue: SessionLoadIssue? {
#if DEBUG
        return store.sessionLoadIssue ?? store.debugSessionLoadIssuePreview
#else
        return store.sessionLoadIssue
#endif
    }
    
    private var stage: MainWindowStage {
        displayedStage ?? currentStage
    }
    
    private var isAddTorrentEntryPresented: Binding<Bool> {
        Binding(
            get: { store.presentedModal == .addTorrentEntry },
            set: { isPresented in
                if !isPresented, store.presentedModal == .addTorrentEntry {
                    store.dismissModal()
                }
            }
        )
    }
    
    var body: some View {
        Group {
            if store.onboardingPresentation.isPresented {
                onboardingRoot
            } else {
                regularWindowContent
            }
        }
        .modifier(AutomaticQuitPresentation(coordinator: store.automaticQuit, locale: store.preferences.localeOverride,
                                            onCancel: store.cancelAutomaticQuitByUser, onReopen: store.mainWindowReopened))
        .onChange(of: store.hasLoadedInitialSession) { _, hasLoadedInitialSession in
            guard hasLoadedInitialSession else { return }
            store.presentInitialOnboardingIfNeeded()
        }
        .onChange(of: store.onboardingPresentation) { _, presentation in
            guard presentation.isPresented else { return }
            requestNativeNotificationAuthorizationIfNeeded()
        }
        .onChange(of: currentStage, initial: true) { _, targetStage in
            updateDisplayedStage(to: targetStage)
        }
        .onChange(of: store.isRestoringSession, initial: true) { _, isRestoringSession in
            updateRestoreStatus(isRestoringSession: isRestoringSession)
        }
#if DEBUG
        .onChange(of: store.debugRestoreStatusPreviewRequestID) { _, _ in
            previewRestoreStatusForDebug()
        }
#endif
        .onChange(of: store.sessionPersistenceIssue, initial: true) { _, newIssue in
            updateSessionPersistenceMessage(to: newIssue)
        }
        .onChange(of: store.addTorrentReviewWindowRequestID, initial: true) { _, requestID in
            guard !store.onboardingPresentation.isPresented,
                  requestID > 0,
                  store.isAddTorrentReviewWindowActive, !store.addTorrentReview.awaitsQuickAddPresentation else {
                return
            }
            Task { @MainActor in
                await Task.yield()
                guard store.isAddTorrentReviewWindowActive, store.addTorrentReviewWindowRequestID == requestID,
                      !store.addTorrentReview.awaitsQuickAddPresentation else { return }
                openWindow(id: WindowID.addTorrentReview)
            }
        }
        .task { await store.loadAutomaticQuitReceipt() }
        .onAppear {
            store.bootstrapRuntimeState()
            store.presentInitialOnboardingIfNeeded()
            
            if store.preferences.hasCompletedOnboarding {
                requestNativeNotificationAuthorizationIfNeeded()
            }
        }
        .onDisappear {
            restoreStatusTask?.cancel()
            stageChangeTask?.cancel()
            dropExitTask?.cancel()
        }
    }
    
    private func automaticQuitNotice(_ receipt: AutomaticQuitReceipt) -> some View {
        let locale = store.preferences.localeOverride
        return LineMessageBar(
            title: L10n.string("automatic_quit.receipt.title", localeOverride: locale),
            message: L10n.format("automatic_quit.receipt.body", localeOverride: locale,
                                 defaultValue: "%@", RelativeDateFormatter.string(receipt.date, now: Date(), localeOverride: locale)),
            tone: .behavior,
            autoDismiss: .init(seconds: 8, locale: locale) { store.dismissAutomaticQuitReceipt(receipt.id) }
        )
    }
    
    private var regularWindowContent: some View {
        HStack(spacing: 0) {
            if isSidebarVisible {
                ITorSidebarView(
                    selectedFilter: $store.sidebarFilter,
                    localeOverride: store.preferences.localeOverride,
                    usesTranslucentInterface: store.preferences.usesTranslucentInterface,
                    counts: sidebarFilterCounts,
                    onCreateTorrent: { store.presentCreateTorrentSheet() },
                    onOpenSettings: { openSettings() }
                )

                .ignoresSafeArea(edges: .top)
                .transition(.move(edge: .leading).combined(with: .opacity))
            }
            
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    if let displayedSessionPersistenceIssue {
                        sessionPersistenceMessageBar(for: displayedSessionPersistenceIssue)
                            .transition(restoreStatusTransition)
                            .zIndex(1)
                    } else if store.showsDelayedStopDiskWait {
                        LineMessageBar(
                            title: L10n.string("session.stop.disk_wait.title", localeOverride: store.preferences.localeOverride),
                            message: L10n.string("session.stop.disk_wait.message", localeOverride: store.preferences.localeOverride),
                            buttons: [LineMessageBarButton(
                                title: L10n.string("session.persistence.line.hide", localeOverride: store.preferences.localeOverride),
                                action: { store.hideDelayedStopDiskWait() }
                            )]
                        )
                        .transition(restoreStatusTransition)
                        .zIndex(1)
                    } else if showsRestoreStatus {
                        LineMessageBar(
                            title: L10n.string("session.restore.title", localeOverride: store.preferences.localeOverride),
                            message: L10n.string("session.restore.message", localeOverride: store.preferences.localeOverride)
                        )
                        .transition(restoreStatusTransition)
                        .zIndex(1)
                    } else if let notice = store.originalTorrentRemovalNotices.first {
                        originalTorrentRemovalBar(notice)
                            .transition(restoreStatusTransition)
                            .zIndex(1)
                    } else if let selectionCount = store.selectionCountShownInBar {
                        // Above the Halo notice: that one comes back once the
                        // selection is cleared.
                        TorrentSelectionCountBar(
                            count: selectionCount,
                            localeOverride: store.preferences.localeOverride
                        )
                        .transition(restoreStatusTransition)
                        .zIndex(1)
                    } else if let receipt = store.automaticQuitReceipt {
                        automaticQuitNotice(receipt)
                            .id(receipt.id)
                            .transition(restoreStatusTransition)
                            .zIndex(1)
                    } else if store.isHaloSpeedNoticeVisible {
                        haloSpeedNoticeBar
                            .transition(restoreStatusTransition)
                            .zIndex(1)
                    }
                    
                    // The content gives way to the drop screen by fading and
                    // stays where it is: taken out of the window, the list would
                    // build every card again on its way back. Hidden, it takes no
                    // clicks and no drops, or the empty list's link field would
                    // catch a dragged link itself.
                    contentView
                        .opacity(displayedDropOffer == nil ? 1 : 0)
                        .allowsHitTesting(displayedDropOffer == nil)
                        .overlay {
                            if let displayedDropOffer {
                                MainWindowDropScreen(
                                    offer: displayedDropOffer,
                                    localeOverride: store.preferences.localeOverride
                                )
                                .transition(stageTransition)
                            }
                        }
                        .animation(Motion.mainContentMode, value: displayedDropOffer)
                }
                .animation(Motion.sessionRestoreStatusBar, value: store.automaticQuitReceipt)
                .animation(Motion.sessionRestoreStatusBar, value: store.isHaloSpeedNoticeVisible)
                .animation(Motion.sessionRestoreStatusBar, value: store.originalTorrentRemovalNotices.first)
                .animation(Motion.sessionRestoreStatusBar, value: store.selectionCountShownInBar != nil)
                
                TorrentTransferSummaryLayer(model: store.torrentTransferSummary)
                    .environment(
                        \.shatlRollsMetricDigits,
                         store.preferences.rollsNumberChanges && store.cardSimplification < .lightest
                    )
                    .opacity(displayedDropOffer == nil ? 1 : 0)
                    .animation(Motion.mainContentMode, value: displayedDropOffer)
                
                BottomStatusPanel(model: store.torrentListStatus,
                                  isListVisible: allowsBottomStatusPanel,
                                  locale: store.preferences.localeOverride)
                .equatable()
                
                // Finder-style header: muted, frosted glass with a soft gradient edge in the toolbar area
                GeometryReader { geo in
                    let topInset = max(geo.safeAreaInsets.top, 44)
                    VStack(spacing: 0) {
                        Group {
                            if store.preferences.usesTranslucentInterface {
                                Rectangle()
                                    .fill(.ultraThinMaterial)
                                    .opacity(0.85)
                            } else {
                                Rectangle()
                                    .fill(Colors.backgroundWindow)
                            }
                        }
                        .frame(height: topInset + 6)
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .black, location: 0.0),
                                    .init(color: .black.opacity(0.78), location: 0.68),
                                    .init(color: .black.opacity(0.0), location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        
                        Spacer(minLength: 0)
                    }
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
                }
                .zIndex(2)
            }
        }
        .containerBackground(
            store.preferences.usesTranslucentInterface ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(Colors.backgroundWindow),
            for: .window
        )
        .onAppear {
            ApplicationDelegate.setTranslucentInterface(store.preferences.usesTranslucentInterface)
        }
        // Two listeners with one answer. The catcher lies over the content
        // and takes a drag before a system text field under it can; SwiftUI's
        // own drop stays for a drag that reaches the hosting view instead.
        .overlay {
            DraggedDownloadCatcher(
                cache: dragCache,
                isAvailable: { acceptsDrops },
                onOffer: showDropOffer,
                onDrop: takeDrop
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .onDrop(
            of: MainWindowDropLayout.draggedTypes,
            delegate: MainWindowDropDelegate(
                cache: dragCache,
                isAvailable: { acceptsDrops },
                onOffer: showDropOffer,
                onDrop: takeDrop
            )
        )
        // The window's smallest size. Here and not on the whole window: the
        // onboarding has a fixed size, and a lower minimum around it left
        // the window resizable between the two. 448 under the toolbar's
        // 52 pt is the onboarding's 500: the smallest window keeps its
        // height as the onboarding comes and goes.
        .frame(minWidth: isSidebarVisible ? 670 : 460, minHeight: 448)
        .background(
            WindowChromeConfigurator(
                isSearchEnabled: stage.allowsListActions,
                hidesTitle: stage == .empty && !store.showsUpdateMessage
                && store.preferences.preferredBrandMark == .wordmark
            )
        )
        // The same buttons and search in every stage, so the top of the window
        // never changes under a stage transition; what a stage does not allow
        // is only disabled.
        .toolbar {
            ToolbarItem(placement: .navigation) {
                ToolbarButton(
                    title: L10n.string(
                        "toolbar.toggle_sidebar",
                        localeOverride: store.preferences.localeOverride,
                        defaultValue: "Боковая панель"
                    ),
                    systemImage: "sidebar.leading",
                    isDisabled: false
                ) {
                    withAnimation(.easeInOut(duration: 0.35)) {
                        isSidebarVisible.toggle()
                    }
                }
                
            }
            ToolbarItemGroup(placement: .primaryAction) {
                ToolbarButton(
                    title: L10n.string(
                        "toolbar.add",
                        localeOverride: store.preferences.localeOverride,
                        defaultValue: "Добавить"
                    ),
                    systemImage: "plus",
                    isDisabled: !stage.allowsListActions || !store.canAddTorrent
                ) {
                    store.presentAddTorrentEntry()
                }
                
                // For several selected downloads: Start while any of them
                // is stopped, Stop once all of them run.
                let startsSelection = store.toolbarRunAction == .start
                
                ToolbarButton(
                    title: L10n.string(
                        startsSelection ? "toolbar.start" : "toolbar.stop",
                        localeOverride: store.preferences.localeOverride,
                        defaultValue: startsSelection ? "Пуск" : "Стоп"
                    ),
                    systemImage: startsSelection ? "play" : "stop",
                    isDisabled: stage != .list || !store.isToolbarStartStopEnabled
                ) {
                    store.toggleSelectedTorrentsRunningState()
                }
                
                ToolbarButton(
                    title: L10n.string(
                        "toolbar.delete",
                        localeOverride: store.preferences.localeOverride,
                        defaultValue: "Удалить"
                    ),
                    systemImage: "trash",
                    role: .destructive,
                    isDisabled: stage != .list || !store.isToolbarRemoveEnabled
                ) {
                    presentToolbarRemovalDialog()
                }
            }
        }
        .modifier(
            MainWindowSearchModifier(
                isEnabled: stage.allowsListActions,
                searchText: $searchText,
                prompt: L10n.string(
                    "toolbar.search",
                    localeOverride: store.preferences.localeOverride,
                    defaultValue: "Поиск"
                )
            )
        )
        .onChange(of: stage.allowsListActions) { _, allowsListActions in
            if !allowsListActions {
                searchText = ""
            }
        }
        // A download shown from the add window must not stay hidden by a search.
        .onChange(of: store.listRevealRequest) { _, request in
            if request != nil, !searchText.isEmpty {
                searchText = ""
            }
        }
        .sheet(isPresented: isAddTorrentEntryPresented) {
            AddTorrentEntryView(
                placement: .modal,
                onValidationError: presentAddTorrentEntryAlert
            )
            .environmentObject(store)
        }
        .sheet(isPresented: $store.isCreateTorrentSheetPresented) {
            CreateTorrentSheet()
                .environmentObject(store)
        }
        .sheet(
            isPresented: Binding(
                get: { store.inspectedTorrentID != nil },
                set: { if !$0 { store.inspectedTorrentID = nil } }
            )
        ) {
            if let torrentID = store.inspectedTorrentID {
                TorrentInspectorSheet(torrentID: torrentID)
                    .environmentObject(store)
                    .presentationBackground(.regularMaterial)
            }
        }
        .background {
            MainWindowAlertHost(
                queue: store.mainWindowAlerts,
                okTitle: L10n.string("common.ok", localeOverride: store.preferences.localeOverride),
                finderTitle: L10n.string("torrent.action.reveal_in_finder", localeOverride: store.preferences.localeOverride),
                available: store.presentedModal == nil && !store.isAddTorrentReviewWindowActive
            )
        }
    }
    
    private var onboardingRoot: some View {
        OnboardingFlowView(
            localeOverride: store.preferences.localeOverride,
            metricsMode: store.preferences.metricsMode,
            onClose: completeOnboarding
        )
        .frame(width: OnboardingWindowLayout.windowSize.width)
        // The height the window lock keeps, so SwiftUI sizes the window the
        // same way. Open-ended, it gave the window back its resizing, and
        // macOS its zoom button, on every animation frame (macOS 26).
        .frame(minHeight: onboardingContentHeight, maxHeight: onboardingContentHeight ?? .infinity)
        .overlay {
            OnboardingWindowSizeLock(
                onWindowClose: completeOnboarding,
                onContentHeightChange: { onboardingContentHeight = $0 }
            )
            .allowsHitTesting(false)
        }
        .background(Colors.backgroundWindow)
        .containerBackground(Colors.backgroundWindow, for: .window)
        .environment(\.locale, L10n.locale(for: store.preferences.localeOverride))
        .shatlTypographyProfile(localeOverride: store.preferences.localeOverride)
    }
    
    private var allowsBottomStatusPanel: Bool {
        stage == .list && currentStage == .list && displayedDropOffer == nil
        && !store.showsUpdateMessage && !store.isRestoringSession
        && !store.torrentRowIDs(matching: searchText).isEmpty
    }
    
    @ViewBuilder
    private var contentView: some View {
        ZStack(alignment: .topLeading) {
            switch stage {
            case .loadingSession, .sessionLoadFailure:
                SessionLoadBlockingView(
                    issue: displayedSessionLoadIssue,
                    localeOverride: store.preferences.localeOverride
                )
                .transition(stageTransition)
            case .empty:
                ZStack {
                    // Keep the empty view mounted so its native text field
                    // can resign focus before the rest of the view fades.
                    MainEmptyStateView(
                        isDragInProgress: displayedDropOffer != nil,
                        onEntryValidationError: presentAddTorrentEntryAlert
                    )
                    .opacity(store.showsUpdateMessage ? 0 : 1)
                    .allowsHitTesting(!store.showsUpdateMessage)
                    .accessibilityHidden(store.showsUpdateMessage)
                    
                    if store.showsUpdateMessage {
                        ScrollView {
                            UpdateNoticeView()
                                .padding(24)
                        }
                        .defaultScrollAnchor(.center, for: .alignment)
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(stageTransition)
                        .zIndex(1)
                    }
                }
                .animation(Motion.mainContentMode, value: store.showsUpdateMessage)
                .transition(stageTransition)
                .zIndex(1)
            case .list:
                TorrentListViewport(
                    searchText: searchText,
                    onRemoveSelected: presentToolbarRemovalDialog
                )
                .transition(stageTransition)
                .zIndex(0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    
    /// A drop is taken where the add button would work: over the list or
    /// the empty list. With the add window open, it waits there.
    
    private var sidebarFilterCounts: [TorrentSidebarFilter: Int] {
        var result: [TorrentSidebarFilter: Int] = [:]
        for filter in TorrentSidebarFilter.allCases {
            if filter == .all {
                result[filter] = store.torrentRowIDs.count
            } else {
                result[filter] = store.torrentRowIDs.reduce(into: 0) { count, id in
                    if let record = store.torrentRecord(for: id), filter.matches(record) {
                        count += 1
                    }
                }
            }
        }
        return result
    }
    
    private var acceptsDrops: Bool {
        (stage == .list || stage == .empty) && store.acceptsDraggedDownloads
    }
    
    private var displayedDropOffer: DraggedDownloadOffer? {
#if DEBUG
        return dropOffer ?? store.debugDropOfferPreview
#else
        return dropOffer
#endif
    }
    
    /// A drop leaves the app it came from in front, Finder or a browser:
    /// the window comes forward first, as it does for a file opened from
    /// Finder, or the add window would open behind that app.
    private func takeDrop(_ downloads: [DraggedDownload]) {
        showDropOffer(nil, afterDelay: false)
        NSApp.activate()
        store.addDraggedDownloads(downloads)
    }
    
    private func showDropOffer(_ offer: DraggedDownloadOffer?) {
        showDropOffer(offer, afterDelay: true)
    }
    
    /// The drop screen comes at once and goes after a moment, unless the
    /// drag is back by then; a release takes it away at once.
    private func showDropOffer(_ offer: DraggedDownloadOffer?, afterDelay: Bool) {
        dropExitTask?.cancel()
        dropExitTask = nil
        
        guard offer == nil, afterDelay else {
            dropOffer = offer
            return
        }
        
        dropExitTask = Task { @MainActor in
            try? await Task.sleep(for: Motion.dropScreenExitDelay)
            guard !Task.isCancelled else { return }
            dropOffer = nil
        }
    }
    
    private var stageTransition: AnyTransition {
        reduceMotion ? .opacity : Motion.mainContent
    }
    
    /// The only place the stage changes, always in one transaction with one
    /// animation; a newer target cancels a change still waiting.
    private func updateDisplayedStage(to targetStage: MainWindowStage) {
        stageChangeTask?.cancel()
        stageChangeTask = nil
        
        guard let displayedStage else {
            // The first stage appears as it is, without a transition.
            self.displayedStage = targetStage
            return
        }
        
        switch MainWindowStageStep.step(from: displayedStage, to: targetStage) {
        case .stay:
            break
        case .switchNow(let stage):
            showStage(stage)
        case .switchAfterCardRemoval(let stage):
            stageChangeTask = Task {
                do {
                    try await Task.sleep(for: .seconds(Motion.cardListMutationDuration))
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                showStage(stage)
            }
        }
    }
    
    private func showStage(_ stage: MainWindowStage) {
        withAnimation(Motion.mainContentMode) {
            displayedStage = stage
        }
    }
    
    private var restoreStatusTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .move(edge: .top).combined(with: .opacity)
    }
    
    private func updateRestoreStatus(isRestoringSession: Bool) {
        if isRestoringSession {
            beginRestoreStatusDelay()
        } else {
            hideRestoreStatusOnceRead()
        }
    }
    
    private func beginRestoreStatusDelay() {
        restoreStatusTask?.cancel()
        guard !showsRestoreStatus else { return }
        
        restoreStatusTask = Task {
            do {
                try await Task.sleep(for: .seconds(SessionRestoreStatusTiming.revealDelay))
            } catch {
                return
            }
            
            guard !Task.isCancelled,
                  store.isRestoringSession,
                  store.hasLoadedInitialSession,
                  store.sessionLoadIssue == nil else {
                return
            }
            
            restoreStatusShownAt = Date()
            setRestoreStatusVisible(true)
        }
    }
    
    private func hideRestoreStatusOnceRead() {
        restoreStatusTask?.cancel()
        guard showsRestoreStatus else {
            restoreStatusShownAt = nil
            return
        }
        
        let visibleFor = restoreStatusShownAt.map { Date().timeIntervalSince($0) } ?? 0
        let remaining = SessionRestoreStatusTiming.remainingVisibility(visibleFor: visibleFor)
        restoreStatusTask = Task {
            if remaining > 0 {
                do {
                    try await Task.sleep(for: .seconds(remaining))
                } catch {
                    return
                }
            }
            
            guard !Task.isCancelled else { return }
            restoreStatusShownAt = nil
            setRestoreStatusVisible(false)
        }
    }
    
#if DEBUG
    /// Plays the message as a launch whose preparation takes three seconds:
    /// it appears after the reveal delay and leaves once read.
    private func previewRestoreStatusForDebug() {
        restoreStatusTask?.cancel()
        restoreStatusTask = Task {
            let preparation: TimeInterval = 3
            do {
                if !showsRestoreStatus {
                    try await Task.sleep(for: .seconds(SessionRestoreStatusTiming.revealDelay))
                    restoreStatusShownAt = Date()
                    setRestoreStatusVisible(true)
                }
                try await Task.sleep(for: .seconds(preparation - SessionRestoreStatusTiming.revealDelay))
            } catch {
                return
            }
            hideRestoreStatusOnceRead()
        }
    }
#endif
    
    private func setRestoreStatusVisible(_ isVisible: Bool) {
        withAnimation(Motion.sessionRestoreStatusBar) {
            showsRestoreStatus = isVisible
        }
    }
    
    private func updateSessionPersistenceMessage(to newIssue: SessionPersistenceIssue?) {
        // A successful Check Again hides the bar itself after the minimum busy time.
        if newIssue == nil, isCheckingSessionPersistence { return }
        
        if displayedSessionPersistenceIssue == nil, newIssue != nil {
            isCheckingSessionPersistence = false
        }
        
        // Only appearing and disappearing animate; a new text stays in place.
        if (displayedSessionPersistenceIssue == nil) != (newIssue == nil) {
            withAnimation(Motion.sessionRestoreStatusBar) {
                displayedSessionPersistenceIssue = newIssue
            }
        } else {
            displayedSessionPersistenceIssue = newIssue
        }
        
        // VoiceOver reads alerts on its own, but not an inline line message.
        if let newIssue {
            let locale = store.preferences.localeOverride
            AccessibilityNotification.Announcement(
                "\(newIssue.title(localeOverride: locale)). \(newIssue.message(localeOverride: locale))"
            ).post()
        }
    }
    
    private func sessionPersistenceMessageBar(for issue: SessionPersistenceIssue) -> some View {
        let locale = store.preferences.localeOverride
        var buttons: [LineMessageBarButton] = []
        if issue.offersRecheck {
            buttons.append(LineMessageBarButton(
                title: L10n.string("session.persistence.line.check_again", localeOverride: locale),
                busyTitle: L10n.string("session.persistence.line.checking", localeOverride: locale),
                isBusy: isCheckingSessionPersistence,
                action: checkSessionPersistenceAgain
            ))
        }
        buttons.append(LineMessageBarButton(
            title: L10n.string("session.persistence.line.hide", localeOverride: locale),
            action: { store.hideSessionPersistenceIssue() }
        ))
        return LineMessageBar(title: issue.title(localeOverride: locale),
                              message: issue.message(localeOverride: locale), buttons: buttons)
    }
    
    /// Removal failures use the same message layout as the other notices.
    private func originalTorrentRemovalBar(_ notice: OriginalTorrentRemovalNotice) -> some View {
        let locale = store.preferences.localeOverride
        var buttons = [LineMessageBarButton]()
        if let url = notice.revealURL {
            buttons.append(LineMessageBarButton(
                title: L10n.string("original_removal.reveal", localeOverride: locale),
                action: {
                    guard store.originalTorrentRemovalNotices.first == notice else { return }
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            ))
        }
        buttons.append(LineMessageBarButton(
            title: L10n.string("original_removal.close", localeOverride: locale),
            action: { store.dismissOriginalTorrentRemovalNotice(notice) }
        ))
        return LineMessageBar(title: notice.title(locale: locale), message: notice.message(locale: locale), buttons: buttons)
    }
    
    private var haloSpeedNoticeBar: some View {
        LineMessageBar(
            title: L10n.string("halo_notice.title", localeOverride: store.preferences.localeOverride),
            message: L10n.string("halo_notice.message", localeOverride: store.preferences.localeOverride),
            buttons: Self.haloSpeedNoticeButtons(
                localeOverride: store.preferences.localeOverride,
                dismiss: { store.dismissHaloSpeedNotice() },
                switchToOrbit: { store.setPerformanceProfile(.balanced) },
                stopShowing: { store.stopShowingHaloSpeedNotice() }
            )
        )
    }
    
    /// Kept apart so a test can measure them in every language.
    static func haloSpeedNoticeButtons(
        localeOverride: LocaleOverride,
        dismiss: @escaping () -> Void = {},
        switchToOrbit: @escaping () -> Void = {},
        stopShowing: @escaping () -> Void = {}
    ) -> [LineMessageBarButton] {
        [
            LineMessageBarButton(
                title: L10n.string("halo_notice.got_it", localeOverride: localeOverride),
                action: dismiss
            ),
            LineMessageBarButton(
                title: L10n.string("halo_notice.switch_to_orbit", localeOverride: localeOverride),
                action: switchToOrbit
            ),
            LineMessageBarButton(
                title: L10n.string("halo_notice.never_show", localeOverride: localeOverride),
                action: stopShowing
            ),
        ]
    }
    
    private func checkSessionPersistenceAgain() {
        guard !isCheckingSessionPersistence else { return }
        isCheckingSessionPersistence = true
        
        Task {
            let clock = ContinuousClock()
            let startedAt = clock.now
            await store.recheckSessionPersistence()
            
            // The check takes milliseconds; a minimum busy time avoids a flicker.
            let remaining = Motion.busyButtonMinimumDuration - startedAt.duration(to: clock.now)
            if remaining > .zero {
                try? await Task.sleep(for: remaining)
            }
            
            if store.sessionPersistenceIssue == nil {
                // The bar leaves while its button still reads "Checking…".
                withAnimation(Motion.sessionRestoreStatusBar) {
                    displayedSessionPersistenceIssue = nil
                }
            } else {
                isCheckingSessionPersistence = false
            }
        }
    }
    
    private func presentAddTorrentEntryAlert(_ errorState: TorrentErrorState) {
        store.mainWindowAlerts.acceptInput(title: errorState.title, message: errorState.message)
    }
    
    private func presentToolbarRemovalDialog() {
        TorrentSelectionActions.presentRemovalChoice(in: store)
    }
    
    private func completeOnboarding() {
        store.completeOnboarding()
    }
    
    private func requestNativeNotificationAuthorizationIfNeeded() {
        guard let notificationAuthorization, !didRequestNativeNotificationAuthorization else { return }
        
        didRequestNativeNotificationAuthorization = true
        Task {
            _ = await notificationAuthorization.requestNativeAuthorization()
        }
    }
    
}

private struct ToolbarButton: View {
    let title: String
    let systemImage: String
    var role: ButtonRole?
    let isDisabled: Bool
    let action: () -> Void
    
    var body: some View {
        Button(role: role, action: action) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: systemImage)
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .disabled(isDisabled)
        .animation(Motion.toolbarState, value: isDisabled)
        .animation(Motion.toolbarSymbolReplace, value: systemImage)
    }
}

/// Only a visible, active main window can acquire a presentation.
private struct MainWindowAlertHost: NSViewRepresentable {
    let queue: MainWindowAlertQueue
    let okTitle: String
    let finderTitle: String
    let available: Bool
    
    func makeNSView(context: Context) -> Reader { Reader() }
    
    func updateNSView(_ view: Reader, context: Context) {
        view.configure(self)
    }
    
    static func dismantleNSView(_ view: Reader, coordinator: ()) {
        view.detach()
    }
    
    final class Reader: NSView {
        private var host: MainWindowAlertHost?
        private var subscription: AnyCancellable?
        private var active: (id: UUID, alert: NSAlert)?
        private var escapeMonitor: Any?
        private var scheduled = false
        private var checkingFinderPresentationID: UUID?
        private var pendingFinderPresentationID: UUID?
        
        func configure(_ value: MainWindowAlertHost) {
            let changed = host?.queue !== value.queue
            let becameAvailable = host?.available != true && value.available
            if changed {
                interrupt()
                TorrentRemovalDialogPresenter.unregisterMainWindow(self, for: host?.queue)
                subscription = value.queue.needsPresentation.sink { [weak self] in self?.schedule() }
            }
            host = value
            if changed { TorrentRemovalDialogPresenter.registerMainWindow(self, for: value.queue) }
            if changed || becameAvailable { schedule() }
        }
        
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow !== window {
                NotificationCenter.default.removeObserver(self)
                interrupt()
            }
            super.viewWillMove(toWindow: newWindow)
        }
        
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            let center = NotificationCenter.default
            for name in [NSWindow.willCloseNotification, NSWindow.willMiniaturizeNotification] {
                center.addObserver(self, selector: #selector(interrupt), name: name, object: window)
            }
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didEndSheetNotification,
                         NSWindow.didDeminiaturizeNotification, NSWindow.didChangeOcclusionStateNotification] {
                center.addObserver(self, selector: #selector(windowChanged), name: name, object: window)
            }
            center.addObserver(self, selector: #selector(interrupt), name: NSApplication.willHideNotification, object: nil)
            center.addObserver(self, selector: #selector(returned), name: NSApplication.didBecomeActiveNotification, object: nil)
            center.addObserver(self, selector: #selector(windowChanged), name: NSApplication.didUnhideNotification, object: nil)
            schedule()
        }
        
        func detach() {
            NotificationCenter.default.removeObserver(self)
            subscription = nil
            interrupt()
            TorrentRemovalDialogPresenter.unregisterMainWindow(self, for: host?.queue)
            host = nil
        }
        
        isolated deinit { detach() }
        
        @objc private func returned() {
            pendingFinderPresentationID = nil
            schedule()
        }
        
        @objc private func windowChanged() {
            if window?.isVisible != true { interrupt() }
            else { schedule() }
        }
        
        private func clearActive() {
            if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
            escapeMonitor = nil
            active = nil
        }
        
        @objc private func interrupt() {
            checkingFinderPresentationID = nil
            pendingFinderPresentationID = nil
            guard let active else { return }
            host?.queue.interrupt(active.id)
            clearActive()
            let sheet = active.alert.window
            sheet.sheetParent?.endSheet(sheet, returnCode: .abort)
        }
        
        private func schedule() {
            guard !scheduled, active == nil else { return }
            scheduled = true
            // Let AppKit detach the previous sheet before acquiring another ID.
            Task { @MainActor [weak self] in
                self?.scheduled = false
                self?.presentIfReady()
            }
        }
        
        private func presentIfReady() {
            guard active == nil, checkingFinderPresentationID == nil, pendingFinderPresentationID == nil,
                  let host, host.available,
                  NSApp.isActive, !NSApp.isHidden, let window, window.isVisible,
                  !window.isMiniaturized, window.isKeyWindow, window.attachedSheet == nil,
                  let item = host.queue.present() else { return }
            
            let alert = NSAlert()
            alert.messageText = item.title
            alert.informativeText = item.message
            let ok = alert.addButton(withTitle: host.okTitle)
            if item.warning?.revealURL != nil { alert.addButton(withTitle: host.finderTitle) }
            let id = item.id
            active = (id, alert)
            if item.warning != nil {
                let shownAt = ProcessInfo.processInfo.systemUptime
                escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard event.keyCode == 53, self?.active?.id == id,
                          event.window === alert.window, alert.window.isKeyWindow else { return event }
                    if MainWindowAlertQueue.acceptsEscape(
                        repeated: event.isARepeat, timestamp: event.timestamp, shownAt: shownAt
                    ) {
                        ok.performClick(nil)
                    }
                    return nil
                }
            }
            alert.beginSheetModal(for: window) { [weak self] response in
                self?.finished(id, response: response)
            }
        }
        
        private func finished(_ id: UUID, response: NSApplication.ModalResponse) {
            guard active?.id == id, let host else { return }
            clearActive()
            guard let window, window.isVisible, !window.isMiniaturized, !NSApp.isHidden else {
                host.queue.interrupt(id)
                return
            }
            switch response {
            case .alertFirstButtonReturn:
                host.queue.respond(to: id, with: .ok)
                schedule()
            case .alertSecondButtonReturn:
                guard let warning = host.queue.firstWarning else { return }
                let urls = host.queue.respond(to: id, with: .finder)
                guard !urls.isEmpty else { return }
                checkingFinderPresentationID = id
                Task { @MainActor [weak self, weak window] in
                    let checked = await warning.confirmedLocations(urls)
                    guard let self, self.checkingFinderPresentationID == id else { return }
                    self.checkingFinderPresentationID = nil
                    guard !checked.isEmpty, let window, self.window === window, window.isVisible,
                          !window.isMiniaturized, window.isKeyWindow, window.attachedSheet == nil,
                          self.host?.available == true, NSApp.isActive, !NSApp.isHidden else {
                        self.schedule()
                        return
                    }
                    self.pendingFinderPresentationID = id
                    withExtendedLifetime(warning) {
                        NSWorkspace.shared.activateFileViewerSelecting(checked)
                    }
                    // Finder may leave Shatl active without an activation notification.
                    try? await Task.sleep(for: .milliseconds(800))
                    guard self.pendingFinderPresentationID == id, NSApp.isActive else { return }
                    self.returned()
                }
            default:
                host.queue.interrupt(id)
            }
        }
    }
}

private struct TorrentInspectorSheet: View {
    enum Tab: String, CaseIterable, Identifiable {
        case files
        case trackers
        case peers
        
        var id: String { rawValue }
        
        var titleKey: LocalizedStringKey {
            switch self {
            case .files: "inspector.tab.files"
            case .trackers: "inspector.tab.trackers"
            case .peers: "inspector.tab.peers"
            }
        }
    }
    
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    
    let torrentID: UUID
    
    @State private var selectedTab: Tab = .files
    @State private var files: [TorrentLiveFile] = []
    @State private var trackers: [TorrentLiveTracker] = []
    @State private var peers: [TorrentLivePeer] = []
    @State private var newTrackerURL = ""
    
    private var torrentTitle: String {
        store.inspectedTorrentTitle
    }
    
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(torrentTitle)
                    .shatlTypography(Typography.bodyMedium)
                    .foregroundStyle(Colors.typographyPrimary)
                    .lineLimit(1)
                
                Spacer()
                
                Picker("", selection: $selectedTab) {
                    ForEach(Tab.allCases) { tab in
                        Text(tab.titleKey).tag(tab)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 260)
                
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Colors.typographySecondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            
            Divider()
                .opacity(0)
            Group {
                switch selectedTab {
                case .files:
                    filesTab
                case .trackers:
                    trackersTab
                case .peers:
                    peersTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 640, height: 420)
        .scrollContentBackground(.hidden)
        .background(store.preferences.usesTranslucentInterface ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(Colors.backgroundWindow))
        .task(id: torrentID) {
            await reloadData()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1500))
                if Task.isCancelled { break }
                await reloadData()
            }
        }
    }
    
    @ViewBuilder
    private var filesTab: some View {
        if files.isEmpty {
            ContentUnavailableView {
                Label("inspector.files.empty", systemImage: "doc.on.doc")
            }
        } else {
            List(files) { file in
                HStack(spacing: 10) {
                    Toggle("", isOn: Binding(
                        get: { file.isSelected },
                        set: { enabled in
                            Task {
                                if await store.setFileSelected(enabled, at: file.index, id: torrentID) {
                                    await reloadData()
                                }
                            }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                    
                    VStack(alignment: .leading, spacing: 3) {
                        Text(file.relativePath)
                            .shatlTypography(Typography.bodyRegular)
                            .foregroundStyle(file.isSelected ? Colors.typographyPrimary : Colors.typographySecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        
                        ProgressView(value: file.progress)
                            .controlSize(.mini)
                    }
                    
                    Spacer(minLength: 8)
                    
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(ByteCountFormatter.string(fromByteCount: file.totalBytes, countStyle: .file))
                            .shatlTypography(Typography.captionRegular)
                            .foregroundStyle(Colors.typographySecondary)
                            .monospacedDigit()
                        
                        Text("\(Int((file.progress * 100).rounded()))%")
                            .shatlTypography(Typography.captionRegular)
                            .foregroundStyle(Colors.typographyTertiary)
                            .monospacedDigit()
                    }
                }
                .padding(.vertical, 2)
            }
            .listStyle(.inset)
        }
    }
    
    private var trackersTab: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField(LocalizedStringKey("inspector.trackers.placeholder"), text: $newTrackerURL)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        addTrackerAction()
                    }
                
                Button("inspector.trackers.add") {
                    addTrackerAction()
                }
                .disabled(newTrackerURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                
                Button("inspector.trackers.reannounce") {
                    Task {
                        _ = await store.reannounce(id: torrentID)
                        await reloadData()
                    }
                }
            }
            .padding(12)
            
            Divider()
                .opacity(0)
            if trackers.isEmpty {
                ContentUnavailableView {
                    Label("inspector.trackers.empty", systemImage: "antenna.radiowaves.left.and.right")
                }
            } else {
                List(trackers) { tracker in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(tracker.isWorking ? Color.green : Color.orange)
                            .frame(width: 8, height: 8)
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tracker.url)
                                .shatlTypography(Typography.bodyRegular)
                                .foregroundStyle(Colors.typographyPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            
                            if let message = tracker.message, !message.isEmpty {
                                Text(message)
                                    .shatlTypography(Typography.captionRegular)
                                    .foregroundStyle(Colors.typographySecondary)
                                    .lineLimit(1)
                            } else if tracker.isWorking {
                                Text("inspector.trackers.working")
                                    .shatlTypography(Typography.captionRegular)
                                    .foregroundStyle(Colors.typographySecondary)
                            }
                        }
                        
                        Spacer()
                        
                        if let seeds = tracker.seeds, let peersCount = tracker.peers {
                            Text("S: \(seeds) · P: \(peersCount)")
                                .shatlTypography(Typography.captionRegular)
                                .foregroundStyle(Colors.typographySecondary)
                                .monospacedDigit()
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.inset)
            }
        }
    }
    
    @ViewBuilder
    private var peersTab: some View {
        if peers.isEmpty {
            ContentUnavailableView {
                Label("inspector.peers.empty", systemImage: "person.2")
            }
        } else {
            List(peers) { peer in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(peer.endpoint)
                                .shatlTypography(Typography.bodyRegular)
                                .foregroundStyle(Colors.typographyPrimary)
                                .monospacedDigit()
                            
                            if peer.isEncrypted {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(Colors.typographySecondary)
                            }
                            
                            Text(peer.isSeed ? "inspector.peers.seed" : "inspector.peers.peer")
                                .shatlTypography(Typography.captionRegular)
                                .foregroundStyle(Colors.typographySecondary)
                        }
                        
                        if !peer.client.isEmpty {
                            Text(peer.client)
                                .shatlTypography(Typography.captionRegular)
                                .foregroundStyle(Colors.typographyTertiary)
                                .lineLimit(1)
                        }
                    }
                    
                    Spacer()
                    
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(Int((peer.progress * 100).rounded()))%")
                            .shatlTypography(Typography.captionRegular)
                            .foregroundStyle(Colors.typographySecondary)
                            .monospacedDigit()
                        
                        HStack(spacing: 8) {
                            if peer.downloadSpeedBytesPerSecond > 0 {
                                Text("↓ \(ByteCountFormatter.string(fromByteCount: peer.downloadSpeedBytesPerSecond, countStyle: .file))/s")
                                    .shatlTypography(Typography.captionRegular)
                                    .foregroundStyle(Colors.typographySecondary)
                                    .monospacedDigit()
                            }
                            if peer.uploadSpeedBytesPerSecond > 0 {
                                Text("↑ \(ByteCountFormatter.string(fromByteCount: peer.uploadSpeedBytesPerSecond, countStyle: .file))/s")
                                    .shatlTypography(Typography.captionRegular)
                                    .foregroundStyle(Colors.typographySecondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .listStyle(.inset)
        }
    }
    
    private func addTrackerAction() {
        let trimmed = newTrackerURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        newTrackerURL = ""
        Task {
            _ = await store.addTracker(url: trimmed, id: torrentID)
            await reloadData()
        }
    }
    
    private func reloadData() async {
        async let fetchedFiles = store.inspectLiveFiles(id: torrentID)
        async let fetchedTrackers = store.inspectTrackers(id: torrentID)
        async let fetchedPeers = store.inspectPeers(id: torrentID)
        files = await fetchedFiles
        trackers = await fetchedTrackers
        peers = await fetchedPeers
    }
}

private struct CreateTorrentSheet: View {
    enum PieceSizeOption: Int32, CaseIterable, Identifiable {
        case auto = 0
        case kb256 = 262_144
        case kb512 = 524_288
        case mb1 = 1_048_576
        case mb2 = 2_097_152
        case mb4 = 4_194_304
        case mb8 = 8_388_608
        case mb16 = 16_777_216
        
        var id: Int32 { rawValue }
        
        var title: String {
            switch self {
            case .auto: L10n.string("create_torrent.piece_size.auto")
            case .kb256: "256 KB"
            case .kb512: "512 KB"
            case .mb1: "1 MB"
            case .mb2: "2 MB"
            case .mb4: "4 MB"
            case .mb8: "8 MB"
            case .mb16: "16 MB"
            }
        }
    }
    
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    
    @State private var sourceURL: URL?
    @State private var trackersText = ""
    @State private var pieceSize: PieceSizeOption = .auto
    @State private var isPrivate = false
    @State private var comment = ""
    @State private var seedImmediately = true
    @State private var isCreating = false
    @State private var progress: Double = 0
    @State private var errorMessage: String?
    
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("create_torrent.title")
                    .shatlTypography(Typography.bodyMedium)
                    .foregroundStyle(Colors.typographyPrimary)
                
                Spacer()
                
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Colors.typographySecondary)
                }
                .buttonStyle(.plain)
                .disabled(isCreating)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            
            Divider()
                .opacity(0)
            Form {
                Section("create_torrent.source.label") {
                    HStack(spacing: 8) {
                        Text(sourceURL?.path ?? L10n.string("create_torrent.source.placeholder"))
                            .shatlTypography(Typography.bodyRegular)
                            .foregroundStyle(sourceURL == nil ? Colors.typographyTertiary : Colors.typographyPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        
                        Button("create_torrent.source.choose_folder") {
                            pickSource(canChooseDirectories: true, canChooseFiles: false)
                        }
                        .disabled(isCreating)
                        
                        Button("create_torrent.source.choose_file") {
                            pickSource(canChooseDirectories: false, canChooseFiles: true)
                        }
                        .disabled(isCreating)
                    }
                }
                
                Section("create_torrent.trackers.label") {
                    TextEditor(text: $trackersText)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(height: 76)
                        .disabled(isCreating)
                }
                
                Section {
                    Picker("create_torrent.piece_size.label", selection: $pieceSize) {
                        ForEach(PieceSizeOption.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .disabled(isCreating)
                    
                    TextField(LocalizedStringKey("create_torrent.comment.placeholder"), text: $comment)
                        .disabled(isCreating)
                    
                    Toggle("create_torrent.private", isOn: $isPrivate)
                        .disabled(isCreating)
                    
                    Toggle("create_torrent.seed_immediately", isOn: $seedImmediately)
                        .disabled(isCreating)
                }
            }
            .formStyle(.grouped)
            
            if isCreating {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("create_torrent.hashing")
                            .shatlTypography(Typography.captionRegular)
                            .foregroundStyle(Colors.typographySecondary)
                        Spacer()
                        Text("\(Int((progress * 100).rounded()))%")
                            .shatlTypography(Typography.captionRegular)
                            .foregroundStyle(Colors.typographySecondary)
                            .monospacedDigit()
                    }
                    ProgressView(value: progress)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 10)
            } else if let errorMessage {
                Text(errorMessage)
                    .shatlTypography(Typography.captionRegular)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 10)
            }
            
            Divider()
                .opacity(0)
            HStack {
                Spacer()
                Button("create_torrent.button.cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isCreating)
                
                Button("create_torrent.button.create") {
                    chooseSaveLocationAndCreate()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(sourceURL == nil || isCreating)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 540, height: 530)
        .scrollContentBackground(.hidden)
        .background(store.preferences.usesTranslucentInterface ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(Colors.backgroundWindow))
    }
    
    private func pickSource(canChooseDirectories: Bool, canChooseFiles: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = canChooseDirectories
        panel.canChooseFiles = canChooseFiles
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK {
            sourceURL = panel.url
            errorMessage = nil
        }
    }
    
    private func chooseSaveLocationAndCreate() {
        guard let sourceURL else { return }
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [.init(filenameExtension: "torrent") ?? .data]
        savePanel.nameFieldStringValue = sourceURL.lastPathComponent + ".torrent"
        savePanel.directoryURL = sourceURL.deletingLastPathComponent()
        
        guard savePanel.runModal() == .OK, let outputURL = savePanel.url else { return }
        
        let trackers = trackersText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        
        let trimmedComment = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        let options = TorrentCreationOptions(
            sourceURL: sourceURL,
            outputTorrentURL: outputURL,
            trackerURLs: trackers,
            pieceSizeBytes: pieceSize.rawValue,
            isPrivate: isPrivate,
            comment: trimmedComment.isEmpty ? nil : trimmedComment
        )
        
        isCreating = true
        progress = 0
        errorMessage = nil
        
        Task {
            let sourceAccess = sourceURL.startAccessingSecurityScopedResource()
            let outputAccess = outputURL.startAccessingSecurityScopedResource()
            defer {
                if sourceAccess { sourceURL.stopAccessingSecurityScopedResource() }
                if outputAccess { outputURL.stopAccessingSecurityScopedResource() }
            }
            do {
                try await store.createTorrent(
                    options: options,
                    startSeedingImmediately: seedImmediately
                ) { value in
                    progress = value
                }
                isCreating = false
                dismiss()
            } catch let engineError as TorrentEngineError {
                isCreating = false
                errorMessage = engineError.debugReason ?? engineError.localizedDescription
            } catch {
                isCreating = false
                errorMessage = error.localizedDescription
            }
        }
    }
}


private struct ITorSidebarView: View {
    @Binding var selectedFilter: TorrentSidebarFilter
    let localeOverride: LocaleOverride
    let usesTranslucentInterface: Bool
    let counts: [TorrentSidebarFilter: Int]
    let onCreateTorrent: () -> Void
    let onOpenSettings: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Spacer()
                .frame(height: 36)
            ForEach(TorrentSidebarFilter.allCases) { filter in
                ITorSidebarRow(
                    title: filter.title(localeOverride: localeOverride),
                    systemImage: filter.systemImage,
                    count: counts[filter] ?? 0,
                    isSelected: selectedFilter == filter
                )
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        selectedFilter = filter
                    }
                }
            }
            Spacer(minLength: 8)
            Button(action: onCreateTorrent) {
                HStack(spacing: 9) {
                    Image(systemName: "plus.square.on.square")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                    Text(L10n.string("menu.create_torrent", localeOverride: localeOverride, defaultValue: "Создать торрент…"))
                        .font(.system(size: 13))
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6.5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary.opacity(0.85))
            Button(action: onOpenSettings) {
                HStack(spacing: 9) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                    Text(L10n.string("menu.settings", localeOverride: localeOverride, defaultValue: "Настройки…"))
                        .font(.system(size: 13))
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6.5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary.opacity(0.85))
        }
        .padding(.top, 8)
        .padding(.bottom, 10)
        .padding(.horizontal, 8)
        .frame(width: 204)
        .frame(maxHeight: .infinity)
        
    }
}

private struct ITorSidebarRow: View {
    let title: String
    let systemImage: String
    let count: Int
    let isSelected: Bool
    @State private var isHovered = false
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: systemImage)
                .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.blue : Color.blue.opacity(0.9))
                .frame(width: 18)
            Text(title)
                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(isSelected ? .primary : (isHovered ? Color.primary.opacity(0.92) : Color.primary.opacity(0.78)))
            Spacer(minLength: 4)
            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.primary.opacity(isSelected ? 0.14 : 0.06)))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6.5)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? Color.primary.opacity(0.14) : (isHovered ? Color.primary.opacity(0.07) : Color.clear))
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) { isHovered = hovering }
        }
    }
}
