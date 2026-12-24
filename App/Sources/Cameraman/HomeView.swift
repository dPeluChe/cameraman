import EngineKit
import SwiftUI

/// Main window with no project open: ways to start, then recent projects or, the first time, how it works.
struct HomeView<ContextMenu: View>: View {
    let projects: [ProjectSummary]
    let hasLoaded: Bool
    let onRecord: () -> Void
    let onNewProject: () -> Void
    let onImport: () -> Void
    let onOpen: (ProjectId) -> Void
    @ViewBuilder let contextMenu: (ProjectSummary) -> ContextMenu

    private var isNewUser: Bool { hasLoaded && projects.isEmpty }

    var body: some View {
        GeometryReader { area in
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xxl) {
                    header
                    actions
                    if isNewUser {
                        steps
                    } else if !projects.isEmpty {
                        recents
                    }
                }
                .frame(maxWidth: 820)
                .padding(Spacing.xxl)
                .frame(maxWidth: .infinity, minHeight: area.size.height)
            }
        }
        .background(alignment: .top) {
            LinearGradient(colors: [Color.accentColor.opacity(0.12), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 280)
        }
    }

    private var header: some View {
        HStack(spacing: Spacing.lg) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(isNewUser ? "Welcome to Cameraman" : "What are you making today?")
                    .font(.largeTitle.bold())
                Text("Record your screen, camera and voice, then edit and export on your Mac.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: Spacing.md) {
            HomeAction(icon: "record.circle", title: "New Recording", detail: "Screen, camera and mic",
                       isPrimary: true, action: onRecord)
            HomeAction(icon: "photo.on.rectangle.angled", title: "New Empty Project", detail: "Use videos and images you have",
                       action: onNewProject)
            HomeAction(icon: "square.and.arrow.down", title: "Import Project", detail: "Open a .cameramanproject",
                       action: onImport)
        }
    }

    private var recents: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("Recent projects").font(.title3.weight(.semibold))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: Spacing.md)],
                      alignment: .leading, spacing: Spacing.md) {
                ForEach(projects) { project in
                    Button { onOpen(project.projectId) } label: {
                        ProjectSummaryCard(project: project, isSelected: false, thumbnailHeight: 136)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu { contextMenu(project) }
                }
            }
        }
    }

    private var steps: some View {
        HStack(alignment: .top, spacing: Spacing.xl) {
            step(1, "Record", "Pick a screen or window, and choose your microphone.")
            step(2, "Edit", "Cut, zoom in, and add subtitles or music.")
            step(3, "Export", "Save an MP4 or a GIF, ready to send.")
        }
        .sectionCard(padding: Spacing.xl)
    }

    private func step(_ number: Int, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("\(number). \(title)").font(.headline)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct HomeAction: View {
    let icon: String
    let title: String
    let detail: String
    var isPrimary = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Spacing.md) {
                IconBadge(icon: icon, size: 44, tint: isPrimary ? .white : .accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(isPrimary ? Color.white.opacity(0.85) : AppColor.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .foregroundStyle(isPrimary ? Color.white : AppColor.textPrimary)
            .padding(Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isPrimary ? Color.accentColor : AppColor.controlBackground,
                        in: RoundedRectangle(cornerRadius: Radius.large, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.large, style: .continuous)
                    .strokeBorder(isHovered ? Color.accentColor : AppColor.border)
            }
            .brightness(isPrimary && isHovered ? 0.06 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
