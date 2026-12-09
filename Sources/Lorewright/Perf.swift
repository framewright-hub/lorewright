import AppKit
import SwiftUI

/// Measurements for the MVP acceptance (A3: a key under 16 ms at p99; B9: the world date redraws in under 100 ms).
/// Each step is the change plus one turn of the run loop and a display pass, as the user would see it.
enum Perf {
    static func settle(_ w: NSWindow?) {
        RunLoop.current.run(until: Date())
        w?.contentView?.layoutSubtreeIfNeeded()
        w?.displayIfNeeded()
    }

    static func stats(_ ms: [Double]) -> String {
        let s = ms.sorted()
        func p(_ q: Double) -> Double { s[min(s.count - 1, Int(Double(s.count - 1) * q))] }
        return String(format: "n=%d p50=%.1f ms p90=%.1f ms p99=%.1f ms max=%.1f ms", s.count, p(0.5), p(0.9), p(0.99), s.last ?? 0)
    }

    static func typing(_ model: AppModel, _ n: Int, report: String?) {
        guard let w = NSApp.windows.first(where: { $0.isVisible }),
              let tv = find(LoreTextView.self, in: w.contentView) else { write("no editor", report); return }
        w.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length / 2, length: 0))
        var ms: [Double] = []
        let text = Array("The salt road ran north past the old walls, and nobody spoke. ")
        for i in 0..<n {
            let t0 = CACurrentMediaTime()
            tv.insertText(String(text[i % text.count]), replacementRange: tv.selectedRange())
            settle(w)
            ms.append((CACurrentMediaTime() - t0) * 1000)
        }
        let words = model.totalWords, entries = model.world.entities.count
        write("typing in \(model.selectedScene?.wordCount ?? 0)-word scene, book \(words) words, \(entries) entries: \(stats(ms))", report)
    }

    static func worldDate(_ model: AppModel, _ n: Int, report: String?) {
        let w = NSApp.windows.first(where: { $0.isVisible })
        let r = model.dateRange
        var ms: [Double] = []
        for i in 0..<n {
            let t0 = CACurrentMediaTime()
            model.pinned = true
            model.worldDay = r.lowerBound + (r.upperBound - r.lowerBound) * (i % 20) / 20
            settle(w)
            ms.append((CACurrentMediaTime() - t0) * 1000)
        }
        write("world date in \(model.section.rawValue), \(model.world.entities.count) entries, \(model.world.facts.count) facts: \(stats(ms))", report)
    }

    static func find<T: NSView>(_ t: T.Type, in v: NSView?) -> T? {
        guard let v else { return nil }
        if let x = v as? T { return x }
        for s in v.subviews { if let x = find(t, in: s) { return x } }
        return nil
    }

    static func write(_ s: String, _ report: String?) {
        try? (s + "\n").write(toFile: report ?? "/dev/stdout", atomically: true, encoding: .utf8)
    }
}
