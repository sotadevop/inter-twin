import AppKit

/// Measures the first second after each crossing and prints one line to Terminal.
/// Only runs when the app is started with INTERTWIN_TIMING=1.
///
/// It tells three causes of a stutter apart: macOS sends no movement for a while (gap),
/// this app is too busy to handle it (delay), or the network is slow (round trip).
/// It contains only times, never positions or anything you do.
final class CrossingTimer {
    private static let duration: TimeInterval = 1

    /// Asks the link for its latest round trip, in seconds.
    var roundTrip: (() -> TimeInterval?)?

    private let isEnabled = ProcessInfo.processInfo.environment["INTERTWIN_TIMING"] == "1"
    private var startedAt: TimeInterval?
    private var edgeReachedAt: TimeInterval?
    private var marks: [String] = []
    private var lastMovementAt: TimeInterval = 0
    private var longestGap: (length: TimeInterval, at: TimeInterval) = (0, 0)
    private var longestDelay: TimeInterval = 0
    private var movements = 0

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func pointerIsAtEdge(_ isAtEdge: Bool) {
        if !isAtEdge { edgeReachedAt = nil } else if edgeReachedAt == nil { edgeReachedAt = now }
    }

    func start(eventTime: TimeInterval) {
        guard isEnabled else { return }
        let start = now
        startedAt = start
        marks = ["at edge \(milliseconds(start - (edgeReachedAt ?? start)))"]
        edgeReachedAt = nil
        lastMovementAt = eventTime
        longestGap = (0, 0)
        longestDelay = 0
        movements = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + CrossingTimer.duration) { [weak self] in
            guard let self, self.startedAt == start else { return }
            self.report()
        }
    }

    func mark(_ name: String) {
        guard let startedAt else { return }
        marks.append("\(name) \(milliseconds(now - startedAt))")
    }

    /// - Parameter eventTime: when the trackpad reported the movement, on the same clock as `now`
    func moved(eventTime: TimeInterval) {
        guard let startedAt else { return }
        movements += 1
        let gap = eventTime - lastMovementAt
        if gap > longestGap.length { longestGap = (gap, eventTime - startedAt) }
        longestDelay = max(longestDelay, now - eventTime)
        lastMovementAt = eventTime
    }

    private func report() {
        startedAt = nil
        let trip = roundTrip?().map(milliseconds) ?? "unknown"
        let line = "Crossing in ms: \(marks.joined(separator: ", ")); \(movements) movements, "
            + "longest gap \(milliseconds(longestGap.length)) ending at \(milliseconds(longestGap.at)), "
            + "longest delay \(milliseconds(longestDelay)), round trip \(trip)\n"
        FileHandle.standardError.write(Data(line.utf8))
    }

    private func milliseconds(_ seconds: TimeInterval) -> String { String(Int((seconds * 1000).rounded())) }
}
