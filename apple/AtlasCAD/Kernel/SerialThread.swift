import Foundation

/// Runs jobs one at a time on a dedicated thread. Dispatch and Swift
/// concurrency workers have 512 KB stacks, less than the 1 MB main-thread stack
/// the kernel was exercised with on Windows, so the size is set explicitly.
final class SerialThread: Sendable {
    private final class State: @unchecked Sendable {
        private let condition = NSCondition()
        private var jobs: [@Sendable () -> Void] = []
        private var stopped = false

        func add(_ job: @escaping @Sendable () -> Void) {
            condition.lock()
            jobs.append(job)
            condition.signal()
            condition.unlock()
        }

        func stop() {
            condition.lock()
            stopped = true
            condition.signal()
            condition.unlock()
        }

        /// Blocks for the next job. Queued jobs still run after `stop`.
        func next() -> (@Sendable () -> Void)? {
            condition.lock()
            defer { condition.unlock() }
            while jobs.isEmpty && !stopped { condition.wait() }
            return jobs.isEmpty ? nil : jobs.removeFirst()
        }
    }

    private let state: State

    init(name: String, stackSize: Int) {
        let state = State()
        self.state = state
        let thread = Thread {
            while let job = state.next() {
                autoreleasepool { job() }
            }
        }
        thread.name = name
        thread.stackSize = stackSize
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    deinit {
        state.stop()
    }

    func perform(_ job: @escaping @Sendable () -> Void) {
        state.add(job)
    }
}
