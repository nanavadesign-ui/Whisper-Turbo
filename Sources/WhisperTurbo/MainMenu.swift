import AppKit

/// The app's main menu (the macOS menu bar).
///
/// Without it an NSApplication assembled by hand (not from a NIB) does not know the standard
/// shortcuts: ⌘Q does not quit, ⌘W does not close the window, ⌘V/⌘C/⌘A
/// do not work in text fields. The menu is created in code at launch.
@MainActor
enum MainMenu {
    private static var delegate: MainMenuDelegate?
    private static var shortcutsInstalled = false

    static func install(state: AppState) {
        let menuDelegate = MainMenuDelegate(state: state)
        delegate = menuDelegate
        let l10n = state.l10n

        let mainMenu = NSMenu()
        mainMenu.addItem(appMenuItem(delegate: menuDelegate, l10n: l10n))
        mainMenu.addItem(fileMenuItem(delegate: menuDelegate, l10n: l10n))
        mainMenu.addItem(dictationMenuItem(delegate: menuDelegate, l10n: l10n))
        mainMenu.addItem(editMenuItem(l10n: l10n))

        let windowMenu = windowMenuItem(l10n: l10n)
        mainMenu.addItem(windowMenu)
        NSApp.windowsMenu = windowMenu.submenu

        NSApp.mainMenu = mainMenu
        installControlShortcuts(state: state)
    }

    // MARK: - Menu items

