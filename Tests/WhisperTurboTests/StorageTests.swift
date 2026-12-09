import AppKit
import XCTest
@testable import WhisperTurbo

/// The history, the log and the clipboard: everything that writes to disk or touches other people's data.
final class StorageTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WhisperTurboTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: History

    private func item(_ text: String, ago: TimeInterval, now: Date) -> RecentTranscription {
        RecentTranscription(text: text, language: "ru", duration: 1, timestamp: now.addingTimeInterval(-ago))
    }

    func testRetentionDropsOldPhrasesAndSortsNewestFirst() {
        let now = Date()
        let items = [
            item("old", ago: 3 * 24 * 3600, now: now),
            item("yesterday", ago: 20 * 3600, now: now),
            item("now", ago: 60, now: now)
        ]
        let kept = HistoryStore.pruned(items, retention: .oneDay, now: now)
        XCTAssertEqual(kept.map(\.text), ["now", "yesterday"])

        let kept2 = HistoryStore.pruned(items, retention: .twoDays, now: now)
        XCTAssertEqual(kept2.map(\.text), ["now", "yesterday"])
    }

    func testRetentionTwoDaysKeepsOneAndAHalfDayOldPhrase() {
        let now = Date()
        let items = [item("a day and a half", ago: 36 * 3600, now: now)]
        XCTAssertEqual(HistoryStore.pruned(items, retention: .oneDay, now: now).count, 0)
        XCTAssertEqual(HistoryStore.pruned(items, retention: .twoDays, now: now).count, 1)
    }

    func testRetentionOffKeepsOnlyAFewInMemory() {
        let now = Date()
        let items = (0..<10).map { item("phrase \($0)", ago: Double($0), now: now) }
        XCTAssertEqual(HistoryStore.pruned(items, retention: .off, now: now).count, HistoryStore.sessionOnlyItems)
    }

    func testHistoryIsCappedAtMaxItems() {
        let now = Date()
        let items = (0..<(HistoryStore.maxItems + 20)).map { item("phrase \($0)", ago: Double($0), now: now) }
        XCTAssertEqual(HistoryStore.pruned(items, retention: .twoDays, now: now).count, HistoryStore.maxItems)
    }

    func testHistoryRoundTripOnDiskWithPrivatePermissions() throws {
        let url = directory.appendingPathComponent("history.json")
        let store = HistoryStore(url: url)
        let now = Date()
        store.save([item("hello", ago: 10, now: now)], retention: .oneDay)

        let loaded = store.load(retention: .oneDay)
        XCTAssertEqual(loaded.map(\.text), ["hello"])

        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
    }

    func testTurningHistoryOffErasesTheFile() {
        let url = directory.appendingPathComponent("history.json")
        let store = HistoryStore(url: url)
        store.save([item("secret", ago: 1, now: Date())], retention: .oneDay)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        XCTAssertEqual(store.load(retention: .off), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testCorruptHistoryStartsOverInsteadOfCrashing() throws {
        let url = directory.appendingPathComponent("history.json")
        try Data("not json".utf8).write(to: url)
        XCTAssertEqual(HistoryStore(url: url).load(retention: .twoDays), [])
    }

    func testHistoryTimeLabels() {
        var calendar = Calendar.current
        calendar.timeZone = .current
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 15, minute: 0))!
        let today = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 9, minute: 5))!
        let yesterday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 22, minute: 30))!

        XCTAssertEqual(formatHistoryTime(today, lang: .ru, now: now), "09:05")
        XCTAssertEqual(formatHistoryTime(yesterday, lang: .ru, now: now), "Вчера 22:30")
        XCTAssertEqual(formatHistoryTime(yesterday, lang: .en, now: now), "Yesterday 22:30")

        let threeDaysAgo = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 11, minute: 45))!
        let enLabel = formatHistoryTime(threeDaysAgo, lang: .en, now: now)
        let ruLabel = formatHistoryTime(threeDaysAgo, lang: .ru, now: now)
        XCTAssertTrue(enLabel.hasSuffix(" 11:45"))
        XCTAssertTrue(ruLabel.hasSuffix(" 11:45"))
        XCTAssertNotEqual(enLabel, "11:45")
    }

    func testAsyncHistorySaveAndEraseCompleteWithPrivatePermissions() throws {
        let url = directory.appendingPathComponent("history-async.json")
        let store = HistoryStore(url: url)
        store.saveAsync([item("quick write", ago: 5, now: Date())], retention: .oneDay)
        store.flushForTests()

        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(store.load(retention: .oneDay).map(\.text), ["quick write"])
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)

        store.eraseAsync()
        store.flushForTests()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    @MainActor
    func testPruneHistorySkipsDiskWriteWhenNothingExpired() {
        let url = directory.appendingPathComponent("history-noop.json")
        let store = HistoryStore(url: url)
        let state = AppState(history: store)
        store.flushForTests()
        try? FileManager.default.removeItem(at: url)

        // A plain pruneHistory() when the window/popover opens must not rewrite the disk if the list did not change.
        state.pruneHistory()
        store.flushForTests()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    // MARK: Log

    func testLogNeverContainsDictatedTextAfterRedaction() {
        let legacy = """
        2026-12-06T10:00:00Z recording hold
        2026-12-06T10:00:02Z transcribed in 0.61 s (audio 2.1 s, language ru): [my bank password 1234]
        2026-12-06T10:00:03Z inserted 25 characters
        """
        let cleaned = AppLog.redactingDictatedText(in: legacy)
        XCTAssertFalse(cleaned.contains("password"))
        XCTAssertTrue(cleaned.contains("transcribed in 0.61 s (audio 2.1 s, language ru): [\(AppLog.redactedPlaceholder)]"))
        XCTAssertTrue(cleaned.contains("recording hold"))
        XCTAssertTrue(cleaned.contains("inserted 25 characters"))
    }

    func testRedactionIsIdempotent() {
        let line = "transcribed in 0.5 s (audio 1.0 s, language ru): [secret]"
        let once = AppLog.redactingDictatedText(in: line)
        XCTAssertEqual(AppLog.redactingDictatedText(in: once), once)
    }

    func testLogIsCreatedPrivateAndAppended() throws {
        let url = directory.appendingPathComponent("log.txt")
        AppLog.write("first", to: url)
        AppLog.write("second", to: url)

        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("first"))
        XCTAssertTrue(text.contains("second"))
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
    }

    func testAsyncLogWritesLineAfterFlushWithPrivatePermissions() throws {
        let url = directory.appendingPathComponent("log-async.txt")
        AppLog.writeAsync("background line", to: url)
        AppLog.flushForTests()

        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("background line"))
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
    }

    func testLogRotatesWhenTooBig() throws {
        let url = directory.appendingPathComponent("log.txt")
        let filler = Data(repeating: UInt8(ascii: "x"), count: AppLog.maxBytes + 10)
        try filler.write(to: url)

        AppLog.write("after rotation", to: url)

        let archive = AppLog.archiveURL(for: url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path))
        let fresh = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(fresh.contains("after rotation"))
        XCTAssertLessThan(fresh.utf8.count, 1_000)
    }

    func testPrepareRedactsAndLocksDownAnOldLog() throws {
        let url = directory.appendingPathComponent("log.txt")
        try "transcribed in 1 s (audio 2 s, language ru): [private]\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)

        AppLog.prepare(at: url)

        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("private"))
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
    }

    // MARK: Clipboard

    private func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("WhisperTurboTests-\(UUID().uuidString)"))
    }

    func testSnapshotRestoresEveryFormatOfEveryItem() {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }

        let first = NSPasteboardItem()
        first.setString("text", forType: .string)
        first.setData(Data([1, 2, 3, 4]), forType: NSPasteboard.PasteboardType("com.example.custom"))
        let second = NSPasteboardItem()
        second.setString("second", forType: .string)
        pasteboard.clearContents()
        pasteboard.writeObjects([first, second])

        guard let snapshot = PasteboardSnapshot(of: pasteboard) else { return XCTFail("snapshot not created") }
        PasteboardSnapshot.placeDictatedText("dictation", on: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "dictation")

        snapshot.restore(to: pasteboard)
        let items = pasteboard.pasteboardItems ?? []
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].string(forType: .string), "text")
        XCTAssertEqual(items[0].data(forType: NSPasteboard.PasteboardType("com.example.custom")), Data([1, 2, 3, 4]))
        XCTAssertEqual(items[1].string(forType: .string), "second")
    }

    func testDictatedTextIsMarkedTransientForClipboardManagers() {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }

        let count = PasteboardSnapshot.placeDictatedText("hello", on: pasteboard)
        let types = pasteboard.types ?? []
        XCTAssertTrue(types.contains(PasteboardSnapshot.transientType))
        XCTAssertTrue(types.contains(PasteboardSnapshot.autoGeneratedType))
        XCTAssertEqual(pasteboard.changeCount, count)
    }

    func testSnapshotOfEmptyPasteboardRestoresToEmpty() {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()

        guard let snapshot = PasteboardSnapshot(of: pasteboard) else { return XCTFail("snapshot not created") }
        PasteboardSnapshot.placeDictatedText("dictation", on: pasteboard)
        snapshot.restore(to: pasteboard)
        XCTAssertNil(pasteboard.string(forType: .string))
    }

    func testOversizedPasteboardIsNotCopied() {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setData(Data(count: 2_000), forType: NSPasteboard.PasteboardType("com.example.big"))

        XCTAssertNil(PasteboardSnapshot(of: pasteboard, maxBytes: 1_000))
        XCTAssertNotNil(PasteboardSnapshot(of: pasteboard, maxBytes: 4_000))
    }

    // MARK: Dictation key

    func testHotkeyDeviceMasksAreDistinctAndKnown() {
        let masks = HotkeyKey.allCases.map(\.deviceMask)
        XCTAssertEqual(Set(masks).count, masks.count)
        for mask in masks {
            XCTAssertNotEqual(HotkeyKey.allDeviceMasks & mask, 0)
        }
    }

    func testHotkeyKeyCodesAreTheRightSideKeys() {
        XCTAssertEqual(HotkeyKey.rightCommand.keyCode, 54)
        XCTAssertEqual(HotkeyKey.rightOption.keyCode, 61)
        XCTAssertEqual(HotkeyKey.rightControl.keyCode, 62)
        XCTAssertEqual(HotkeyKey.rightShift.keyCode, 60)
    }
}
