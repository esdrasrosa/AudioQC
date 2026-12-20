// swift-tools-version:5.9
import PackageDescription

// AudioQC — medição de transmissão (LUFS, True Peak, LRA, ruído, RTA, fase)
// O núcleo (AudioQCCore) é Swift puro e compila em macOS e Linux.
// O app de barra de menus (AudioQCApp) só compila em macOS 14.2+.
var products: [Product] = [
    .library(name: "AudioQCCore", targets: ["AudioQCCore"]),
    .executable(name: "audioqc", targets: ["audioqc"]),
]
var targets: [Target] = [
    .target(name: "AudioQCCore"),
    .target(name: "AudioQCAI", dependencies: ["AudioQCCore"]),
    .executableTarget(name: "audioqc", dependencies: ["AudioQCCore", "AudioQCAI"]),
    .testTarget(name: "AudioQCCoreTests", dependencies: ["AudioQCCore", "AudioQCAI"]),
]

#if os(macOS)
products.append(.executable(name: "AudioQCApp", targets: ["AudioQCApp"]))
// Rode pelo scripts/build-app.sh: ele empacota um .app com Info.plist
// (textos de permissão de áudio) e assina ad-hoc — necessário para o TCC.
targets.append(.executableTarget(
    name: "AudioQCApp",
    dependencies: ["AudioQCCore", "AudioQCAI"]
))
#endif

let package = Package(
    name: "AudioQC",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
