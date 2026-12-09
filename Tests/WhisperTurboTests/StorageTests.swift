import AppKit
import XCTest
@testable import WhisperTurbo

/// История, журнал и буфер обмена: всё, что пишет на диск или трогает чужие данные.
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

    // MARK: История

    private func item(_ text: String, ago: TimeInterval, now: Date) -> RecentTranscription {
        RecentTranscription(text: text, language: "ru", duration: 1, timestamp: now.addingTimeInterval(-ago))
    }

    func testRetentionDropsOldPhrasesAndSortsNewestFirst() {
        let now = Date()
        let items = [
            item("старая", ago: 3 * 24 * 3600, now: now),
            item("вчера", ago: 20 * 3600, now: now),
            item("сейчас", ago: 60, now: now)
        ]
        let kept = HistoryStore.pruned(items, retention: .oneDay, now: now)
        XCTAssertEqual(kept.map(\.text), ["сейчас", "вчера"])

        let kept2 = HistoryStore.pruned(items, retention: .twoDays, now: now)
        XCTAssertEqual(kept2.map(\.text), ["сейчас", "вчера"])
    }

    func testRetentionTwoDaysKeepsOneAndAHalfDayOldPhrase() {
        let now = Date()
        let items = [item("полтора дня", ago: 36 * 3600, now: now)]
        XCTAssertEqual(HistoryStore.pruned(items, retention: .oneDay, now: now).count, 0)
        XCTAssertEqual(HistoryStore.pruned(items, retention: .twoDays, now: now).count, 1)
    }

    func testRetentionOffKeepsOnlyAFewInMemory() {
        let now = Date()
        let items = (0..<10).map { item("фраза \($0)", ago: Double($0), now: now) }
        XCTAssertEqual(HistoryStore.pruned(items, retention: .off, now: now).count, HistoryStore.sessionOnlyItems)
    }

    func testHistoryIsCappedAtMaxItems() {
        let now = Date()
        let items = (0..<(HistoryStore.maxItems + 20)).map { item("фраза \($0)", ago: Double($0), now: now) }
        XCTAssertEqual(HistoryStore.pruned(items, retention: .twoDays, now: now).count, HistoryStore.maxItems)
    }

    func testHistoryRoundTripOnDiskWithPrivatePermissions() throws {
        let url = directory.appendingPathComponent("history.json")
        let store = HistoryStore(url: url)
        let now = Date()
        store.save([item("привет", ago: 10, now: now)], retention: .oneDay)

        let loaded = store.load(retention: .oneDay)
        XCTAssertEqual(loaded.map(\.text), ["привет"])

        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
    }

    func testTurningHistoryOffErasesTheFile() {
        let url = directory.appendingPathComponent("history.json")
        let store = HistoryStore(url: url)
        store.save([item("секрет", ago: 1, now: Date())], retention: .oneDay)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        XCTAssertEqual(store.load(retention: .off), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testCorruptHistoryStartsOverInsteadOfCrashing() throws {
        let url = directory.appendingPathComponent("history.json")
        try Data("не json".utf8).write(to: url)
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
        store.saveAsync([item("быстрая запись", ago: 5, now: Date())], retention: .oneDay)
        store.flushForTests()

        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(store.load(retention: .oneDay).map(\.text), ["быстрая запись"])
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

        // Обычный pruneHistory() при открытии окна/поповера не должен перезаписывать диск, если список не менялся.
        state.pruneHistory()
        store.flushForTests()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    // MARK: Журнал

    func testLogNeverContainsDictatedTextAfterRedaction() {
        let legacy = """
        2026-12-06T10:00:00Z запись удержание
        2026-12-06T10:00:02Z распознано за 0.61 с (аудио 2.1 с, язык ru): [мой пароль от банка 1234]
        2026-12-06T10:00:03Z вставлено 25 символов
        """
        let cleaned = AppLog.redactingDictatedText(in: legacy)
        XCTAssertFalse(cleaned.contains("пароль"))
        XCTAssertTrue(cleaned.contains("распознано за 0.61 с (аудио 2.1 с, язык ru): [\(AppLog.redactedPlaceholder)]"))
        XCTAssertTrue(cleaned.contains("запись удержание"))
        XCTAssertTrue(cleaned.contains("вставлено 25 символов"))
    }

    func testRedactionIsIdempotent() {
        let line = "распознано за 0.5 с (аудио 1.0 с, язык ru): [секрет]"
        let once = AppLog.redactingDictatedText(in: line)
        XCTAssertEqual(AppLog.redactingDictatedText(in: once), once)
    }

    func testLogIsCreatedPrivateAndAppended() throws {
        let url = directory.appendingPathComponent("log.txt")
        AppLog.write("первая", to: url)
        AppLog.write("вторая", to: url)

        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("первая"))
        XCTAssertTrue(text.contains("вторая"))
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
    }

    func testAsyncLogWritesLineAfterFlushWithPrivatePermissions() throws {
        let url = directory.appendingPathComponent("log-async.txt")
        AppLog.writeAsync("фоновая строка", to: url)
        AppLog.flushForTests()

        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("фоновая строка"))
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
    }

    func testLogRotatesWhenTooBig() throws {
        let url = directory.appendingPathComponent("log.txt")
        let filler = Data(repeating: UInt8(ascii: "x"), count: AppLog.maxBytes + 10)
        try filler.write(to: url)

        AppLog.write("после ротации", to: url)

        let archive = AppLog.archiveURL(for: url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path))
        let fresh = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(fresh.contains("после ротации"))
        XCTAssertLessThan(fresh.utf8.count, 1_000)
    }

    func testPrepareRedactsAndLocksDownAnOldLog() throws {
        let url = directory.appendingPathComponent("log.txt")
        try "распознано за 1 с (аудио 2 с, язык ru): [личное]\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)

        AppLog.prepare(at: url)

        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("личное"))
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
    }

    // MARK: Буфер обмена

    private func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("WhisperTurboTests-\(UUID().uuidString)"))
    }

    func testSnapshotRestoresEveryFormatOfEveryItem() {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }

        let first = NSPasteboardItem()
        first.setString("текст", forType: .string)
        first.setData(Data([1, 2, 3, 4]), forType: NSPasteboard.PasteboardType("com.example.custom"))
        let second = NSPasteboardItem()
        second.setString("второй", forType: .string)
        pasteboard.clearContents()
        pasteboard.writeObjects([first, second])

        guard let snapshot = PasteboardSnapshot(of: pasteboard) else { return XCTFail("снимок не создан") }
        PasteboardSnapshot.placeDictatedText("диктовка", on: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "диктовка")

        snapshot.restore(to: pasteboard)
        let items = pasteboard.pasteboardItems ?? []
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].string(forType: .string), "текст")
        XCTAssertEqual(items[0].data(forType: NSPasteboard.PasteboardType("com.example.custom")), Data([1, 2, 3, 4]))
        XCTAssertEqual(items[1].string(forType: .string), "второй")
    }

    func testDictatedTextIsMarkedTransientForClipboardManagers() {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }

        let count = PasteboardSnapshot.placeDictatedText("привет", on: pasteboard)
        let types = pasteboard.types ?? []
        XCTAssertTrue(types.contains(PasteboardSnapshot.transientType))
        XCTAssertTrue(types.contains(PasteboardSnapshot.autoGeneratedType))
        XCTAssertEqual(pasteboard.changeCount, count)
    }

    func testSnapshotOfEmptyPasteboardRestoresToEmpty() {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()

        guard let snapshot = PasteboardSnapshot(of: pasteboard) else { return XCTFail("снимок не создан") }
        PasteboardSnapshot.placeDictatedText("диктовка", on: pasteboard)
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

    // MARK: Клавиша диктовки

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
