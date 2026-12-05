// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacDoctor",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "MacDoctorCore", targets: ["MacDoctorCore"]),
        .executable(name: "macdoctor", targets: ["macdoctor"]),
    ],
    targets: [
        // Motor: sem dependências externas, sem UI, somente leitura.
        .target(
            name: "MacDoctorCore",
            resources: [.process("Resources")]
        ),
        // CLI fina em cima do motor. A UI SwiftUI futura usará o mesmo motor.
        .executableTarget(
            name: "macdoctor",
            dependencies: ["MacDoctorCore"]
        ),
        .testTarget(
            name: "MacDoctorCoreTests",
            dependencies: ["MacDoctorCore"]
        ),
    ]
)
