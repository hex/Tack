// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Tack",
    platforms: [.macOS(.v27)],
    products: [
        .library(name: "TackCore", targets: ["TackCore"]),
        .executable(name: "tack", targets: ["tack"]),
        .executable(name: "make-fixture", targets: ["make-fixture"]),
        .executable(name: "bench-report", targets: ["bench-report"]),
        .executable(name: "bench-marks-report", targets: ["bench-marks-report"]),
    ],
    dependencies: [
        // Checks for updates of Tack.app and installs them.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0"),
    ],
    targets: [
        .target(name: "TackCore"),
        // What the app shows and how it moves, without AppKit or Metal, so the tests can import it.
        .target(name: "TackViewer", dependencies: ["TackCore"]),
        // Bench mode's frame log, the rules that count its slow frames, cold open and time to sharp,
        // and its memory budget. The paths the scenarios play are TackApp's.
        .target(name: "TackBench", dependencies: ["TackCore", "TackViewer"]),
        .executableTarget(name: "tack", dependencies: ["TackCore"]),
        .executableTarget(name: "make-fixture"),
        .executableTarget(name: "bench-report", dependencies: ["TackBench"]),
        // Reads one traced bench launch: the exports of its recording, its bench log and its process
        // peak, for scripts/bench-marks. Outside Tack.app.
        .executableTarget(name: "bench-marks-report", dependencies: ["TackBench"]),
        // The app's executable. scripts/build-app puts it in Tack.app as Contents/MacOS/Tack,
        // with Info.plist and the compiled Shaders.metal; the name differs from `tack` because
        // the build folder sits on a case-insensitive volume. It finds Sparkle.framework in the
        // app's Contents/Frameworks, where the script puts it.
        .executableTarget(
            name: "TackApp",
            dependencies: ["TackCore", "TackViewer", "TackBench", .product(name: "Sparkle", package: "Sparkle")],
            exclude: ["Info.plist", "Shaders.metal"],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        // The tests run the tack, make-fixture and bench-report commands; depending on them rebuilds
        // them before every test run. They import bench-marks-report to read synthetic exports.
        .testTarget(
            name: "TackTests",
            dependencies: [
                "TackCore", "TackViewer", "TackBench", "tack", "make-fixture", "bench-report", "bench-marks-report",
            ]),
    ]
)

// Makes a board with comments and sends them, for trials by hand of tack wait. Only a debug build with this variable set has it,
// so neither swift build nor scripts/build-app makes it.
if Context.environment["TACK_COMMENTS_FIXTURE"] != nil {
    package.targets.append(.executableTarget(name: "comments-fixture", dependencies: ["TackCore"]))
}
