import DesignSystem
import HyroxCore
import SwiftUI

/// Profile's data rows, for guests too: take a copy of everything, and
/// read the policies.
struct YourDataRows: View {
    @Environment(AppModel.self) private var app
    @State private var file: URL?
    @State private var problem: String?
    @State private var isPreparing = false

    init() {}

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            if app.profile.isAvailable {
                if let file {
                    ShareLink(item: file) { label("Save My Data File", symbol: "square.and.arrow.up") }
                } else {
                    Button { Task { await prepare() } } label: {
                        label(isPreparing ? "Preparing your data" : "Download My Data", symbol: "arrow.down.doc.fill")
                    }
                    .disabled(isPreparing)
                    .accessibilityIdentifier("downloadData")
                }
                if let problem {
                    Label(problem, systemImage: "exclamationmark.circle.fill")
                        .font(Typo.caption).foregroundStyle(Palette.danger)
                }
            }
            PolicyLinks()
        }
        .onDisappear(perform: removeFile)
    }

    private func label(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(Typo.subheadStrong).foregroundStyle(Palette.accentText)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
    }

    private func prepare() async {
        isPreparing = true
        problem = nil
        defer { isPreparing = false }
        do {
            file = try await app.profile.exportData()
        } catch {
            problem = (error as? CoreAPIError)?.message ?? error.localizedDescription
        }
    }

    /// The copy isn't left on the phone.
    private func removeFile() {
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
    }
}

/// Privacy Policy and the separate health data policy, on the web.
struct PolicyLinks: View {
    @Environment(AppModel.self) private var app

    init() {}

    var body: some View {
        if let site = app.config?.coreAPIURL {
            HStack(spacing: Metrics.space4) {
                Link("Privacy Policy", destination: site.appendingPathComponent("privacy"))
                Link("Health Data Privacy", destination: site.appendingPathComponent("health-privacy"))
            }
            .font(Typo.caption)
            .foregroundStyle(Palette.accentText)
            .frame(maxWidth: .infinity, minHeight: 44)
        }
    }
}
