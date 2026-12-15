import Foundation

/// The picture check writes every measured number here as it goes, so a failed
/// assertion still leaves its numbers in the artifact.
///
/// Location: `LUMA_PICTURE_REPORT` when set (CI points it at the workspace),
/// otherwise `picture-report.md` in the current folder.
enum PictureReport {
    private static let lock = NSLock()
    private static var started = false

    static var path: String {
        ProcessInfo.processInfo.environment["LUMA_PICTURE_REPORT"] ?? "picture-report.md"
    }

    /// Write the header once, so partial runs still read as a report.
    static func begin() {
        lock.lock()
        defer { lock.unlock() }
        startIfNeeded()
    }

    /// Append one section. `text` is Markdown, without the heading.
    static func section(_ title: String, _ text: String) {
        lock.lock()
        defer { lock.unlock() }
        startIfNeeded()
        let body = "## \(title)\n\n\(text)\n\n"
        guard let handle = FileHandle(forWritingAtPath: path) else {
            try? body.write(toFile: path, atomically: true, encoding: .utf8)
            return
        }
        handle.seekToEndOfFile()
        handle.write(Data(body.utf8))
        try? handle.close()
    }

    private static func startIfNeeded() {
        guard started == false else { return }
        started = true
        let formatter = ISO8601DateFormatter()
        let date = formatter.string(from: Date())
        let machine = ProcessInfo.processInfo.operatingSystemVersionString
        let header = "# Luma picture check\n\nRun: \(date)\nMachine: \(machine)\n\nSynthetic frames through the engine's real maths.\n\n"
        try? header.write(toFile: path, atomically: true, encoding: .utf8)
    }
}
