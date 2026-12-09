import AppKit

let app = NSApplication.shared
if let previewDirectory = MainActor.assumeIsolated({ UIPreview.outputDirectory() }) {
    MainActor.assumeIsolated { UIPreview.run(outputDirectory: previewDirectory) }
    exit(0)
}
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
