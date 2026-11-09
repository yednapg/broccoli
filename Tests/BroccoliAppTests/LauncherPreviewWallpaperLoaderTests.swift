import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import BroccoliApp

/// Image decoding and temporary files only; no desktop capture, windows, or AppKit.
@MainActor
final class LauncherPreviewWallpaperLoaderTests: XCTestCase {
    func testDownsamplingPreservesAspectRatioAndHonorsRequestedBound() async throws {
        let url = try writeImage(width: 1_800, height: 900)
        defer { try? FileManager.default.removeItem(at: url) }

        let data = await LauncherPreviewWallpaperLoader.thumbnail(at: url, maxPixelSize: 128)
        let image = try decodedImage(data)
        XCTAssertEqual(image.width, 128)
        XCTAssertEqual(image.height, 64)
    }

    func testThumbnailRetainsOriginalSizeForNaturalDesktopScaling() async throws {
        let url = try writeImage(width: 1_800, height: 900)
        defer { try? FileManager.default.removeItem(at: url) }

        let result = await LauncherPreviewWallpaperLoader.thumbnail(at: url, maxPixelSize: 128)
        let thumbnail = try XCTUnwrap(result)
        XCTAssertEqual(thumbnail.sourceSize, CGSize(width: 1_800, height: 900))
        let image = thumbnail.image
        XCTAssertEqual(image.width, 128)
        XCTAssertEqual(image.height, 64)
    }

    func testPublicWallpaperSymbolicLinkResolvesToItsImage() async throws {
        let imageURL = try writeImage(width: 200, height: 100)
        let linkURL = temporaryURL(extension: "heic")
        defer {
            try? FileManager.default.removeItem(at: linkURL)
            try? FileManager.default.removeItem(at: imageURL)
        }
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: imageURL)

        let result = await LauncherPreviewWallpaperLoader.thumbnail(at: linkURL, maxPixelSize: 80)
        let thumbnail = try XCTUnwrap(result)
        XCTAssertEqual(thumbnail.sourceSize, CGSize(width: 200, height: 100))
        let image = thumbnail.image
        XCTAssertEqual(image.width, 80)
        XCTAssertEqual(image.height, 40)
    }

    func testLargeRequestedSizeStillCapsTheRetainedWallpaper() async throws {
        let url = try writeImage(width: 1_800, height: 900)
        defer { try? FileManager.default.removeItem(at: url) }

        let data = await LauncherPreviewWallpaperLoader.thumbnail(at: url, maxPixelSize: .max)
        let image = try decodedImage(data)
        XCTAssertEqual(image.width, 1_600)
        XCTAssertEqual(image.height, 800)
    }

    func testSmallWallpaperDoesNotUpscale() async throws {
        let url = try writeImage(width: 16, height: 8)
        defer { try? FileManager.default.removeItem(at: url) }

        let data = await LauncherPreviewWallpaperLoader.thumbnail(at: url)
        let image = try decodedImage(data)
        XCTAssertEqual(image.width, 16)
        XCTAssertEqual(image.height, 8)
    }

    func testThumbnailAppliesImageOrientation() async throws {
        let url = try writeImage(width: 100, height: 40, orientation: 6)
        defer { try? FileManager.default.removeItem(at: url) }

        let result = await LauncherPreviewWallpaperLoader.thumbnail(at: url, maxPixelSize: 64)
        let thumbnail = try XCTUnwrap(result)
        XCTAssertEqual(thumbnail.sourceSize, CGSize(width: 40, height: 100))
        let image = thumbnail.image
        XCTAssertEqual(image.height, 64)
        XCTAssertLessThan(image.width, image.height)
    }

    func testMissingCorruptDirectoryAndNonFileInputsFailGracefully() async throws {
        let url = temporaryURL(extension: "dat")
        defer { try? FileManager.default.removeItem(at: url) }
        let missing = await LauncherPreviewWallpaperLoader.thumbnail(at: url)
        XCTAssertNil(missing)
        try Data("not an image".utf8).write(to: url)
        let corrupt = await LauncherPreviewWallpaperLoader.thumbnail(at: url)
        XCTAssertNil(corrupt)
        let directory = await LauncherPreviewWallpaperLoader.thumbnail(at: FileManager.default.temporaryDirectory)
        XCTAssertNil(directory)
        let remote = await LauncherPreviewWallpaperLoader.thumbnail(at: URL(string: "https://example.invalid/wallpaper.png")!)
        XCTAssertNil(remote)
        let invalidSize = await LauncherPreviewWallpaperLoader.thumbnail(at: url, maxPixelSize: 0)
        XCTAssertNil(invalidSize)
    }

    func testCanceledRequestDoesNotPublishWallpaperData() async throws {
        let url = try writeImage(width: 100, height: 40)
        defer { try? FileManager.default.removeItem(at: url) }

        let work = Task {
            await Task.yield()
            return await LauncherPreviewWallpaperLoader.thumbnail(at: url)
        }
        work.cancel()
        let data = await work.value
        XCTAssertNil(data)
    }

    private func decodedImage(_ thumbnail: LauncherPreviewWallpaperLoader.Thumbnail?) throws -> CGImage {
        try XCTUnwrap(thumbnail).image
    }

    private func temporaryURL(extension pathExtension: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("Broccoli-wallpaper-test-\(UUID().uuidString)")
            .appendingPathExtension(pathExtension)
    }

    private func writeImage(width: Int, height: Int, orientation: Int = 1) throws -> URL {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let url = temporaryURL(extension: "jpg")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }
}
