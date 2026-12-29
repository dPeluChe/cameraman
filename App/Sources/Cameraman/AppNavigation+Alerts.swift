//
//  AppNavigation+Alerts.swift
//  App
//

import SwiftUI
import EngineKit

extension AppNavigation {
    func projectAlerts(for view: some View) -> some View {
        view
            .alert("Rename Project", isPresented: renameAlertBinding, presenting: renameCandidate) { project in
                TextField("Project name", text: $renameText)

                Button("Save") {
                    // Capture before the Task runs: dismissing the alert resets
                    // renameText to "" and the async read would see the empty value.
                    let newName = renameText
                    Task {
                        await viewModel.renameProject(projectId: project.projectId, to: newName)
                    }
                }
                .disabled(renameText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Enter a new name for the project.")
            }
            .alert("Edit Tags", isPresented: tagsAlertBinding, presenting: tagsCandidate) { project in
                TextField("Tags (comma separated)", text: $tagsText)

                Button("Save") {
                    let tags = AppNavigationViewModel.parseTagsInput(tagsText)
                    Task {
                        await viewModel.setTags(projectId: project.projectId, tags: tags)
                    }
                }

                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Add tags separated by commas. Leave empty to clear tags.")
            }
            .alert("Delete Project", isPresented: deleteAlertBinding, presenting: deleteCandidate) { project in
                Button("Delete", role: .destructive) {
                    Task {
                        await viewModel.deleteProject(projectId: project.projectId)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { project in
                Text("\"\(project.name)\" and its files will move to the Trash. To get it back, use Put Back in Finder.")
            }
            .alert("Project Library Error", isPresented: Binding(get: {
                viewModel.loadErrorMessage != nil
            }, set: { newValue in
                if !newValue {
                    viewModel.clearError()
                }
            })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.loadErrorMessage ?? "Unknown error.")
            }
            .alert("Import Notes", isPresented: Binding(get: {
                viewModel.importNotesMessage != nil
            }, set: { newValue in
                if !newValue {
                    viewModel.clearImportNotes()
                }
            })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.importNotesMessage ?? "")
            }
    }

    @ViewBuilder
    func projectContextMenu(for project: ProjectSummary) -> some View {
        Button("Open") {
            viewModel.selectedItem = .project(project.projectId)
        }

        Button("Rename") {
            renameCandidate = project
            renameText = project.name
        }

        Button("Edit Tags") {
            tagsCandidate = project
            tagsText = project.tags.joined(separator: ", ")
        }

        Button("Duplicate") {
            Task { await viewModel.duplicateProject(projectId: project.projectId) }
        }

        Button("Merge Into New Project...") {
            mergeCandidate = project
        }
        .disabled(viewModel.projects.count < 2)

        Button("Export Bundle...") {
            Task { await viewModel.exportProjectBundle(projectId: project.projectId) }
        }

        Divider()

        Button("Delete", role: .destructive) {
            deleteCandidate = project
        }
    }

    var renameAlertBinding: Binding<Bool> {
        Binding(
            get: { renameCandidate != nil },
            set: { newValue in
                if !newValue {
                    renameCandidate = nil
                    renameText = ""
                }
            }
        )
    }

    var deleteAlertBinding: Binding<Bool> {
        Binding(
            get: { deleteCandidate != nil },
            set: { newValue in
                if !newValue {
                    deleteCandidate = nil
                }
            }
        )
    }

    var tagsAlertBinding: Binding<Bool> {
        Binding(
            get: { tagsCandidate != nil },
            set: { newValue in
                if !newValue {
                    tagsCandidate = nil
                    tagsText = ""
                }
            }
        )
    }
}