    private static func appMenuItem(delegate: MainMenuDelegate, l10n: L10n) -> NSMenuItem {
        let item = NSMenuItem(title: "Whisper Turbo", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "Whisper Turbo")

        let about = menu.addItem(withTitle: l10n.aboutWindowTitle,
                                 action: #selector(MainMenuDelegate.openAbout),
                                 keyEquivalent: "")
        about.target = delegate

        let settings = menu.addItem(withTitle: l10n.settingsEllipsis,
                                    action: #selector(MainMenuDelegate.openSettings),
                                    keyEquivalent: ",")
        settings.target = delegate

        menu.addItem(.separator())

        menu.addItem(withTitle: l10n.menuHideApp,
                     action: #selector(NSApplication.hide(_:)),
                     keyEquivalent: "h")
        let hideOthers = menu.addItem(withTitle: l10n.menuHideOthers,
                                      action: #selector(NSApplication.hideOtherApplications(_:)),
                                      keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(withTitle: l10n.menuShowAll,
                     action: #selector(NSApplication.unhideAllApplications(_:)),
                     keyEquivalent: "")
        menu.addItem(.separator())

        let restart = menu.addItem(withTitle: l10n.menuRestartApp,
                                   action: #selector(MainMenuDelegate.restartApp),
                                   keyEquivalent: "")
        restart.target = delegate

        // ⌘Q sends the app to the background instead of quitting: dictation must work when no windows are needed.
        let background = menu.addItem(withTitle: l10n.menuRunInBackground,
                                      action: #selector(MainMenuDelegate.goToBackground),
                                      keyEquivalent: "q")
        background.keyEquivalentModifierMask = .command
        background.target = delegate

        let quit = menu.addItem(withTitle: l10n.menuQuitApp,
                                action: #selector(NSApplication.terminate(_:)),
                                keyEquivalent: "q")
        quit.keyEquivalentModifierMask = [.command, .option]

        item.submenu = menu
        return item
    }

    private static func fileMenuItem(delegate: MainMenuDelegate, l10n: L10n) -> NSMenuItem {
        let item = NSMenuItem(title: l10n.menuFile, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: l10n.menuFile)

        let openWindow = menu.addItem(withTitle: l10n.menuOpenMainWindow,
                                      action: #selector(MainMenuDelegate.openMainWindow),
                                      keyEquivalent: "o")
        openWindow.target = delegate

        menu.addItem(withTitle: l10n.menuCloseWindow,
                     action: #selector(NSWindow.performClose(_:)),
                     keyEquivalent: "w")

        item.submenu = menu
        return item
    }

    private static func dictationMenuItem(delegate: MainMenuDelegate, l10n: L10n) -> NSMenuItem {
        let item = NSMenuItem(title: l10n.menuDictation, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: l10n.menuDictation)
        menu.delegate = delegate
        item.submenu = menu
        return item
    }

    private static func editMenuItem(l10n: L10n) -> NSMenuItem {
        let item = NSMenuItem(title: l10n.menuEdit, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: l10n.menuEdit)

        menu.addItem(withTitle: l10n.menuUndo, action: NSSelectorFromString("undo:"), keyEquivalent: "z")
        let redo = menu.addItem(withTitle: l10n.menuRedo, action: NSSelectorFromString("redo:"), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(.separator())

        menu.addItem(withTitle: l10n.menuCut, action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: l10n.menuCopy, action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: l10n.menuPaste, action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(withTitle: l10n.menuDelete, action: #selector(NSText.delete(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: l10n.menuSelectAll, action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        item.submenu = menu
        return item
    }

    private static func windowMenuItem(l10n: L10n) -> NSMenuItem {
        let item = NSMenuItem(title: l10n.menuWindow, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: l10n.menuWindow)

        menu.addItem(withTitle: l10n.menuMinimize,
                     action: #selector(NSWindow.performMiniaturize(_:)),
                     keyEquivalent: "m")
        menu.addItem(withTitle: l10n.menuZoom,
                     action: #selector(NSWindow.performZoom(_:)),
                     keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: l10n.menuArrangeInFront,
                     action: #selector(NSApplication.arrangeInFront(_:)),
                     keyEquivalent: "")

        item.submenu = menu
        return item
    }

    // MARK: - Ctrl shortcuts familiar from other systems

    /// On macOS ⌘Q here goes to the background and ⌘W closes the window. Ctrl+Q/Ctrl+W are also understood,
    /// so this works for a Windows habit as well.
    private static func installControlShortcuts(state: AppState) {
        guard !shortcutsInstalled else { return }
        shortcutsInstalled = true
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags.contains(.control), !flags.contains(.command), !flags.contains(.option) else {
                return event
            }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "q":
                state.onGoToBackground()
                return nil
            case "w":
                (NSApp.keyWindow ?? NSApp.mainWindow)?.performClose(nil)
                return nil
            default:
                return event
            }
        }
    }
}

// MARK: - The dynamic "Dictation" menu and command handlers

@MainActor
private final class MainMenuDelegate: NSObject, NSMenuDelegate {
    private let state: AppState

    init(state: AppState) {
        self.state = state
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let l10n = state.l10n

        let toggleTitle = state.isRecording ? l10n.menuStopDictation : l10n.startDictation
        let toggle = NSMenuItem(title: toggleTitle, action: #selector(toggleDictation), keyEquivalent: "d")
        toggle.keyEquivalentModifierMask = [.command, .shift]
        toggle.target = self
        toggle.isEnabled = !state.isProcessing
        menu.addItem(toggle)

        menu.addItem(.separator())

        let languageItem = NSMenuItem(title: l10n.menuLanguage, action: nil, keyEquivalent: "")
        let languageMenu = NSMenu(title: l10n.menuLanguage)
        for option in LanguageOption.allCases {
            let item = NSMenuItem(title: option.title(in: state.appLanguage), action: #selector(selectLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.rawValue
            item.state = state.language == option ? .on : .off
            languageMenu.addItem(item)
        }
        languageItem.submenu = languageMenu
        menu.addItem(languageItem)

        let insertItem = NSMenuItem(title: l10n.insertionLabel, action: nil, keyEquivalent: "")
        let insertMenu = NSMenu(title: l10n.insertionLabel)
        for mode in [InsertMode.paste, InsertMode.type] {
            let item = NSMenuItem(title: mode.title(in: state.appLanguage), action: #selector(selectInsertMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.state = state.insertMode == mode ? .on : .off
            insertMenu.addItem(item)
        }
        insertItem.submenu = insertMenu
        menu.addItem(insertItem)

        menu.addItem(.separator())

        let punctuation = NSMenuItem(title: l10n.smartPunctuation, action: #selector(togglePunctuation), keyEquivalent: "")
        punctuation.target = self
        punctuation.state = state.smartPunctuation ? .on : .off
        menu.addItem(punctuation)

        let space = NSMenuItem(title: l10n.trailingSpace, action: #selector(toggleAppendSpace), keyEquivalent: "")
        space.target = self
        space.state = state.appendSpace ? .on : .off
        menu.addItem(space)

        let sounds = NSMenuItem(title: l10n.soundEffects, action: #selector(toggleSounds), keyEquivalent: "")
        sounds.target = self
        sounds.state = state.playSounds ? .on : .off
        menu.addItem(sounds)

        menu.addItem(.separator())

        let testInsertItem = NSMenuItem(title: l10n.toolTestTitle, action: #selector(testInsert), keyEquivalent: "t")
        testInsertItem.keyEquivalentModifierMask = [.command, .shift]
        testInsertItem.target = self
        menu.addItem(testInsertItem)

        let reload = NSMenuItem(title: l10n.toolReloadTitle, action: #selector(reconnectHotkey), keyEquivalent: "")
        reload.target = self
        menu.addItem(reload)

        let models = NSMenuItem(title: l10n.menuOpenModelsFolder, action: #selector(openModelsFolder), keyEquivalent: "")
        models.target = self
        menu.addItem(models)

        let logFile = NSMenuItem(title: l10n.menuOpenDiagnosticLog, action: #selector(openLogFile), keyEquivalent: "")
        logFile.target = self
        menu.addItem(logFile)
    }

    @objc func openAbout() { state.onOpenAbout() }
    @objc func openMainWindow() { state.onOpenMainWindow(.dictation) }
    @objc func openSettings() { state.onOpenMainWindow(.settings) }
    @objc func restartApp() { state.onRestart() }
    @objc func goToBackground() { state.onGoToBackground() }

    @objc private func toggleDictation() { state.onToggleDictation() }

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let option = LanguageOption(rawValue: raw) else { return }
        state.language = option
    }

    @objc private func selectInsertMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = InsertMode(rawValue: raw) else { return }
        state.insertMode = mode
    }

    @objc private func togglePunctuation() { state.smartPunctuation.toggle() }
    @objc private func toggleAppendSpace() { state.appendSpace.toggle() }
    @objc private func toggleSounds() { state.playSounds.toggle() }
    @objc private func testInsert() { state.onTestInsert() }
    @objc private func reconnectHotkey() { state.onReconnectHotkey() }
    @objc private func openModelsFolder() { state.onOpenModelsFolder() }
    @objc private func openLogFile() { state.onOpenLogFile() }
}
