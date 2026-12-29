//
//  AppNavigation+Toolbar.swift
//  App
//

import SwiftUI
import EngineKit

extension AppNavigation {
    @ToolbarContentBuilder
    var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .automatic) {
            Button {
                assistant.isPresented.toggle()
            } label: {
                Label("Assistant", systemImage: "sparkles")
            }
            .help("Assistant (⌘J)")
        }

        ToolbarItem(placement: .automatic) {
            Button {
                Task {
                    await viewModel.loadProjects()
                }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
        }

        ToolbarItem(placement: .automatic) {
            Menu {
                Button {
                    openWindow(id: WindowID.recordingControls)
                } label: {
                    Label("New Recording...", systemImage: "record.circle")
                }
                Button {
                    Task { await viewModel.createEmptyProject() }
                } label: {
                    Label("New Empty Project", systemImage: "rectangle.dashed")
                }
                Divider()
                Button {
                    Task { await viewModel.importProjectBundle() }
                } label: {
                    Label("Import Project...", systemImage: "square.and.arrow.down")
                }
            } label: {
                Label("New Project", systemImage: "plus")
            }
        }

        ToolbarItem(placement: .automatic) {
            Button {
                showHelpPopover = true
            } label: {
                Label("About", systemImage: "questionmark.circle")
            }
            .popover(isPresented: $showHelpPopover, arrowEdge: .bottom) {
                HelpPopoverView()
            }
        }

        ToolbarItem(placement: .automatic) {
            Button {
                viewModel.toggleLibraryLayout()
            } label: {
                Label(
                    viewModel.libraryLayout == .list ? "Grid View" : "List View",
                    systemImage: viewModel.libraryLayout == .list ? "square.grid.2x2" : "list.bullet"
                )
            }
        }
    }
}
