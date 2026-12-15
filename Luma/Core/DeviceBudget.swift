import Foundation
import UIKit

/// What this phone can do right now, read from the device. The capture layer
/// asks this before a stack, so a hot phone lowers the frame count instead of
/// throttling in the middle of a shot.
struct DeviceBudget {
    enum Level: String {
        case full
        case warm
        case hot
        case critical

        var title: String {
            switch self {
            case .full: "Normal"
            case .warm: "Warm"
            case .hot: "Hot"
            case .critical: "Very hot"
            }
        }
    }

    var level: Level = .full
    var maxFrameCount: Int = 7
    var maxPixels: Int = 48_000_000
    var batteryPercent: Int = 100
    var isLowPowerMode = false
    var reason: String?

    var allowsFullStack: Bool { level == .full || level == .warm }

    /// Read the thermal state, the battery and the memory the app may use.
    @MainActor
    static func measure() -> DeviceBudget {
        var budget = DeviceBudget()
        let process = ProcessInfo.processInfo

        switch process.thermalState {
        case .nominal:
            budget.level = .full
        case .fair:
            budget.level = .warm
        case .serious:
            budget.level = .hot
        case .critical:
            budget.level = .critical
        @unknown default:
            budget.level = .warm
        }

        budget.isLowPowerMode = process.isLowPowerModeEnabled
        let device = UIDevice.current
        if device.isBatteryMonitoringEnabled == false {
            device.isBatteryMonitoringEnabled = true
        }
        let level = device.batteryLevel
        budget.batteryPercent = level < 0 ? 100 : Int((level * 100).rounded())

        switch budget.level {
        case .full:
            budget.maxFrameCount = 7
        case .warm:
            budget.maxFrameCount = 5
            budget.reason = "The phone is warm. Luma will use fewer frames."
        case .hot:
            budget.maxFrameCount = 3
            budget.maxPixels = 12_000_000
            budget.reason = "The phone is hot. Luma will use three frames and a smaller frame."
        case .critical:
            budget.maxFrameCount = 1
            budget.maxPixels = 12_000_000
            budget.reason = "The phone is very hot. Luma will take one frame and let it cool."
        }

        if budget.isLowPowerMode, budget.maxFrameCount > 3 {
            budget.maxFrameCount = 3
            budget.reason = "Low Power Mode is on. Luma will use three frames."
        }
        if budget.batteryPercent < 15, budget.maxFrameCount > 3 {
            budget.maxFrameCount = 3
            budget.reason = "The battery is low. Luma will use three frames."
        }

        // A conservative working set: a quarter of physical memory.
        let physical = Int(process.physicalMemory)
        let ceiling = max(256 * 1024 * 1024, physical / 4)
        budget.maxPixels = min(budget.maxPixels, ceiling / 32)
        return budget
    }

    /// The frame count a mode will really use on this phone right now.
    func frameCount(for mode: CaptureMode) -> Int {
        max(1, min(mode.frameCount, maxFrameCount))
    }
}
