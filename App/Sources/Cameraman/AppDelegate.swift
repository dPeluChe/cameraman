//
//  AppDelegate.swift
//  App
//
//  Created by Ralphy on 2026-01-19.
//

import Foundation
import AppKit
import EngineKit

/// App delegate for managing lifecycle and hotkeys
class AppDelegate: NSObject, NSApplicationDelegate {
    var statusBarMenu: StatusBarMenu?
    var professionalMenuBar: ProfessionalMenuBarManager?
    var hotkeyManager: HotkeyManager?
    private var menuObservers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        MainThreadWatchdog.start()
        #endif
        // Apply the user's appearance preference (System/Light/Dark)
        AppAppearance.applyStored()

        // Setup hotkeys
        setupHotkeys()

        // In-app MCP server (opt-in, loopback only)
        MCPHostService.shared.startIfEnabled()

        // Create status bar menu (legacy, can be removed later)
        statusBarMenu = StatusBarMenu()

        // Create professional menu bar manager
        professionalMenuBar = ProfessionalMenuBarManager.shared

        // Setup notification observers
        setupNotifications()

        // Crash reporting: install handlers, and offer a bug report if we crashed last run.
        Task {
            await CrashReporter.shared.start()
            if await DiagnosticsService.crashedSinceLastLaunch() {
                await MainActor.run {
                    DiagnosticsWindowController.shared.show(crashDetected: true)
                }
            }
        }

        // Note: Floating panel removed - using WindowGroup instead
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Don't terminate when last window closes (floating panel manages lifecycle)
        return false
    }

    /// Autosave waits a second after an edit; quitting inside that second used to drop it.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { @MainActor in
            await AgentActivityCenter.shared.flushAllEditors()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Cleanup
        hotkeyManager?.unregisterAllHotkeys()
        MCPHostService.shared.stop()
    }

    private func setupNotifications() {
        // Register notification observers for menu bar actions
        let hotkeyActions: [(Notification.Name, HotkeyManager.Action)] = [
            (.startRecording, .startRecording),
            (.stopRecording, .stopRecording),
            (.pauseResumeRecording, .pauseResumeRecording),
            (.toggleCamera, .toggleCamera),
            (.toggleMicrophone, .toggleMicrophone),
        ]
        for (name, action) in hotkeyActions {
            observe(name) { delegate in
                Task { @MainActor in delegate.handleHotkeyAction(action) }
            }
        }
        // System audio has no hotkey action for now.
        observe(.toggleSystemAudio) { $0.handleSystemAudioToggle() }
        observe(.showRecordingControls) { $0.showRecordingControls() }
    }

    private func observe(_ name: Notification.Name, perform: @escaping (AppDelegate) -> Void) {
        menuObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            if let self { perform(self) }
        })
    }

    private func handleSystemAudioToggle() {
        Task { @MainActor in
            guard let viewModel = RecordingStateManager.shared.viewModel else { return }
            viewModel.includeSystemAudio.toggle()
            professionalMenuBar?.includeSystemAudio = viewModel.includeSystemAudio
        }
    }

    private func setupHotkeys() {
        hotkeyManager = HotkeyManager.shared

        // Set up event handler for hotkey actions
        hotkeyManager?.setEventHandler { [weak self] action in
            self?.handleHotkeyAction(action)
        }

        // Register default hotkeys
        do {
            try hotkeyManager?.registerDefaultHotkeys()
            LogInfo(.ui, "Default hotkeys registered successfully")
        } catch {
            LogError(.ui, "Failed to register hotkeys: \(error.localizedDescription)")
        }
    }

    private func handleHotkeyAction(_ action: HotkeyManager.Action) {
        Task { @MainActor in
            guard let viewModel = RecordingStateManager.shared.viewModel else {
                LogDebug(.ui, "Recording view model not available for hotkey")
                return
            }

            switch action {
            case .startRecording:
                if !viewModel.isRecording {
                    await viewModel.startRecording()
                    professionalMenuBar?.isRecording = true
                    LogInfo(.capture, "Started recording via hotkey")
                } else {
                    LogWarning(.capture, "Recording already in progress")
                }

            case .stopRecording:
                if viewModel.isRecording {
                    await viewModel.stopRecording()
                    professionalMenuBar?.isRecording = false
                    LogInfo(.capture, "Stopped recording via hotkey")
                } else {
                    LogDebug(.capture, "No recording in progress")
                }

            case .pauseResumeRecording:
                if viewModel.isRecording {
                    await viewModel.pauseResumeRecording()
                    professionalMenuBar?.isPaused = viewModel.isPaused
                    LogInfo(.capture, viewModel.isPaused ? "Paused recording via hotkey" : "Resumed recording via hotkey")
                } else {
                    LogDebug(.capture, "No recording in progress")
                }

            case .toggleCamera:
                viewModel.includeCamera.toggle()
                professionalMenuBar?.includeCamera = viewModel.includeCamera
                LogDebug(.capture, "Camera toggled: \(viewModel.includeCamera ? "enabled" : "disabled")")

            case .toggleMicrophone:
                viewModel.includeMicrophone.toggle()
                professionalMenuBar?.includeMicrophone = viewModel.includeMicrophone
                LogDebug(.capture, "Microphone toggled: \(viewModel.includeMicrophone ? "enabled" : "disabled")")

            case .toggleDrawing:
                viewModel.toggleDrawing()
            }
        }
    }

    private func showRecordingControls() {
        // Workaround: Send action to the responder chain
        NSApp.sendAction(#selector(AppDelegate.openRecordingWindow), to: nil, from: nil)
    }

    @objc func openRecordingWindow() {
        // This selector is targeted by the menu item, but we need to actually open the SwiftUI window.
        // We need a bridge. A common pattern is to have a hidden view in the App struct reacting to this.
        NotificationCenter.default.post(name: .openRecordingWindow, object: nil)
    }
}
