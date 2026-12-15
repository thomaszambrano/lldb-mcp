// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "lldb-mcp",
    platforms: [.macOS(.v15)],  // exigido por el producto MCP del SDK 1.0
    products: [
        .executable(name: "lldb-mcp", targets: ["LLDBMCP"]),
        .library(name: "LLDBMCPCore", targets: ["LLDBMCPCore"]),
    ],
    dependencies: [
        // SwiftPM excluye los tags de prelanzamiento de .upToNextMajor, asi que va fijo.
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "1.0.0-rc.2")
    ],
    targets: [
        .executableTarget(name: "LLDBMCP", dependencies: ["LLDBMCPCore"]),
        .target(
            name: "LLDBMCPCore",
            dependencies: [.product(name: "MCP", package: "swift-sdk")]),
        .testTarget(name: "LLDBMCPCoreTests", dependencies: ["LLDBMCPCore"]),
    ]
)
