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
        // Ações (Lixeira). Fica fora do motor para que ele continue somente leitura.
        .target(
            name: "MacDoctorActions",
            dependencies: ["MacDoctorCore"]
        ),
        // CLI fina em cima do motor.
        .executableTarget(
            name: "macdoctor",
            dependencies: ["MacDoctorCore", "MacDoctorActions"]
        ),
        // App com janelas (M6), em cima do mesmo motor. `scripts/build-app.sh` monta o .app.
        .executableTarget(
            name: "MacDoctorApp",
            dependencies: ["MacDoctorCore", "MacDoctorActions"]
        ),
        .testTarget(
            name: "MacDoctorAppTests",
            dependencies: ["MacDoctorApp"]
        ),
        .testTarget(
            name: "MacDoctorCoreTests",
            dependencies: ["MacDoctorCore"]
        ),
        .testTarget(
            name: "MacDoctorActionsTests",
            dependencies: ["MacDoctorActions", "MacDoctorCore"]
        ),
    ]
)
