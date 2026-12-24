//
//  App.swift
//  App
//
//  Created by Ralphy on 2026-01-19.
//

import Combine
import SwiftUI
import EngineKit

/// Main app entry point
@main
struct CameramanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    init() {
        Self.leaveSandboxContainer()
    }

    /// Before anything opens a project: 0.8 dropped the sandbox, so data moves out of the container.
    /// Settings are imported once; files are retried each launch until they have moved.
    private static func leaveSandboxContainer() {
        guard let id = Bundle.main.bundleIdentifier else { return }
        let key = "migration.importedContainerPreferences"
        let firstRun = !UserDefaults.standard.bool(forKey: key)
        let moved = ContainerMigration(bundleIdentifier: id).run(importingPreferencesInto: firstRun ? .standard : nil)
        UserDefaults.standard.set(true, forKey: key)
        if moved > 0 { LogInfo(.ui, "[Migration] moved \(moved) item(s) out of the sandbox container") }
    }

    var body: some Scene {
        // Main window with project library and editor (single-instance)
        Window("Projects", id: WindowID.mainEditor) {
            AppNavigation()
                .frame(minWidth: 900, minHeight: 600)
        }
        .defaultSize(width: 1100, height: 700)
        .commands {
            // File → New Recording
            CommandGroup(replacing: .newItem) {
                Button("New Recording") {
                    NSApp.sendAction(Selector(("showRecordingControlsWindow:")), to: nil, from: nil)
                }
                .keyboardShortcut("n", modifiers: .command)
            }

            // File → Export
            CommandGroup(after: .saveItem) {
                Button("Export...") {
                    NotificationCenter.default.post(name: .openExportModal, object: nil)
                }
                .keyboardShortcut("e", modifiers: .command)

                Button("Generate Subtitles...") {
                    NotificationCenter.default.post(name: .openTranscriptionModal, object: nil)
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])

                Button("Show or Hide Assistant") {
                    AssistantChatModel.shared.isPresented.toggle()
                }
                .keyboardShortcut("j", modifiers: .command)

                Button("Connect Another AI App (MCP)...") {
                    NotificationCenter.default.post(name: .openAISuggestions, object: nil)
                }
                .keyboardShortcut("j", modifiers: [.command, .shift])
            }

            // Help menu
            CommandGroup(replacing: .help) {
                Button("Cameraman Help") {
                    NSWorkspace.shared.open(AppLinks.help)
                }
                .keyboardShortcut("?", modifiers: .command)

                Button("View on GitHub") {
                    NSWorkspace.shared.open(AppLinks.repo)
                }

                Button("What's New in Cameraman") {
                    NotificationCenter.default.post(name: .showWhatsNew, object: nil)
                }

                Button("Check for Updates...") {
                    AppUpdater.shared.checkForUpdates(userInitiated: true)
                }

                Button("Report a Bug...") {
                    DiagnosticsWindowController.shared.show()
                }

                Button("Contact Support...") {
                    ContactSupportWindowController.shared.show()
                }

                Divider()

                Button("Support with GitHub Sponsors ♥") {
                    NSWorkspace.shared.open(AppLinks.sponsors)
                }

                Button("Donate via PayPal") {
                    NSWorkspace.shared.open(AppLinks.paypal)
                }
            }
        }

        // Recording Controls Window (Standalone, single instance)
        Window("Recording", id: WindowID.recordingControls) {
            RecordingControlView()
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 420, height: 480)

        // Preferences window — required for SettingsLink to work
        Settings {
            PreferencesView()
        }
    }
}
