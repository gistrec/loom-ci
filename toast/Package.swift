// swift-tools-version:5.9
import PackageDescription

let package = Package(name: "toast", targets: [
    .target(name: "PlatformWindowsToastNative", linkerSettings: [.linkedLibrary("ole32", .when(platforms: [.windows]))]),
    .target(name: "ToastClient", linkerSettings: [.linkedLibrary("ole32", .when(platforms: [.windows]))]),
    .executableTarget(name: "toast-server", dependencies: ["PlatformWindowsToastNative"]),
    .testTarget(name: "ToastNativeTests", dependencies: ["PlatformWindowsToastNative", "ToastClient", "toast-server"]),
])
