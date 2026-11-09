import CoreGraphics
import Foundation
import XCTest
@testable import BroccoliApp

/// Synthetic decoded images only. No desktop reads, windows, permissions, or input hooks.
@MainActor
final class LauncherPreviewWallpaperProviderTests: XCTestCase {
    func testPreloadAndConcurrentRequestsDecodeOnlyOnceAndStayCached() async throws {
        let expected = try fixture()
        var calls = 0
        let provider = LauncherPreviewWallpaperProvider(load: {
            calls += 1
            await Task.yield()
            return expected
        })
        provider.preload()
        provider.preload()
        let first = Task { await provider.thumbnail() }
        let second = Task { await provider.thumbnail() }
        let firstValue = await first.value
        let secondValue = await second.value
        XCTAssertTrue(try XCTUnwrap(firstValue).image === expected.image)
        XCTAssertTrue(try XCTUnwrap(secondValue).image === expected.image)
        let repeated = await provider.thumbnail()
        XCTAssertTrue(try XCTUnwrap(repeated).image === expected.image)
        XCTAssertTrue(provider.cachedThumbnail?.image === expected.image)
        XCTAssertEqual(calls, 1)
    }

    func testCancelingOneConsumerPreservesSharedLoadForAnother() async throws {
        let expected = try fixture()
        var calls = 0
        var completion: CheckedContinuation<LauncherPreviewWallpaperLoader.Thumbnail?, Never>?
        let provider = LauncherPreviewWallpaperProvider(load: {
            calls += 1
            return await withCheckedContinuation { completion = $0 }
        })
        let canceled = Task { await provider.thumbnail() }
        for _ in 0..<100 where completion == nil { await Task.yield() }
        let ready = try XCTUnwrap(completion)
        let other = Task { await provider.thumbnail() }
        canceled.cancel()
        ready.resume(returning: expected)
        let canceledValue = await canceled.value
        let otherValue = await other.value
        XCTAssertNil(canceledValue)
        XCTAssertTrue(try XCTUnwrap(otherValue).image === expected.image)
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(provider.cachedThumbnail?.image === expected.image)
    }

    func testUnavailableReferenceDoesNotRetryWheneverThePaneReopens() async {
        var calls = 0
        let provider = LauncherPreviewWallpaperProvider(load: {
            calls += 1
            return nil
        })
        let first = await provider.thumbnail()
        let second = await provider.thumbnail()
        provider.preload()
        XCTAssertNil(first)
        XCTAssertNil(second)
        XCTAssertEqual(calls, 1)
    }

    private func fixture() throws -> LauncherPreviewWallpaperLoader.Thumbnail {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 32, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 16))
        return .init(image: try XCTUnwrap(context.makeImage()), sourceSize: CGSize(width: 320, height: 160))
    }
}
