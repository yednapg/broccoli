import AppKit
import XCTest
@testable import BroccoliApp

@MainActor
final class ApplicationIconAssetTests: XCTestCase {
    func testCompiledArtworkFillsTheNativeMaskWithoutAnExtraNeutralFrame() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let developer = URL(fileURLWithPath: ProcessInfo.processInfo.environment["DEVELOPER_DIR"]
            ?? "/Applications/Xcode.app/Contents/Developer")
        let tool = developer.deletingLastPathComponent()
            .appendingPathComponent("Applications/Icon Composer.app/Contents/Executables/ictool")
        guard FileManager.default.isExecutableFile(atPath: tool.path) else {
            throw XCTSkip("Icon Composer export requires the supported full-Xcode toolchain")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for asset in ["Broccoli", "BroccoliBeta", "BroccoliAlpha"] {
            for rendition in ["Default", "Dark"] {
                let output = directory.appendingPathComponent("\(asset)-\(rendition).png")
                let process = Process()
                process.executableURL = tool
                process.arguments = [root.appendingPathComponent("Support/\(asset).icon").path,
                    "--export-image", "--output-file", output.path, "--platform", "macOS",
                    "--rendition", rendition, "--width", "256", "--height", "256", "--scale", "1"]
                process.standardOutput = FileHandle.nullDevice
                try process.run()
                process.waitUntilExit()
                XCTAssertEqual(process.terminationStatus, 0)
                let bitmap = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: output)))
                // Padding must not introduce a second neutral frame inside the system mask.
                let color = try XCTUnwrap(bitmap.colorAt(x: 12, y: 128)?.usingColorSpace(.sRGB))
                XCTAssertGreaterThan(color.alphaComponent, 0.99, "\(asset) \(rendition)")
                if rendition == "Dark" {
                    XCTAssertLessThan(max(color.redComponent, color.greenComponent, color.blueComponent),
                                      0.16, "Dark keeps the original black background.")
                } else if asset == "Broccoli" {
                    XCTAssertGreaterThan(color.greenComponent, color.redComponent + 0.06)
                    XCTAssertGreaterThan(color.greenComponent, color.blueComponent + 0.02)
                } else if asset == "BroccoliAlpha" {
                    XCTAssertGreaterThan(color.redComponent, color.blueComponent + 0.2)
                    XCTAssertGreaterThan(color.greenComponent, color.blueComponent + 0.1)
                } else {
                    XCTAssertGreaterThan(color.blueComponent, color.greenComponent + 0.06)
                    XCTAssertGreaterThan(color.redComponent, color.greenComponent + 0.06)
                }
                if asset == "BroccoliBeta" {
                    var violetSamples = 0
                    for x in stride(from: 32, to: 224, by: 4) {
                        for y in stride(from: 32, to: 224, by: 4) {
                            guard let ink = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                            if ink.blueComponent > ink.greenComponent + 0.08,
                               ink.redComponent > ink.greenComponent + 0.06 {
                                violetSamples += 1
                            }
                        }
                    }
                    XCTAssertGreaterThan(violetSamples, 20, "Beta retains violet artwork in both appearances.")
                }
                if asset == "BroccoliAlpha" {
                    var yellowSamples = 0
                    for x in stride(from: 32, to: 224, by: 4) {
                        for y in stride(from: 32, to: 224, by: 4) {
                            guard let ink = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                            if ink.redComponent > ink.blueComponent + 0.2,
                               ink.greenComponent > ink.blueComponent + 0.1 {
                                yellowSamples += 1
                            }
                        }
                    }
                    XCTAssertGreaterThan(yellowSamples, 20, "Alpha retains yellow artwork in both appearances.")
                }
            }
        }
    }
}
