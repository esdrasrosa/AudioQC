// swift-tools-version:5.9
import PackageDescription

// Testes: `swift run -c release audioqc selftest` funciona só com o Command Line
// Tools; `swift test` (XCTest) exige o Xcode completo.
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
    // motor sem janelas (medição + mesa + interface web com controles): roda no Windows e no Linux
    .target(name: "AudioQCEngine", dependencies: ["AudioQCCore", "AudioQCAI"]),
    .executableTarget(name: "audioqc", dependencies: ["AudioQCCore", "AudioQCAI", "AudioQCEngine"]),
    .testTarget(name: "AudioQCCoreTests", dependencies: ["AudioQCCore", "AudioQCAI"]),
]

#if !os(macOS)
// AudioQC para Windows (também compila no Linux): motor + captura pelo miniaudio + interface no navegador.
products.append(.executable(name: "AudioQCWin", targets: ["AudioQCWin"]))
targets.append(.target(
    name: "CMiniaudio",
    path: "Sources/CMiniaudio",
    exclude: ["miniaudio.h"],
    cSettings: [.unsafeFlags(["-w"])],      // o miniaudio gera muitos avisos inofensivos
    linkerSettings: [
        .linkedLibrary("dl", .when(platforms: [.linux])),
        .linkedLibrary("pthread", .when(platforms: [.linux])),
        .linkedLibrary("m", .when(platforms: [.linux])),
        .linkedLibrary("ole32", .when(platforms: [.windows])),
    ]
))
targets.append(.executableTarget(
    name: "AudioQCWin",
    dependencies: ["AudioQCCore", "AudioQCEngine", "CMiniaudio"]
))
#endif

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
    platforms: [.macOS("14.2")],   // Core Audio Taps exigem 14.2+
    products: products,
    targets: targets
)
