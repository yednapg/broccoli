import BroccoliCore
import Darwin
import Foundation
import XCTest
@testable import BroccoliApp

@MainActor
final class ApplicationCatalogServiceTests: XCTestCase {
    func testFindsHiddenApplicationLinksAcrossStandardRoots() async throws {
        let fileManager = FileManager.default
        let folder = fileManager.temporaryDirectory
            .appendingPathComponent("BroccoliCatalog-\(UUID().uuidString)", isDirectory: true)
        let applications = folder.appendingPathComponent("Applications", isDirectory: true)
        let utilities = folder.appendingPathComponent("System/Applications/Utilities", isDirectory: true)
        let targets = folder.appendingPathComponent("Bundles", isDirectory: true)
        for directory in [applications, utilities, targets] {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        defer { try? fileManager.removeItem(at: folder) }

        let editor = applications.appendingPathComponent("Example Editor.app")
        let viewer = utilities.appendingPathComponent("Example Viewer.app")
        let broken = utilities.appendingPathComponent("Broken Link.app")
        let editorTarget = targets.appendingPathComponent("Editor.app")
        let viewerTarget = targets.appendingPathComponent("Viewer.app")
        for app in [editorTarget, viewerTarget, applications.appendingPathComponent(".hidden/Helper.app")] {
            try writeApp(at: app)
        }
        for (link, target) in [
            (editor, editorTarget), (viewer, viewerTarget), (broken, targets.appendingPathComponent("Missing.app")),
        ] {
            try fileManager.createSymbolicLink(at: link, withDestinationURL: target)
            let result = link.withUnsafeFileSystemRepresentation { path in
                lchflags(path, UInt32(UF_HIDDEN))
            }
            XCTAssertEqual(result, 0, "Could not hide \(link.lastPathComponent)")
        }

        let service = ApplicationCatalogService(
            store: CatalogStore(fileURL: folder.appendingPathComponent("catalog.plist")),
            standardRoots: [applications, utilities.deletingLastPathComponent()],
            watchedRoots: []
        )
        service.consumeInitialMetadataPaths([])
        let discovered = expectation(description: "Both hidden app links are searchable")
        service.onCatalogChanged = { apps in
            XCTAssertEqual(Set(apps.map(\.path)), [editor.path, viewer.path])
            let matches = SearchEngine().search(
                query: "example editor",
                snapshot: SearchSnapshot(entries: apps.map(\.searchEntry)),
                usage: [:]
            )
            XCTAssertEqual(matches.first?.entry.id, "app:\(editor.path)")
            discovered.fulfill()
        }
        service.start()
        await fulfillment(of: [discovered], timeout: 5)

        let removed = expectation(description: "Refreshing removes a link with a missing bundle")
        service.onCatalogChanged = { apps in
            XCTAssertEqual(apps.map(\.path), [viewer.path])
            removed.fulfill()
        }
        try fileManager.removeItem(at: editorTarget)
        service.refresh()
        await fulfillment(of: [removed], timeout: 5)
        withExtendedLifetime(service) {}
    }

    func testFindsSafariFromApplicationsWithoutSpotlight() async throws {
        let applications = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let safari = applications.appendingPathComponent("Safari.app", isDirectory: true)
        guard FileManager.default.fileExists(atPath: safari.appendingPathComponent("Contents/Info.plist").path)
        else { throw XCTSkip("Safari is unavailable at its standard application path") }

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("BroccoliCatalog-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let service = ApplicationCatalogService(
            store: CatalogStore(fileURL: folder.appendingPathComponent("catalog.plist")),
            standardRoots: [applications],
            watchedRoots: []
        )
        service.consumeInitialMetadataPaths([])
        let discovered = expectation(description: "The standard scan discovers Safari")
        service.onCatalogChanged = { apps in
            let safariApps = apps.filter { $0.bundleIdentifier == "com.apple.Safari" }
            guard !safariApps.isEmpty else { return }
            XCTAssertEqual(safariApps.map(\.path), [safari.path])
            let matches = SearchEngine().search(
                query: "safari",
                snapshot: SearchSnapshot(entries: apps.map(\.searchEntry)),
                usage: [:]
            )
            XCTAssertEqual(matches.first?.entry.id, "app:\(safari.path)")
            discovered.fulfill()
        }

        service.start()
        await fulfillment(of: [discovered], timeout: 5)
        withExtendedLifetime(service) {}
    }

    func testSameNamedSpotlightCopiesDisappearWhenTheirBuildFoldersAreDeleted() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("BroccoliCatalog-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let applications = folder.appendingPathComponent("Applications", isDirectory: true)
        let builds = folder.appendingPathComponent("Builds", isDirectory: true)
        let name = "Mail Preview.app"
        let installedApp = applications.appendingPathComponent(name, isDirectory: true)
        let firstCopy = builds.appendingPathComponent("First/\(name)", isDirectory: true)
        let secondCopy = builds.appendingPathComponent("Second/\(name)", isDirectory: true)
        for app in [installedApp, firstCopy, secondCopy] {
            try writeApp(at: app)
        }
        let missingCopy = builds.appendingPathComponent("Old/\(name)", isDirectory: true)
        let store = CatalogStore(fileURL: folder.appendingPathComponent("catalog.plist"))
        try await store.save([installedApp, missingCopy].map { app in
            CachedApplication(
                path: app.path,
                bundleIdentifier: nil,
                displayName: "Mail Preview",
                modifiedAt: nil
            )
        })

        let service = ApplicationCatalogService(
            store: store,
            standardRoots: [applications],
            watchedRoots: [applications]
        )
        let discovered = expectation(description: "Both live copies are searchable")
        let removed = expectation(description: "Only the installed app remains searchable")
        let engine = SearchEngine()
        var sentMetadata = false
        var sawCopies = false
        var sawRemoval = false
        service.onCatalogChanged = { [weak service] apps in
            XCTAssertFalse(apps.contains { $0.path == missingCopy.path })
            let matches = engine.search(
                query: "mail preview",
                snapshot: SearchSnapshot(entries: apps.map(\.searchEntry)),
                usage: [:]
            )
            if !sentMetadata {
                sentMetadata = true
                // Supply the initial Spotlight results. No removal delta is delivered.
                service?.consumeInitialMetadataPaths([firstCopy.path, secondCopy.path, missingCopy.path])
            } else if matches.count == 3, !sawCopies {
                sawCopies = true
                discovered.fulfill()
            } else if sawCopies, matches.count == 1, !sawRemoval {
                XCTAssertEqual(matches.first?.entry.id, "app:\(installedApp.path)")
                sawRemoval = true
                removed.fulfill()
            }
        }

        service.start()
        await fulfillment(of: [discovered], timeout: 5)
        try FileManager.default.removeItem(at: builds)
        await fulfillment(of: [removed], timeout: 5)
        withExtendedLifetime(service) {}
    }

    func testDiscoversInstallsAndRemovalsAfterStartup() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("BroccoliCatalog-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let existingRoot = folder.appendingPathComponent("Existing", isDirectory: true)
        let newRoot = folder.appendingPathComponent("Applications", isDirectory: true)
        let existingApp = existingRoot.appendingPathComponent("Existing.app", isDirectory: true)
        let installedApp = newRoot.appendingPathComponent("Mail Preview.app", isDirectory: true)
        try writeApp(at: existingApp)

        let store = CatalogStore(fileURL: folder.appendingPathComponent("catalog.plist"))
        try await store.save([
            CachedApplication(
                path: installedApp.path,
                bundleIdentifier: nil,
                displayName: "Mail Preview",
                modifiedAt: nil
            ),
        ])
        let service = ApplicationCatalogService(
            store: store,
            standardRoots: [existingRoot, newRoot],
            watchedRoots: [newRoot]
        )
        let ready = expectation(description: "Initial scan removes a stale cached bundle")
        let added = expectation(description: "Creating the Applications folder discovers its app")
        let removed = expectation(description: "Deleting the app updates the catalog")
        let engine = SearchEngine()
        var isReady = false
        var addedApp = false
        var removedApp = false
        service.onCatalogChanged = { applications in
            let paths = Set(applications.map(\.path))
            guard paths.contains(existingApp.path) else { return }
            let results = engine.search(
                query: "mail preview",
                snapshot: SearchSnapshot(entries: applications.map(\.searchEntry)),
                usage: [:]
            )
            if !isReady {
                isReady = true
                XCTAssertFalse(paths.contains(installedApp.path))
                XCTAssertTrue(results.isEmpty)
                ready.fulfill()
            } else if paths.contains(installedApp.path), !addedApp {
                addedApp = true
                XCTAssertEqual(results.first?.entry.title, "Mail Preview")
                added.fulfill()
            } else if addedApp, !paths.contains(installedApp.path), !removedApp {
                removedApp = true
                XCTAssertTrue(results.isEmpty)
                removed.fulfill()
            }
        }

        service.start()
        await fulfillment(of: [ready], timeout: 5)
        try writeApp(at: installedApp)
        await fulfillment(of: [added], timeout: 5)
        try FileManager.default.removeItem(at: installedApp)
        await fulfillment(of: [removed], timeout: 5)
        withExtendedLifetime(service) {}
    }

    private func writeApp(at url: URL) throws {
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = [
            "CFBundleName": url.deletingPathExtension().lastPathComponent,
            "CFBundlePackageType": "APPL",
            "CFBundleExecutable": "Fixture",
        ]
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
    }
}
