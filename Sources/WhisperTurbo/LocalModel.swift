import Foundation

/// Finds a model that is already on disk, so that starting the app never needs the network:
/// after the one-time download the app must work with no connection at all.
enum LocalModel {
    static let repository = "argmaxinc/whisperkit-coreml"

    /// What loading really needs. A half-finished download must not pass for a model.
    static let requiredItems = ["AudioEncoder.mlmodelc", "MelSpectrogram.mlmodelc", "TextDecoder.mlmodelc", "config.json"]

    /// The folder of a fully downloaded model, or nil if it has to be downloaded.
    static func folder(modelName: String, supportDirectory: URL, fileManager: FileManager = .default) -> URL? {
        let folder = supportDirectory
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent(repository, isDirectory: true)
            .appendingPathComponent(modelName, isDirectory: true)
        let complete = requiredItems.allSatisfy { fileManager.fileExists(atPath: folder.appendingPathComponent($0).path) }
        return complete ? folder : nil
    }

    private static let networkErrorCodes: Set<Int> = [
        NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorCannotFindHost,
        NSURLErrorCannotConnectToHost, NSURLErrorTimedOut, NSURLErrorDNSLookupFailed,
        NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff, NSURLErrorSecureConnectionFailed
    ]

    /// Words the download layer puts into its messages when the network is the problem.
    private static let networkMarkers = [
        "downloaderror", "internet connection", "network connection", "appears to be offline", "timed out",
        "could not connect", "hostname could not be found", "operation not permitted"
    ]

    /// True if the failure means "no network" (the model can be fetched later) rather than "the files are broken".
    static func isNetworkFailure(_ error: Error) -> Bool {
        var current: Error? = error
        while let candidate = current {
            let nsError = candidate as NSError
            if nsError.domain == NSURLErrorDomain, networkErrorCodes.contains(nsError.code) { return true }
            current = nsError.userInfo[NSUnderlyingErrorKey] as? Error
        }
        let text = "\(error) \(error.localizedDescription)".lowercased()
        return networkMarkers.contains { text.contains($0) }
    }
}

/// Passes download progress on, but only when it moved noticeably: the download layer reports for every chunk.
final class DownloadReporter: @unchecked Sendable {
    private let lock = NSLock()
    private var lastReported = Date.distantPast
    private var lastFraction = -1.0
    private let handler: (Int64, Int64) -> Void

    init(handler: @escaping (Int64, Int64) -> Void) {
        self.handler = handler
    }

    func report(_ progress: Progress) {
        let total = progress.totalUnitCount
        let done = progress.completedUnitCount
        guard total > 0 else { return }
        let fraction = Double(done) / Double(total)
        let shouldReport = lock.withLock { () -> Bool in
            let now = Date()
            guard fraction - lastFraction >= 0.005 || fraction >= 1, now.timeIntervalSince(lastReported) >= 0.2 else { return false }
            lastReported = now
            lastFraction = fraction
            return true
        }
        if shouldReport { handler(done, total) }
    }
}
