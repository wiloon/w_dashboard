// Display-time helpers (docs/sdd.md §9.4, ADR-017). Pure functions, covered
// by docs/test-vectors/display-time/.

import Foundation

/// `just now` / `9 min ago` / `3 h ago` / `2 d ago` (§9.4 step 2). A negative
/// age (clock moved back) reads as `just now`.
public func relativeAge(now: Int64, then: Int64) -> String {
    let d = now - then
    if d < 60 { return "just now" }
    if d < 3600 { return "\(d / 60) min ago" }
    if d < 86_400 { return "\(d / 3600) h ago" }
    return "\(d / 86_400) d ago"
}
