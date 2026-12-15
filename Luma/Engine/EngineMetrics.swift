import Darwin
import Foundation

/// Per-stage timings, peak memory and thermal state for one photograph.
///
/// The harness is off by default. When `LumaSettings.measureEngine` is on, the
/// engine records every stage and the app writes the numbers to the photo, to
/// `metrics-log.json` and to the Compare log. Nothing is estimated: a number is
/// only present when it was read from the device.
struct StageTiming: Codable, Hashable, Identifiable {
    var id: String { "\(name)-\(milliseconds)" }
    var name: String
    var milliseconds: Int
    /// Resident memory after the stage finished, in bytes.
    var residentBytes: Int
}

struct EngineMetrics: Codable, Hashable {
    var totalMilliseconds: Int
    var stages: [StageTiming]
    /// The largest resident memory seen while the engine ran, in bytes.
    var peakResidentBytes: Int
    var thermalStart: String
    var thermalEnd: String
    /// Frames the capture layer dropped, and why. Zero when nothing was lost.
    var droppedFrames: Int = 0
    var dropReasons: [String] = []
    /// The frames the engine actually merged, after the memory trim.
    var mergedFrames: Int = 0
    var memoryTrimNote: String?

    var stageText: String {
        stages.map { "\($0.name) \($0.milliseconds) ms" }.joined(separator: " · ")
    }

    var peakMegabytes: Int {
        Int((Double(peakResidentBytes) / 1_048_576.0).rounded())
    }

    /// One line, short enough for the photo note.
    var summary: String {
        var text = "\(totalMilliseconds) ms · peak \(peakMegabytes) MB · \(thermalStart)→\(thermalEnd)"
        if droppedFrames > 0 {
            let why = dropReasons.isEmpty ? "" : " (\(dropReasons.joined(separator: ", ")))"
            text += " · \(droppedFrames) frame\(droppedFrames == 1 ? "" : "s") dropped\(why)"
        }
        if let memoryTrimNote {
            text += " · \(memoryTrimNote)"
        }
        return text
    }
}

/// Reads the memory and thermal state of this process. Both are real queries.
enum DeviceProbe {
    /// Resident memory of this process, in bytes. Zero when the query fails.
    static func residentBytes() -> Int {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Int(info.resident_size)
    }

    static func thermalState() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }
}

/// One measured run, as written to `metrics-log.json` on the phone.
struct MetricsLogEntry: Codable, Identifiable {
    var id: UUID = UUID()
    var date: Date = Date()
    var mode: String
    var iso: Float
    var frames: Int
    var metrics: EngineMetrics
}

/// Keeps the last 50 measured runs on the phone. No network, no account.
enum MetricsLog {
    static var url: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = support.appendingPathComponent("Luma", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("metrics-log.json")
    }

    static func append(_ entry: MetricsLogEntry) {
        var entries = load()
        entries.insert(entry, at: 0)
        if entries.count > 50 { entries.removeLast(entries.count - 50) }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func load() -> [MetricsLogEntry] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([MetricsLogEntry].self, from: data) else { return [] }
        return decoded
    }
}

/// Times the engine stages and samples memory after each one.
final class MetricsRecorder {
    private let start = Date()
    private var stages: [StageTiming] = []
    private var stageStart = Date()
    private var currentName: String?
    private var peakBytes = 0
    private let thermalStart = DeviceProbe.thermalState()

    init() {
        peakBytes = DeviceProbe.residentBytes()
    }

    /// Close the previous stage and open a new one.
    func mark(_ name: String) {
        let now = Date()
        closeStage(at: now)
        currentName = name
        stageStart = now
        peakBytes = max(peakBytes, DeviceProbe.residentBytes())
    }

    private func closeStage(at now: Date) {
        guard let currentName else { return }
        let milliseconds = Int(now.timeIntervalSince(stageStart) * 1000)
        let bytes = DeviceProbe.residentBytes()
        peakBytes = max(peakBytes, bytes)
        stages.append(StageTiming(name: currentName, milliseconds: milliseconds, residentBytes: bytes))
    }

    func finish(droppedFrames: Int = 0,
                dropReasons: [String] = [],
                mergedFrames: Int = 0,
                memoryTrimNote: String? = nil) -> EngineMetrics {
        closeStage(at: Date())
        currentName = nil
        peakBytes = max(peakBytes, DeviceProbe.residentBytes())
        return EngineMetrics(totalMilliseconds: Int(Date().timeIntervalSince(start) * 1000),
                             stages: stages,
                             peakResidentBytes: peakBytes,
                             thermalStart: thermalStart,
                             thermalEnd: DeviceProbe.thermalState(),
                             droppedFrames: droppedFrames,
                             dropReasons: dropReasons,
                             mergedFrames: mergedFrames,
                             memoryTrimNote: memoryTrimNote)
    }
}
