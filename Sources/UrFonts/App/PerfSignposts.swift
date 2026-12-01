import os

/// Signposts for the Instruments scroll and font-loading passes. They are cheap
/// enough for Release and make frame gaps attributable without a debugger.
enum PerfSignposts {
    static let scroll = OSSignposter(
        subsystem: "com.10k24.urfonts",
        category: "scroll"
    )
    static let font = OSSignposter(
        subsystem: "com.10k24.urfonts",
        category: "font"
    )
    static let layout = OSSignposter(
        subsystem: "com.10k24.urfonts",
        category: "layout"
    )
}
