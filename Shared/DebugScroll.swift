#if DEBUG && !os(tvOS)
import UIKit

/// `-debugScroll YES` : fait défiler la plus grande liste de l'écran de haut en bas puis de bas en
/// haut, en continu, pour mesurer la fluidité sans toucher l'écran. Absent des builds Release.
enum DebugScroll {
    static func run() async {
        guard UserDefaults.standard.bool(forKey: "debugScroll") else { return }
        try? await Task.sleep(for: .seconds(4))
        // Un pas qui prend bien plus que ses 16 ms : le fil principal était occupé, l'image a sauté.
        var hitches = 0, worst = Duration.zero
        defer { print("debugScroll: \(hitches) à-coups > 50 ms, le pire \(worst.formatted(.units(allowed: [.milliseconds])))") }
        for pass in 0 ..< 4 {
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            let scrolls = windows.flatMap(all).filter { $0.window != nil && !$0.isHidden && $0.contentSize.height > $0.bounds.height * 1.5 }
            guard let scroll = scrolls.max(by: { $0.contentSize.height < $1.contentSize.height }) else { return }
            let bottom = scroll.contentSize.height - scroll.bounds.height
            // Par petits pas, comme un doigt : 60 pas par seconde.
            let steps = 240
            for step in 0 ... steps {
                let progress = Double(step) / Double(steps)
                let y = (pass % 2 == 0 ? progress : 1 - progress) * bottom
                scroll.setContentOffset(CGPoint(x: 0, y: y - scroll.adjustedContentInset.top), animated: false)
                let start = ContinuousClock.now
                try? await Task.sleep(for: .milliseconds(16))
                let took = ContinuousClock.now - start
                if took > .milliseconds(50) { hitches += 1 }
                worst = max(worst, took)
            }
        }
    }

    private static func all(in view: UIView) -> [UIScrollView] {
        (view as? UIScrollView).map { [$0] + $0.subviews.flatMap(all) } ?? view.subviews.flatMap(all)
    }
}
#endif
