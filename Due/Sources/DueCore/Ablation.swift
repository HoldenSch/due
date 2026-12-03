import Foundation

/// Evaluation only: names of agent-system components to switch off, so each one's contribution can be measured by replay.
/// Empty in the app. `due-eval --ablate a,b` fills it. Names are listed in eval/README.md.
public enum Ablation {
    nonisolated(unsafe) public static var off: Set<String> = []
    @inline(__always) static func on(_ k: String) -> Bool { !off.contains(k) }
}
