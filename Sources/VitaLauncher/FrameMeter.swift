import QuartzCore

/// Frame-time meter fed by the display link. Reports what the launcher actually delivered,
/// not what the display is capable of.
struct FrameMeter {
    private(set) var intervals: [Double] = []       // seconds between frames, recent window
    private(set) var works: [Double] = []           // seconds spent in our per-frame update
    private var last: Double?
    var capacity = 240
    var expectedInterval = 1.0 / 120

    // Totals since reset, for benchmarks.
    private(set) var totalFrames = 0
    private(set) var totalTime = 0.0
    private(set) var longFrames = 0                 // frames longer than 1.5x the display's interval
    private(set) var worst = 0.0

    mutating func frame(timestamp: Double, work: Double) {
        if let last {
            let dt = timestamp - last
            if dt > 0 && dt < 0.5 {                  // ignore gaps while hidden
                intervals.append(dt)
                if intervals.count > capacity { intervals.removeFirst(intervals.count - capacity) }
                totalFrames += 1
                totalTime += dt
                if dt > expectedInterval * 1.5 { longFrames += 1 }
                worst = max(worst, dt)
            }
        }
        works.append(work)
        if works.count > capacity { works.removeFirst(works.count - capacity) }
        last = timestamp
    }

    mutating func resetTotals() { totalFrames = 0; totalTime = 0; longFrames = 0; worst = 0; last = nil }
    mutating func pause() { last = nil }

    var fps: Double { intervals.isEmpty ? 0 : Double(intervals.count) / intervals.reduce(0, +) }
    var avgWorkMs: Double { works.isEmpty ? 0 : works.reduce(0, +) / Double(works.count) * 1000 }
    var maxWorkMs: Double { (works.max() ?? 0) * 1000 }
    var totalFPS: Double { totalTime > 0 ? Double(totalFrames) / totalTime : 0 }

    var summary: String {
        String(format: "%.0f fps · update %.2f ms avg, %.2f ms max", fps, avgWorkMs, maxWorkMs)
    }
    var totalsSummary: String {
        String(format: "frames %d over %.1f s = %.1f fps avg · long frames (>%.1f ms) %d (%.1f%%) · worst %.1f ms",
               totalFrames, totalTime, totalFPS, expectedInterval * 1500, longFrames,
               totalFrames > 0 ? Double(longFrames) / Double(totalFrames) * 100 : 0, worst * 1000)
    }
}
