//
//  PreviewPlayerViewModel+Playback.swift
//  App
//

import AVFoundation
import EngineKit
import Foundation

extension PreviewPlayerViewModel {
    func togglePlayPause() {
        guard let player = avPlayer else { return }

        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            // If at end of video, restart from beginning
            if duration > 0 && currentTime >= duration - 0.1 {
                player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
                currentTime = 0
            }
            player.rate = Float(playbackRate.rawValue)
            isPlaying = true
        }
    }

    func stopPlayback() {
        guard let player = avPlayer else {
            currentTime = 0
            isPlaying = false
            return
        }

        player.pause()
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = 0
        isPlaying = false
    }

    func seek(to seconds: Double) {
        let clamped = clampTime(seconds)
        currentTime = clamped

        guard let player = avPlayer else { return }

        let cmTime = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func setScrubbing(_ scrubbing: Bool) {
        isScrubbing = scrubbing
        if scrubbing {
            avPlayer?.pause()
        } else if isPlaying {
            avPlayer?.rate = Float(playbackRate.rawValue)
        }
    }

    // MARK: - Player Observers

    func setupPlayerObservers() {
        guard let player = avPlayer else { return }
        #if DEBUG
        watchPlaybackState()
        #endif

        // Periodic time observer for scrubber updates
        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self = self, !self.isScrubbing else { return }
                self.currentTime = time.seconds
            }
        }

        // End-of-playback observer
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isPlaying = false
                self?.currentTime = self?.duration ?? 0
            }
        }
    }

    func removePlayerObservers() {
        if let observer = timeObserver, let player = avPlayer {
            player.removeTimeObserver(observer)
        }
        timeObserver = nil

        if let observer = endObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        endObserver = nil
    }
}
