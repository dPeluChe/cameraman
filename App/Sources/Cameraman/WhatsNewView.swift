import SwiftUI

/// Shown once after an update, and from Help → What's New in Cameraman.
struct WhatsNewView: View {
    let notes: [ReleaseNotes]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: Spacing.xs) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                    .accessibilityHidden(true)
                Text("What's New in Cameraman").font(.title2.bold())
                if let version = notes.first?.version {
                    Text("Version \(version)").font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(.top, Spacing.xxl)
            .padding(.bottom, Spacing.lg)

            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    ForEach(notes) { release in
                        if release.version != notes.first?.version {
                            Text("Version \(release.version)").font(.headline).padding(.top, Spacing.sm)
                        }
                        ForEach(release.items) { row($0) }
                    }
                }
                .padding(.horizontal, Spacing.xxl)
                .padding(.bottom, Spacing.lg)
            }

            Divider()
            HStack {
                Link("Full changelog", destination: AppLinks.changelog)
                Spacer()
                Button("Continue") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(Spacing.lg)
        }
        .modalFrame(.large)
    }

    private func row(_ item: ReleaseNotes.Item) -> some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            IconBadge(icon: item.icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.headline)
                Text(item.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct WhatsNewMenuItem: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("What's New in Cameraman") {
            openWindow(id: WindowID.mainEditor)
            WhatsNewCenter.shared.showLatest()
        }
    }
}
