//
//  AppNavigation.swift
//  App
//
//  Created by Ralphy on 2026-01-19.
//

import Combine
import SwiftUI
import EngineKit

@MainActor
struct AppNavigation: View {
    @StateObject var viewModel: AppNavigationViewModel
    @Environment(\.openWindow) var openWindow
    @State var showHelpPopover = false
    @State var renameCandidate: ProjectSummary?
    @State var deleteCandidate: ProjectSummary?
    @State var renameText = ""
    @State var tagsCandidate: ProjectSummary?
    @State var tagsText = ""
    @State var mergeCandidate: ProjectSummary?
    @ObservedObject private var whatsNew = WhatsNewCenter.shared
    @ObservedObject private var assistant = AssistantChatModel.shared

    init(viewModel: AppNavigationViewModel = AppNavigationViewModel()) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        splitView
            .task {
                await Task.yield()
                await viewModel.loadProjects(force: true)
                viewModel.startWatchingProjectsDirectory()
                if viewModel.hasLoaded { whatsNew.showAfterUpdate(isNewUser: viewModel.projects.isEmpty) }
            }
            .onDisappear {
                viewModel.stopWatchingProjectsDirectory()
            }
            .toolbar {
                toolbarContent
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                // Pick up projects created by external processes (the MCP server,
                // another window) while the app was in the background. listProjects
                // is mod-date cached, so an unchanged library is cheap.
                Task { await viewModel.loadProjects() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .openRecordingWindow)) { notification in
                let state = RecordingStateManager.shared
                if state.viewModel?.isRecording != true {
                    state.targetProjectId = notification.userInfo?["projectId"] as? ProjectId
                }
                openWindow(id: WindowID.recordingControls)
            }
            .onReceive(NotificationCenter.default.publisher(for: .openProject)) { notification in
                guard let projectId = notification.object as? ProjectId else { return }
                // Set selection immediately so the detail pane opens without a race condition
                viewModel.selectedItem = .project(projectId)
                NSApp.activate(ignoringOtherApps: true)
                Task { await viewModel.loadProjects() }
            }
            // Removed onAppear auto-open to prevent double windows
    }

    private var splitView: some View {
        projectAlerts(for: splitViewBase)
            .frame(minWidth: 1080, minHeight: 720)
            .sheet(isPresented: Binding(get: { !whatsNew.notes.isEmpty && mergeCandidate == nil },
                                        set: { if !$0 { whatsNew.dismiss() } })) {
                WhatsNewView(notes: whatsNew.notes)
            }
            .sheet(item: $mergeCandidate) { source in
                MergeProjectSheet(
                    source: source,
                    candidates: viewModel.projects.filter { $0.projectId != source.projectId }
                ) { other in
                    Task { await viewModel.mergeProjects(source.projectId, with: other.projectId) }
                }
            }
    }

    private var splitViewBase: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 240, ideal: 280)
        } detail: {
            HStack(spacing: 0) {
                detail
                if assistant.isPresented && assistant.placement == .docked {
                    Divider()
                    AssistantPanel(model: assistant).frame(width: 340)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if assistant.isPresented && assistant.placement == .floating {
                    AssistantPanel(model: assistant)
                        .frame(width: 380, height: 560)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.large))
                        .overlay(RoundedRectangle(cornerRadius: Radius.large).strokeBorder(.separator))
                        .shadow(radius: 16, y: 6)
                        .padding(Spacing.lg)
                }
            }
        }
    }


    private var sidebar: some View {
        List(selection: $viewModel.selectedItem) {
            Label("Home", systemImage: "house")
                .tag(AppNavigationItem.home)

            Section("Capture") {
                Button {
                    openWindow(id: WindowID.recordingControls)
                } label: {
                    Label("New Recording", systemImage: "record.circle")
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
            }

            Section("Projects") {
                ProjectFilterControls(viewModel: viewModel)
                    .padding(.vertical, Spacing.sm)

                // Project list or grid
                if viewModel.filteredProjects.isEmpty {
                    if viewModel.searchText.isEmpty && viewModel.selectedTagFilter == nil {
                        CompactEmptyState(icon: "film.stack", title: "No projects yet",
                                          message: "Your recordings will appear here.")
                    } else {
                        CompactEmptyState(icon: "magnifyingglass", title: "No matching projects",
                                          message: "Try another name or tag.")
                    }
                } else {
                    switch viewModel.libraryLayout {
                    case .list:
                        ForEach(viewModel.filteredProjects) { project in
                            ProjectSummaryRow(project: project)
                                .tag(AppNavigationItem.project(project.projectId))
                                .contextMenu {
                                    projectContextMenu(for: project)
                                }
                        }
                    case .grid:
                        ProjectGridView(
                            projects: viewModel.filteredProjects,
                            selectedItem: viewModel.selectedItem,
                            onSelect: { projectId in
                                viewModel.selectedItem = .project(projectId)
                            },
                            contextMenu: { project in
                                projectContextMenu(for: project)
                            }
                        )
                        .listRowInsets(EdgeInsets(top: 6, leading: 8, bottom: 10, trailing: 8))
                        .listRowSeparator(.hidden)
                    }
                }
            }
        }
        .sidebarGlassBackground()
        .navigationTitle("Cameraman")
    }

    @ViewBuilder
    private var detail: some View {
        switch viewModel.selectedItem {
        case .home:
            HomeView(
                projects: viewModel.recentProjects,
                hasLoaded: viewModel.hasLoaded,
                onRecord: { openWindow(id: WindowID.recordingControls) },
                onNewProject: { Task { await viewModel.createEmptyProject() } },
                onImport: { Task { await viewModel.importProjectBundle() } },
                onOpen: { viewModel.selectedItem = .project($0) },
                contextMenu: { projectContextMenu(for: $0) }
            )
        case .project(let projectId):
            Group {
                if let project = viewModel.project(for: projectId) {
                    ProjectEditorView(projectSummary: project)
                        .id(projectId)
                } else {
                    ProgressView("Loading project...")
                        .task(id: projectId) {
                            await viewModel.loadProjects(force: true)
                            guard !Task.isCancelled, viewModel.selectedItem == .project(projectId) else { return }
                            if viewModel.project(for: projectId) == nil { viewModel.selectedItem = .home }
                        }
                }
            }
        }
    }
}
