@preconcurrency import AppKit
import SwiftUI

struct AboutSettingsPane: View {
    let onExportDiagnostics: () -> Void

    var body: some View {
        about
    }

    private var about: some View {
        Group {
            HStack(spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().scaledToFit().frame(width: 72, height: 72)
                VStack(alignment: .leading, spacing: 3) {
                    Text(AppIdentity.displayName).font(.system(size: 24, weight: .semibold))
                    Text("Version \(appVersion) (\(appBuild))").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, SettingsShellLayout.rowHorizontalPadding)
            .id("Version")
            NativeSettingsCard("Support") {
                Link(destination: AboutSettingsLinks.github) {
                    NativeSettingsRow(title: "GitHub", subtitle: "Downloads and release notes on GitHub") {
                        Image(systemName: "arrow.up.forward.square")
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                Button(action: onExportDiagnostics) {
                    NativeSettingsRow(symbol: "square.and.arrow.up", title: "Export Diagnostics", subtitle: "Create a sanitized local report") {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 4) {
                Text("© 2026 Gaurav Pandey.")
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 11))
            .frame(maxWidth: .infinity)
        }
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development"
    }

    private var appBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "Local"
    }

}

private enum AboutSettingsLinks {
    static let github = URL(string: "https://github.com/yednapg/broccoli-releases")!
}
