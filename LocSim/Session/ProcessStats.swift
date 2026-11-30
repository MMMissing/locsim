import Darwin
import Foundation
import UIKit

/// Memory, CPU time and build facts for the debug screen and the route log.
enum ProcessStats {
    /// TestFlight and Xcode builds. The debug screen never shows in App Store builds, where a hidden
    /// feature would break guideline 2.3.1.
    static let isTestBuild: Bool = {
        #if DEBUG
        return true
        #else
        // Deprecated, but without side effects: AppTransaction may ask to sign in to the App Store.
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
        #endif
    }()

    /// Physical footprint in bytes, the number Xcode's memory gauge shows.
    static func memoryFootprint() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : nil
    }

    /// CPU seconds this process used so far, user and system.
    static func cpuTime() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    static var memoryText: String {
        memoryFootprint().map { "\($0 / 1_048_576) MB" } ?? "-"
    }

    static func line(cpuPercent: Double?) -> String {
        let thermal: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermal = "nominal"
        case .fair: thermal = "fair"
        case .serious: thermal = "serious"
        case .critical: thermal = "critical"
        @unknown default: thermal = "unknown"
        }
        let cpu = cpuPercent.map { "\(Int($0.rounded())) %" } ?? "-"
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled ? "on" : "off"
        return "memory \(memoryText), cpu \(cpu), thermal \(thermal), low power \(lowPower)"
    }

    static var appLine: String {
        var info = utsname()
        uname(&info)
        let model = withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return "LocSim \(AppLinks.version) \(AppLinks.commit), iOS \(UIDevice.current.systemVersion), \(model)"
    }

    /// Debug builds and an attached debugger use far more CPU and memory than a TestFlight build.
    static var buildLine: String {
        #if DEBUG
        let build = "debug build"
        #else
        let build = "release build"
        #endif
        let style = UserDefaults.standard.string(forKey: SettingsKey.mapStyle) ?? "standard"
        return "\(build), debugger \(debuggerAttached ? "attached" : "not attached"), map style \(style)"
    }

    private static var debuggerAttached: Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0 else { return false }
        return info.kp_proc.p_flag & P_TRACED != 0
    }
}

/// Samples memory and CPU once a second while the debug screen is open.
@MainActor
final class ProcessSampler: ObservableObject {
    @Published private(set) var line = ProcessStats.line(cpuPercent: nil)
    private var task: Task<Void, Never>?

    func start() {
        task?.cancel()
        task = Task { [weak self] in
            var lastCPU = ProcessStats.cpuTime()
            var lastTime = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                let cpu = ProcessStats.cpuTime(), time = ProcessInfo.processInfo.systemUptime
                let percent = time > lastTime ? (cpu - lastCPU) / (time - lastTime) * 100 : nil
                lastCPU = cpu
                lastTime = time
                self.line = ProcessStats.line(cpuPercent: percent)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}
