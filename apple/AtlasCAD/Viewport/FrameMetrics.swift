import Foundation

/// Median and nearest-rank 95th percentile, in milliseconds.
struct FrameSummary: Codable, Equatable, Sendable {
    let medianMilliseconds: Double
    let p95Milliseconds: Double

    /// Nil when there are no samples.
    init?(seconds: [Double]) {
        guard !seconds.isEmpty else { return nil }
        let sorted = seconds.sorted()
        let middle = sorted.count / 2
        let median = sorted.count.isMultiple(of: 2)
            ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        let rank = Int((0.95 * Double(sorted.count)).rounded(.up))
        medianMilliseconds = median * 1000
        p95Milliseconds = sorted[max(rank, 1) - 1] * 1000
    }
}

/// Collects timings from Metal's callback threads.
final class FrameRecorder: @unchecked Sendable {
    struct Samples: Sendable {
        /// Times between consecutive presented frames, in seconds.
        var intervals: [Double] = []
        var gpuDurations: [Double] = []
        var presented = 0
        var notPresented = 0
        var failed = 0
        var span: Double { intervals.reduce(0, +) }
    }

    private let lock = NSLock()
    private var presentedTimes: [Double] = []
    private var gpuDurations: [Double] = []
    private var notPresented = 0
    private var failed = 0

    /// Metal reports 0 for a drawable that never reached the display.
    func recordPresentation(at time: Double) {
        lock.lock()
        defer { lock.unlock() }
        if time > 0 { presentedTimes.append(time) } else { notPresented += 1 }
    }

    func recordGPU(start: Double, end: Double, succeeded: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if !succeeded { failed += 1 } else if end > start { gpuDurations.append(end - start) }
    }

    func samples() -> Samples {
        lock.lock()
        defer { lock.unlock() }
        // Callbacks may arrive out of order.
        let times = presentedTimes.sorted()
        return Samples(intervals: zip(times.dropFirst(), times).map { $0 - $1 },
                       gpuDurations: gpuDurations, presented: times.count,
                       notPresented: notPresented, failed: failed)
    }
}

/// One orbit measurement with the conditions needed to interpret it.
struct FrameReport: Codable, Sendable {
    /// Where frame times come from. The simulator has no presentation times.
    enum Clock: String, Codable, Sendable { case displayPresentation, simulatorDrawCalls }

    let date: Date
    let device: String
    let system: String
    let clock: Clock
    /// Debug builds understate CPU performance.
    let debugBuild: Bool
    let requestedSeconds: Double
    let measuredSeconds: Double
    let targetFramesPerSecond: Int
    let drawableWidth: Int
    let drawableHeight: Int
    let presentedFrames: Int
    let framesNotPresented: Int
    let failedFrames: Int
    /// Interval between presented frames, limited by the display refresh rate.
    let frameTime: FrameSummary
    /// GPU execution time per frame, which shows the remaining headroom.
    let gpuTime: FrameSummary?
    let memoryBeforeBytes: UInt64?
    let memoryAfterBytes: UInt64?
    /// Highest footprint since the process started, not only during the orbit.
    let processPeakMemoryBytes: UInt64?
    let lowPowerMode: Bool
    /// ProcessInfo.ThermalState raw value after the run, 0 nominal to 3 critical.
    let thermalState: Int
}

enum ProcessMemory {
    static func footprint() -> (current: UInt64, peak: UInt64)? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return (info.phys_footprint, UInt64(max(info.ledger_phys_footprint_peak, 0)))
    }
}
