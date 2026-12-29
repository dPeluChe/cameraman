//
//  PreviewPlayerViewModel.swift
//  App
//
//  View model for preview player — uses native AVPlayer for fluid playback
//

import AVFoundation
import AVKit
import CoreGraphics
import CoreImage
import EngineKit
import SwiftUI
import Combine

@MainActor
final class PreviewPlayerViewModel: ObservableObject {
    @Published private(set) var previewEngine: PreviewEngine?
    @Published private(set) var avPlayer: AVPlayer?
    @Published private(set) var aspectRatio: Double = PreviewPlayerViewModel.fallbackAspectRatio
    @Published private(set) var loadError: String?
    @Published var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var isPlaying: Bool = false
    @Published var isScrubbing: Bool = false
    @Published private(set) var currentFrame: CGImage?
    @Published var playbackRate: PlaybackRate = .normal {
        didSet {
            guard isPlaying else { return }
            avPlayer?.rate = Float(playbackRate.rawValue)
        }
    }
    @Published var systemAudioVolume: Float = 1.0 {
        didSet { reapplyAudioMix() }
    }
    @Published var micAudioVolume: Float = 2.5 {
        didSet { reapplyAudioMix() }
    }
    @Published var showZoom: Bool = true {
        didSet {
            guard oldValue != showZoom else { return }
            applyEffectiveZoomPlan()
        }
    }
    @Published var showCursor: Bool = false
    @Published var showClicks: Bool = false
    @Published var showKeystrokes: Bool = false
    @Published private(set) var project: Project?
    @Published var isMuted: Bool = false {
        didSet { avPlayer?.isMuted = isMuted }
    }

    static let fallbackAspectRatio: Double = 16.0 / 9.0
    var timeObserver: Any?
    /// Each refresh loads telemetry first, which takes a variable time; without this an older refresh
    /// can finish last and put a stale project (old camera shape, old cursor state) back on the engine.
    private var refreshGeneration = 0
    var endObserver: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()
    private var projectEdits: AnyCancellable?
    #if DEBUG
    private var playbackDiagnostics = Set<AnyCancellable>()
    #endif
    private var projectDirectory: URL?

    /// Unfiltered plan as produced by the suggestion engine. The effective plan
    /// pushed to the compositor is this filtered by the current project's
    /// per-segment `zoom.enabled` state and gated by `showZoom`.
    var originalZoomPlan: ZoomPlanGenerator.ZoomPlan?

    /// Unfiltered cursor plan from telemetry. The effective plan pushed to the
    /// compositor is gated by `project.syntheticCursor?.enabled`.
    var originalCursorPlan: CursorPlan?


    /// Recompute the effective plan from the original plan, the current project's
    /// per-segment enabled state, and the global `showZoom` gate; push it to the
    /// engine, which bakes it into a fresh videoComposition.
    /// - Parameter freshProject: when non-nil, replaces `self.project` before
    ///   computing so manual keyframe edits are reflected immediately.
    func applyEffectiveZoomPlan(freshProject: Project? = nil) {
        if let fresh = freshProject {
            self.project = fresh
        }
        let effective = computeEffectiveZoomPlan()
        guard let engine = previewEngine else { return }
        Task { await engine.setZoomPlan(effective) }
    }



    func load(project: Project?, projectDirectory: URL?) {
        // Defer the entire body to a fresh Task so @Published mutations don't
        // happen during SwiftUI's view-update cycle. Caller is `.task(id:)`
        // which fires synchronously the first time the id resolves; running
        // our @Published assignments directly there triggers
        // "Publishing changes from within view updates is not allowed".
        Task { @MainActor [weak self] in
            guard let self else { return }
            await Task.yield()
            await self.performLoad(project: project, projectDirectory: projectDirectory)
        }
    }

    private func performLoad(project: Project?, projectDirectory: URL?) async {
        guard let project, let projectDirectory else {
            reset()
            return
        }

        self.project = project
        self.projectDirectory = projectDirectory
        aspectRatio = Self.aspectRatio(for: project)
        updateDuration(project.timeline.duration)

        // Empty projects have no recording sources; the engine still builds a
        // composition from imported overlay clips, so only validate the screen
        // file when a recording exists.
        let screenSourcePath = project.primarySources.map {
            projectDirectory.appendingPathComponent($0.screen.path).path
        }

        guard screenSourcePath == nil || FileManager.default.fileExists(atPath: screenSourcePath!) else {
            previewEngine = nil
            avPlayer = nil
            currentFrame = nil
            loadError = "Preview source missing."
            currentTime = 0
            isPlaying = false
            return
        }

        let engine = PreviewEngine(
            configuration: PreviewEngine.Configuration(
                useProxy: false,
                hardwareAcceleration: true,
                zoomEnabled: showZoom
            )
        )

        do {
            try await engine.loadProject(project, projectDirectory: projectDirectory.path)
            let player = await engine.player

            // MainActor.run keeps these mutations out of any SwiftUI body cycle
            // the awaited continuation may have landed in.
            await MainActor.run {
                self.previewEngine = engine
                self.avPlayer = player
                self.loadError = nil
                self.currentTime = 0
                self.setupPlayerObservers()
                self.applyEffectiveZoomPlan()
            }

            // Load cursor plan asynchronously; setting it will be gated by
            // the project's syntheticCursor.enabled flag.
            if let cursorPlan = await CursorPlanLoader.loadCursorPlan(for: project, projectDirectory: projectDirectory) {
                await MainActor.run { self.setCursorPlan(cursorPlan) }
            } else {
                await MainActor.run { self.setCursorPlan(nil) }
            }
        } catch {
            await MainActor.run {
                self.loadError = error.localizedDescription
                self.previewEngine = nil
                self.avPlayer = nil
                self.currentFrame = nil
            }
        }
    }


