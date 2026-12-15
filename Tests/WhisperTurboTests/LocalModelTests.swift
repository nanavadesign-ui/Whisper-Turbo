import XCTest
@testable import WhisperTurbo

final class LocalModelTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("wt-localmodel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeModel(named name: String, skipping skipped: String? = nil) throws -> URL {
        let folder = root.appendingPathComponent("models/argmaxinc/whisperkit-coreml/\(name)", isDirectory: true)
        for item in LocalModel.requiredItems where item != skipped {
            let url = folder.appendingPathComponent(item)
            if item.hasSuffix(".mlmodelc") {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            } else {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data("{}".utf8).write(to: url)
            }
        }
        return folder
    }

    func testFindsACompleteModelOnDisk() throws {
        let expected = try makeModel(named: "openai_whisper-test")
        let found = LocalModel.folder(modelName: "openai_whisper-test", supportDirectory: root)
        XCTAssertEqual(found?.standardizedFileURL, expected.standardizedFileURL)
    }

    func testMissingModelMeansDownload() {
        XCTAssertNil(LocalModel.folder(modelName: "openai_whisper-test", supportDirectory: root))
    }

    func testHalfDownloadedModelIsNotUsed() throws {
        for missing in LocalModel.requiredItems {
            _ = try? FileManager.default.removeItem(at: root.appendingPathComponent("models"))
            _ = try makeModel(named: "openai_whisper-test", skipping: missing)
            XCTAssertNil(LocalModel.folder(modelName: "openai_whisper-test", supportDirectory: root), "without \(missing)")
        }
    }

    func testAnotherModelNameDoesNotMatch() throws {
        _ = try makeModel(named: "openai_whisper-small")
        XCTAssertNil(LocalModel.folder(modelName: "openai_whisper-test", supportDirectory: root))
    }

    // MARK: - Telling "no network" from "broken files"

    private struct Plain: LocalizedError {
        let errorDescription: String?
    }

    func testTheOfflineMessageFromTheRealLog() {
        let message = "modelsUnavailable(\"Model not found. Please check the model or repo name and try again.\\nError: downloadError(\\\"The Internet connection appears to be offline.\\\")\")"
        XCTAssertTrue(LocalModel.isNetworkFailure(Plain(errorDescription: message)))
    }

    func testURLErrorsAreNetworkFailures() {
        for code in [NSURLErrorNotConnectedToInternet, NSURLErrorTimedOut, NSURLErrorCannotFindHost, NSURLErrorNetworkConnectionLost] {
            XCTAssertTrue(LocalModel.isNetworkFailure(NSError(domain: NSURLErrorDomain, code: code)), "code \(code)")
        }
    }

    func testAnUnderlyingURLErrorIsFound() {
        let inner = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        let outer = NSError(domain: "WhisperKit", code: 7, userInfo: [NSUnderlyingErrorKey: inner])
        XCTAssertTrue(LocalModel.isNetworkFailure(outer))
    }

    func testBrokenFilesAreNotNetworkFailures() {
        XCTAssertFalse(LocalModel.isNetworkFailure(Plain(errorDescription: "Model file not found at /Users/x/AudioEncoder.mlmodelc")))
        XCTAssertFalse(LocalModel.isNetworkFailure(NSError(domain: "com.apple.CoreML", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to load the model"])))
    }
}
