import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private enum Phase { case idle, recording, processing }
    private enum RecordingMode { case hold, toggle }

    private let appState = AppState()
    private let hud = HUD()
    private let recorder = AudioRecorder()
    private let hotkey = HotkeyMonitor()
    private let transcriber = Transcriber(modelName: Settings.modelName)

    private var statusItem: NSStatusItem!
    private var menuPopover: MenuPopoverController?
    private lazy var windowController = MainWindowController(state: appState)
    private lazy var aboutController = AboutWindowController(state: appState)

    private var phase: Phase = .idle
    private var recordingMode: RecordingMode = .hold
    private var streamingActive = false
    private var recordingLimitTimer: Timer?
    /// Recording stopped at the limit: the text is not inserted into another window but placed on the clipboard.
    private var deliverToClipboardOnly = false
    private var microphoneLost = false
    private var hotkeyRetryTimer: Timer?
    private var hotkeyAvailable = false
    private var permissionsTimer: Timer?
    private var statusAnimationTimer: Timer?
    private var animationTick: CGFloat = 0
    private var lastPermissions: (mic: Bool, keyboard: Bool, accessibility: Bool) = (false, false, false)

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppLog.prepare()
        if Bundle.main.bundleURL.pathExtension != "app" {
            NSApp.applicationIconImage = BrandRenderer.appIconImage(size: 512)
        }

        wireAppState()
        MainMenu.install(state: appState)
        setupStatusItem()
        setupAudio()
        setupHotkey()
        watchSystemWake()
        checkPermissions()

        transcriber.onStatusChange = { [weak self] status in
            DispatchQueue.main.async {
                guard let self else { return }
                self.appState.modelStatus = status
                self.refreshStatusItem()
                if status == .ready {
                    self.hud.show(.message(self.appState.l10n.hudReady), autoHideAfter: 2)
                }
            }
        }
        // Load the model ahead of time so the first dictation does not wait.
        Task.detached(priority: .userInitiated) { [transcriber] in
            await transcriber.prepare()
        }

        // At login the app starts quietly: no window and no Dock icon, dictation already works.
        // If not every permission is granted the window is still needed, otherwise the user would not learn what is missing.
        if Self.launchedAsLoginItem(), appState.allPermissionsGranted {
            log("started at login — staying in the background")
            AppPresence.hideFromDock()
        } else {
            windowController.show(tab: .dictation)
        }
    }

    /// The system asks to launch the app as a login item (not the user double-clicking it).
    private static func launchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == AEEventID(kAEOpenApplication)
            && event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    private func wireAppState() {
        appState.modelStatus = transcriber.status
        appState.hotkeyConnected = hotkeyAvailable
        appState.refreshPermissions()

        appState.onToggleDictation = { [weak self] in self?.toggleDictationFromUI() }
        appState.onCancelDictation = { [weak self] in self?.cancelRecording() }
        appState.onOpenMainWindow = { [weak self] tab in self?.windowController.show(tab: tab) }
        appState.onOpenAbout = { [weak self] in self?.aboutController.show() }
        appState.onOpenPrivacyPane = { [weak self] pane in self?.openPrivacyPane(pane) }
        appState.onOpenModelsFolder = { NSWorkspace.shared.open(Settings.modelsDirectory) }
        appState.onOpenLogFile = { [weak self] in self?.openLogFile() }
        appState.onReconnectHotkey = { [weak self] in self?.installHotkey(notifyOnFailure: true) }
        appState.onTestInsert = { [weak self] in
            guard let self else { return }
            TextInserter.insert(self.appState.l10n.testInsertSample, mode: Settings.insertMode)
        }
        appState.onRestart = { [weak self] in self?.relaunch() }
        appState.onRetryModel = { [transcriber] in
            Task.detached(priority: .userInitiated) { await transcriber.prepare() }
        }
        appState.onQuit = { NSApp.terminate(nil) }
        appState.onGoToBackground = { [weak self] in self?.goToBackground() }
        appState.onCopyText = { text in
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        }
        appState.onInsertText = { [weak self] text in
            guard let self, self.phase == .idle else { return }
            if self.deliver(text) {
                self.hud.show(.message(self.appState.l10n.hudInsertedAgain), autoHideAfter: 1)
            }
        }
        appState.onHotkeyChanged = { [weak self] in
            guard let self else { return }
            if self.phase == .recording { self.cancelRecording() }
            self.hotkey.key = Settings.hotkey
            log("dictation key: \(Settings.hotkey.rawValue)")
            self.hud.show(.message(self.appState.l10n.hudHotkeyChanged), autoHideAfter: 2)
        }
        appState.onAppLanguageChanged = { [weak self] in
            guard let self else { return }
            MainMenu.install(state: self.appState)
            self.refreshStatusItem()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            windowController.show(tab: nil)
        }
        hud.show(.message(appState.l10n.hudAlreadyRunning), autoHideAfter: 2.5)
        installHotkey(notifyOnFailure: false)
        return true
    }

    /// ⌘Q and Ctrl+Q do not quit the app: windows close, the Dock icon goes away, and dictation and the icon
    /// in the menu bar keep working. A real quit is ⌥⌘Q, "Quit" in the popover and in the icon menu.
    /// A system-initiated termination (logout, restart) bypasses this and works as before.
    private func goToBackground() {
        windowController.close()
        aboutController.close()
        AppPresence.hideFromDock()

        let connected = appState.hotkeyConnected
        log("went to the background: windows closed, Dock icon removed, key \(connected ? "connected" : "not connected")")
        if connected {
            hud.show(.message(appState.l10n.hudRunsInBackground), autoHideAfter: 2.5)
        } else {
            hud.show(.warning(appState.l10n.hudBackgroundNoKey), autoHideAfter: 3.5)
        }

        // For diagnostics: after going to the background the previous app should become active, not this one.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            let front = NSWorkspace.shared.frontmostApplication
            log("in the background: active app is \(front?.localizedName ?? "—")")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        statusAnimationTimer?.invalidate()
        hotkeyRetryTimer?.invalidate()
        permissionsTimer?.invalidate()
        recordingLimitTimer?.invalidate()
        hotkey.stop()
        if recorder.isRecording { recorder.stop() }
    }

    // MARK: - Setup

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.behavior = .removalAllowed

        menuPopover = MenuPopoverController(statusItem: statusItem, state: appState)
        refreshStatusItem()

        // The icon may not fit into an overfull menu bar; then only the app menu reminds of the app.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            if self.statusItem.button?.window == nil {
                log("menu bar icon is not shown: the menu bar is full")
            } else {
                log("menu bar icon is in place")
            }
        }
    }

    private func setupAudio() {
        recorder.onLevel = { [weak self] level in
            guard let self else { return }
            self.appState.audioMeter.push(CGFloat(level))
            self.hud.pushLevel(level)
        }
        // The microphone is gone (headphones unplugged, input changed): keep what was recorded and recognise it right away.
        recorder.onInterrupted = { [weak self] in
            guard let self, self.phase == .recording, !self.streamingActive else { return }
            self.microphoneLost = true
            self.finishRecording()
        }
    }

    private func setupHotkey() {
        hotkey.key = Settings.hotkey
        hotkey.onPress = { [weak self] in self?.handlePress() }
        hotkey.onRelease = { [weak self] duration in self?.handleRelease(duration) }
        hotkey.onCancel = { [weak self] in self?.cancelRecording() }
        hotkey.isRecording = { [weak self] in self?.phase == .recording }
        installHotkey(notifyOnFailure: false)
    }

    private func installHotkey(notifyOnFailure: Bool) {
        if hotkey.start() {
            hotkeyRetryTimer?.invalidate()
            hotkeyRetryTimer = nil
            if !hotkeyAvailable {
                hotkeyAvailable = true
                appState.hotkeyConnected = true
                log("dictation key connected: \(Settings.hotkey.rawValue)")
                hud.show(.message(appState.l10n.hudHotkeyConnected), autoHideAfter: 2)
            }
            appState.refreshPermissions()
            refreshStatusItem()
            return
        }
        if hotkeyAvailable {
            hotkeyAvailable = false
            appState.hotkeyConnected = false
            log("keyboard access lost")
        }
        if notifyOnFailure {
            hud.show(.warning(appState.l10n.hudNeedInputMonitoring), autoHideAfter: 3)
            log("no keyboard access (Input Monitoring) — waiting for permission")
        }
        appState.refreshPermissions()
        refreshStatusItem()

        // The permission can be granted after launch: try to reconnect.
        guard hotkeyRetryTimer == nil else { return }
        hotkeyRetryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else {
                    timer.invalidate()
                    return
                }
                if self.hotkey.start() {
                    timer.invalidate()
                    self.hotkeyRetryTimer = nil
                    self.hotkeyAvailable = true
                    self.appState.hotkeyConnected = true
                    self.appState.refreshPermissions()
                    log("dictation key connected (permission granted): \(Settings.hotkey.rawValue)")
                    self.hud.show(.message(self.appState.l10n.hudHotkeyConnected), autoHideAfter: 2)
                    self.refreshStatusItem()
                }
            }
        }
    }

    private func checkPermissions() {
        log("permissions — microphone: \(AudioRecorder.hasPermission ? "yes" : "no"), keyboard: \(HotkeyMonitor.hasPermission ? "yes" : "no"), accessibility: \(HotkeyMonitor.hasAccessibility ? "yes" : "no")")
        appState.refreshPermissions()

        if !AudioRecorder.hasPermission {
            Task {
                _ = await AudioRecorder.requestPermission()
                appState.refreshPermissions()
                refreshStatusItem()
            }
        }
        if !HotkeyMonitor.hasPermission {
            HotkeyMonitor.requestPermission()
        }
        if !HotkeyMonitor.hasAccessibility {
            HotkeyMonitor.requestAccessibility()
        }
        watchPermissions()
    }

    /// Permissions are granted by hand in System Settings: notice that without a restart.
    private func watchPermissions() {
        guard permissionsTimer == nil else { return }
        lastPermissions = (AudioRecorder.hasPermission, HotkeyMonitor.hasPermission, HotkeyMonitor.hasAccessibility)
        permissionsTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else {
                    timer.invalidate()
                    return
                }
                let current = (AudioRecorder.hasPermission, HotkeyMonitor.hasPermission, HotkeyMonitor.hasAccessibility)
                if current == self.lastPermissions { return }
                self.lastPermissions = current
                self.appState.refreshPermissions()
                log("permissions changed — microphone: \(current.0 ? "yes" : "no"), keyboard: \(current.1 ? "yes" : "no"), accessibility: \(current.2 ? "yes" : "no")")

                if current.0, current.1, current.2 {
                    timer.invalidate()
                    self.permissionsTimer = nil
                    log("all permissions granted")
                    self.hud.show(.message(self.appState.l10n.hudAllPermissionsGranted), autoHideAfter: 4)
                }
                self.refreshStatusItem()
            }
        }
    }

    /// After sleep and a user switch the system often disables the key tap: rebuild it.
    private func watchSystemWake() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.reconnectAfterWake()
                    // The system is still coming to; retry in a couple of seconds (the operation is safe).
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    self?.reconnectAfterWake()
                }
            }
        }
    }

    private func reconnectAfterWake() {
        guard phase == .idle else { return }
        log("after sleep or a user switch — reconnecting the dictation key")
        installHotkey(notifyOnFailure: false)
    }

    private func openLogFile() {
        let url = Settings.logFileURL
        if !FileManager.default.fileExists(atPath: url.path) {
            try? Data().write(to: url)
        }
        NSWorkspace.shared.open(url)
    }

    /// Restart without two Dock icons: first close this process, while a separate short
    /// command waits for it to exit and only then opens the app again.
    private func relaunch() {
        let bundleURL = Bundle.main.bundleURL
        guard bundleURL.pathExtension == "app" else {
            log("restart is only available from the .app")
            return
        }

        let script = "while kill -0 \"$1\" 2>/dev/null; do sleep 0.1; done; /usr/bin/open \"$2\""
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", script, "sh", String(ProcessInfo.processInfo.processIdentifier), bundleURL.path]
        do {
            try helper.run()
        } catch {
            // Fallback: launch a copy in advance (two icons for a second, but the app will not vanish).
            log("restart through the helper failed: \(error.localizedDescription)")
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration) { _, _ in
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
            return
        }
        NSApp.terminate(nil)
    }

    // MARK: - Recording

    private func toggleDictationFromUI() {
        switch phase {
        case .idle:
            beginRecording(mode: .toggle)
        case .recording:
            finishRecording()
        case .processing:
            break
        }
    }

    private func handlePress() {
        switch phase {
        case .idle:
            beginRecording(mode: .hold)
        case .recording:
            if recordingMode == .toggle { finishRecording() }
        case .processing:
            break
        }
    }

    private func handleRelease(_ duration: TimeInterval) {
        guard phase == .recording, recordingMode == .hold else { return }
        if duration < Settings.tapThreshold {
            // A short tap: recording continues until the next press.
            recordingMode = .toggle
            appState.phase = .recording(.toggle)
            hud.show(.recording(isToggleMode: true))
        } else {
            finishRecording()
        }
    }

    private func beginRecording(mode: RecordingMode) {
        guard phase == .idle else { return }

        // Nothing could be recognised without the model: say so at once instead of letting the user speak into the void,
        // and take the key press as a request to try again.
        if transcriber.status == .offline {
            hud.show(.warning(appState.l10n.hudModelOffline), autoHideAfter: 3)
            appState.onRetryModel()
            return
        }

        guard AudioRecorder.hasPermission else {
            log("no microphone access")
            Task {
                if await AudioRecorder.requestPermission() {
                    appState.refreshPermissions()
                    beginRecording(mode: mode)
                } else {
                    appState.refreshPermissions()
                    hud.show(.warning(appState.l10n.hudNeedMicrophone), autoHideAfter: 2.5)
                    openPrivacyPane("Microphone")
                }
            }
            return
        }

        let language = Settings.dictationLanguageCode
        streamingActive = Settings.livePreview && transcriber.isReady
        microphoneLost = false
        deliverToClipboardOnly = false

        if streamingActive {
            // The streamer owns the microphone itself and shows a draft as you speak.
            transcriber.startStreaming(
                language: language,
                onPartial: { [weak self] text in
                    DispatchQueue.main.async {
                        self?.hud.updateLiveText(text)
                        self?.appState.liveText = text
                    }
                },
                onLevel: { [weak self] level in
                    DispatchQueue.main.async {
                        self?.appState.audioMeter.push(CGFloat(level))
                        self?.hud.pushLevel(level)
                    }
                }
            )
        } else {
            do {
                try recorder.start()
            } catch {
                hud.show(.warning(error.localizedDescription), autoHideAfter: 2.5)
                return
            }
        }

        phase = .recording
        recordingMode = mode
        appState.phase = .recording(mode == .hold ? .hold : .toggle)
        appState.recordingStartedAt = Date()
        log("recording \(mode == .hold ? "hold" : "until next press")")
        hud.show(.recording(isToggleMode: mode == .toggle))
        refreshStatusItem()
        playSound("Tink")
        startRecordingLimitTimer()
    }

    private func startRecordingLimitTimer() {
        recordingLimitTimer?.invalidate()
        recordingLimitTimer = Timer.scheduledTimer(withTimeInterval: Settings.maxRecordingSeconds, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.phase == .recording else { return }
                log("recording limit reached (\(Int(Settings.maxRecordingSeconds)) s) — stopping")
                self.deliverToClipboardOnly = true
                self.finishRecording()
            }
        }
    }

    private func cancelRecording() {
        guard phase == .recording else { return }
        recordingLimitTimer?.invalidate()
        recordingLimitTimer = nil
        if streamingActive {
            streamingActive = false
            Task { _ = await transcriber.stopStreaming() }
        } else {
            recorder.stop()
        }
        phase = .idle
        appState.phase = .idle
        appState.recordingStartedAt = nil
        appState.audioMeter.reset()
        appState.liveText = ""
        hud.show(.message(appState.l10n.hudCancelled), autoHideAfter: 0.7)
        refreshStatusItem()
        playSound("Basso")
    }

    private func finishRecording() {
        guard phase == .recording else { return }
        recordingLimitTimer?.invalidate()
        recordingLimitTimer = nil
        let clipboardOnly = deliverToClipboardOnly
        let lostMicrophone = microphoneLost
        deliverToClipboardOnly = false
        microphoneLost = false
        phase = .processing
        appState.phase = .processing
        appState.recordingStartedAt = nil
        appState.audioMeter.reset()
        appState.liveText = ""

        refreshStatusItem()
        hud.show(.processing)
        playSound("Pop")

        let language = Settings.dictationLanguageCode
        let releasedAt = Date()

        Task { @MainActor in
            let streamCapture = streamingActive ? await transcriber.stopStreaming() : nil
            let samples = streamCapture?.samples ?? recorder.stop()
            streamingActive = false

            // In tap-tap mode the dictation key is still down: wait for release, otherwise the insertion goes out with an extra modifier.
            await waitForModifierRelease()

            do {
                if !transcriber.isReady {
                    hud.show(.message(appState.l10n.hudLoadingModel))
                    await transcriber.prepare()
                }
                guard transcriber.isReady else {
                    // Say what is wrong instead of a vague failure (and do not start a second load that would fail the same way).
                    let offline = transcriber.status == .offline
                    log("dictation dropped: the model is not available\(offline ? " (no network)" : "")")
                    hud.show(.warning(offline ? appState.l10n.hudModelOffline : appState.l10n.hudTranscriptionFailed), autoHideAfter: 3)
                    phase = .idle
                    appState.phase = .idle
                    refreshStatusItem()
                    return
                }

                let started = Date()
                let result: Transcription
                let audioSeconds: Double
                var usedFastPath = false

                if let capture = streamCapture, capture.canFastPath, let fixedLanguage = capture.fixedLanguage {
                    let tailSamples = Transcriber.splitStreamingTail(
                        samples: capture.samples,
                        confirmedEndSeconds: capture.confirmedEndSeconds
                    )
                    let tailVoice = await Task.detached(priority: .userInitiated) {
                        Audio.trimSilence(tailSamples)
                    }.value
                    audioSeconds = Double(capture.samples.count) / 16_000
                    usedFastPath = true

                    if tailVoice.count > 4_000 {
                        let tailResult = try await transcriber.transcribe(tailVoice, language: fixedLanguage)
                        let combined = Transcriber.combineConfirmedAndTail(confirmed: capture.confirmedText, tail: tailResult.text)
                        result = Transcription(text: combined, usedLanguage: fixedLanguage, confidence: 1)
                    } else {
                        result = Transcription(text: capture.confirmedText, usedLanguage: fixedLanguage, confidence: 1)
                    }
                } else {
                    let voice = await Task.detached(priority: .userInitiated) {
                        Audio.trimSilence(samples)
                    }.value
                    guard voice.count > 6_000 else {
                        if lostMicrophone {
                            hud.show(.warning(appState.l10n.hudMicLost), autoHideAfter: 2.5)
                        } else {
                            hud.show(.message(appState.l10n.hudDidNotCatch), autoHideAfter: 1.2)
                        }
                        phase = .idle
                        appState.phase = .idle
                        refreshStatusItem()
                        return
                    }
                    audioSeconds = Double(voice.count) / 16_000
                    result = try await transcriber.transcribe(voice, language: language)
                }

                let elapsed = Date().timeIntervalSince(started)
                // How long the user actually waited: from key release to finished text.
                let waited = Date().timeIntervalSince(releasedAt)
                var text = Audio.clean(result.text)
                if Settings.smartPunctuation {
                    text = Punctuation.improve(text, language: result.usedLanguage)
                }
                log("transcribed\(usedFastPath ? " (stream tail)" : "") in \(String(format: "%.2f", elapsed)) s, waited \(String(format: "%.2f", waited)) s (audio \(String(format: "%.1f", audioSeconds)) s, language \(result.usedLanguage)\(result.confidence == 0 ? ", fallback" : "")), \(text.count) chars")

                if text.isEmpty {
                    hud.show(.message(appState.l10n.hudDidNotCatch), autoHideAfter: 1.2)
                } else {
                    // History first (to disk), then the field: if insertion fails, the text is not lost.
                    appState.recordTranscription(RecentTranscription(
                        text: text,
                        language: result.usedLanguage,
                        duration: waited,
                        audioSeconds: audioSeconds,
                        timestamp: Date()
                    ))
                    if clipboardOnly {
                        appState.onCopyText(text)
                        hud.show(.warning(appState.l10n.hudRecordingLimit), autoHideAfter: 4)
                        log("recording stopped at the limit — \(text.count) characters on the clipboard")
                    } else if deliver(text) {
                        log("inserted \(text.count) characters")
                        hud.show(.inserted(String(text.prefix(80))), autoHideAfter: 1.2)
                    } else {
                        log("insertion impossible — text copied to the clipboard")
                    }
                }
            } catch {
                hud.show(.warning(appState.l10n.hudTranscriptionFailed), autoHideAfter: 2.5)
                FileHandle.standardError.write(Data("Whisper Turbo: \(error)\n".utf8))
            }

            phase = .idle
            appState.phase = .idle
            refreshStatusItem()
        }
    }

    /// Inserts text into the active field. If insertion is impossible (a protected password field),
    /// puts the text on the clipboard and says so in the bar.
    @discardableResult
    private func deliver(_ text: String) -> Bool {
        let payload = Settings.appendSpace ? text + " " : text
        if TextInserter.insert(payload, mode: Settings.insertMode) { return true }
        appState.onCopyText(text)
        hud.show(.warning(appState.l10n.hudCopiedInstead), autoHideAfter: 2.8)
        return false
    }

    private func waitForModifierRelease() async {
        let deadline = Date().addingTimeInterval(1.2)
        while hotkey.isKeyDown, Date() < deadline {
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
    }

    // MARK: - Status line and small things

    private func refreshStatusItem() {
        guard let button = statusItem?.button else { return }

        switch phase {
        case .idle:
            statusAnimationTimer?.invalidate()
            statusAnimationTimer = nil
            button.image = BrandRenderer.menuBarImage(visual: .idle)
        case .recording:
            updateAnimatedStatusImage(button: button)
            startStatusAnimationIfNeeded()
        case .processing:
            updateAnimatedStatusImage(button: button)
            startStatusAnimationIfNeeded()
        }

        let l10n = appState.l10n
        if !appState.allPermissionsGranted {
            button.toolTip = l10n.statusTooltipPermissions
        } else {
            button.toolTip = "Whisper Turbo — \(l10n.modelStatusTitle(appState.modelStatus))"
        }
    }

    private func startStatusAnimationIfNeeded() {
        guard statusAnimationTimer == nil else { return }
        statusAnimationTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 16.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let button = self.statusItem?.button else { return }
                self.animationTick += 0.2
                self.updateAnimatedStatusImage(button: button)
            }
        }
    }

    private func updateAnimatedStatusImage(button: NSStatusBarButton) {
        switch phase {
        case .idle:
            button.image = BrandRenderer.menuBarImage(visual: .idle)
        case .recording:
            button.image = BrandRenderer.menuBarImage(
                visual: .recording(level: appState.audioMeter.sample(), tick: animationTick)
            )
        case .processing:
            button.image = BrandRenderer.menuBarImage(
                visual: .processing(tick: animationTick)
            )
        }
    }

    private func playSound(_ name: String) {
        guard Settings.playSounds else { return }
        NSSound(named: name)?.play()
    }

    private func openPrivacyPane(_ anchor: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(anchor)") else { return }
        NSWorkspace.shared.open(url)
    }
}
