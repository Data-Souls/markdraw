import Foundation

@MainActor
struct CanvasTiming {
    typealias Operation = @MainActor @Sendable () -> Void

    private let currentDate: @MainActor @Sendable () -> Date
    private let scheduleOperation: @MainActor @Sendable (@escaping Operation) -> Void
    private let scheduleDelayedOperation: @MainActor @Sendable (
        TimeInterval,
        @escaping Operation
    ) -> Void

    init(
        now: @escaping @MainActor @Sendable () -> Date,
        schedule: @escaping @MainActor @Sendable (@escaping Operation) -> Void,
        scheduleAfter: @escaping @MainActor @Sendable (
            TimeInterval,
            @escaping Operation
        ) -> Void
    ) {
        currentDate = now
        scheduleOperation = schedule
        scheduleDelayedOperation = scheduleAfter
    }

    var now: Date {
        currentDate()
    }

    func schedule(_ operation: @escaping Operation) {
        scheduleOperation(operation)
    }

    func schedule(after delay: TimeInterval, _ operation: @escaping Operation) {
        scheduleDelayedOperation(delay, operation)
    }

    static let live = CanvasTiming(
        now: Date.init,
        schedule: { operation in
            DispatchQueue.main.async(execute: operation)
        },
        scheduleAfter: { delay, operation in
            DispatchQueue.main.asyncAfter(
                deadline: .now() + delay,
                execute: operation
            )
        }
    )
}