    #if DEBUG
    func watchPlaybackState() {
        playbackDiagnostics.removeAll()
        guard let player = avPlayer else { return }
        player.publisher(for: \.timeControlStatus).sink { [weak player] status in
            LogInfo(.preview, "[PLAYER] status \(status.rawValue) waiting=\(player?.reasonForWaitingToPlay?.rawValue ?? "-")")
        }.store(in: &playbackDiagnostics)
        NotificationCenter.default.publisher(for: .AVPlayerItemPlaybackStalled, object: player.currentItem).sink { _ in
            LogInfo(.preview, "[PLAYER] playback stalled")
        }.store(in: &playbackDiagnostics)
    }
    #endif

    /// Lives here, not in a view `.onReceive`: the view redraws on every 50 ms playback tick and
    /// each pass resubscribed, restarting the debounce, so edits waited for the player to stop.
    func followEdits(of editor: ProjectEditor) {
        projectEdits = editor.$project
            .removeDuplicates()
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .sink { [weak self] project in
                guard let self, self.previewEngine != nil,
                      self.project?.projectId == project.projectId,
                      self.project != project else { return }
                self.refreshPreview(with: project)
            }
    }

    /// Rebuild the preview composition when project settings change
    func refreshPreview(with project: Project) {
        guard let engine = previewEngine else { return }

        self.project = project
        aspectRatio = Self.aspectRatio(for: project)
        updateDuration(project.timeline.duration)
        refreshGeneration += 1
        let generation = refreshGeneration
        let started = ContinuousClock.now

        Task {
            do {
                // Reload cursor plan in case the project's syntheticCursor setting
                // changed or the project directory/telemetry is new.
                let cursorPlan = await CursorPlanLoader.loadCursorPlan(for: project, projectDirectory: projectDirectory)
                // A newer edit arrived while the plan loaded: let that refresh apply instead.
                guard generation == self.refreshGeneration else { return }
                await MainActor.run { self.originalCursorPlan = cursorPlan }
                LogDebug(.preview, "[REFRESH] cursor plan \(started.duration(to: .now))")

                // Set the engine's zoom and cursor plans BEFORE updateProject so the
                // rebuild bakes them in a single pass.
                let effectiveZoomPlan = computeEffectiveZoomPlan()
                let effectiveCursorPlan = computeEffectiveCursorPlan()
                await engine.stageZoomPlan(effectiveZoomPlan)
                await engine.stageCursorPlan(effectiveCursorPlan)
                guard generation == self.refreshGeneration else { return }
                LogDebug(.preview, "[REFRESH] plans staged \(started.duration(to: .now))")
                try await engine.updateProject(project)
                LogDebug(.preview, "[REFRESH] done \(started.duration(to: .now))")
                let player = await engine.player

                // MainActor.run NOT redundant — see comment in load(...).
                await MainActor.run {
                    if self.avPlayer !== player {
                        self.removePlayerObservers()
                        self.avPlayer = player
                        self.setupPlayerObservers()
                    }
                }
            } catch {
                LogError(.preview, "Failed to refresh preview: \(error.localizedDescription)")
            }
        }
    }

    /// Fast overlay-only refresh (rebuilds videoComposition without full engine reload)
    func refreshOverlayPreview() async {
        guard let engine = previewEngine else { return }

        do {
            try await engine.refreshVisuals()
        } catch {
            LogError(.preview, "Failed to refresh overlay preview: \(error.localizedDescription)")
        }
    }

    func reset() {
        removePlayerObservers()
        avPlayer?.pause()
        previewEngine = nil
        avPlayer = nil
        currentFrame = nil
        aspectRatio = Self.fallbackAspectRatio
        loadError = nil
        currentTime = 0
        duration = 0
        isPlaying = false
        isScrubbing = false
        playbackRate = .normal
        systemAudioVolume = 1.0
        micAudioVolume = 2.5
        project = nil
        projectDirectory = nil
        // Clear the plans first so the showZoom didSet (below) can't push
        // stale plans to the compositor on its way back to true.
        originalZoomPlan = nil
        originalCursorPlan = nil
        showZoom = true
        showCursor = false
        showClicks = false
        showKeystrokes = false
        lastMuteState = nil
    }


    // MARK: - Audio Mix

    var lastMuteState: AudioMixBuilder.TrackMuteState?


    nonisolated deinit {
        // Note: can't access MainActor properties in deinit
        // Observers are cleaned up in reset() / removePlayerObservers()
    }
}
