import Foundation

if CommandLine.arguments.contains("--perf-scroll") {
    PerfScroll.run()
} else if Headless.isRequested {
    Headless.run()
} else {
    UrFontsApp.main()
}
