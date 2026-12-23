//
//  Transcript+Timeline.swift
//  EngineKit
//
//  A transcript is timed on the recorded file. This places it on the edited timeline: what was cut is
//  gone, and the rest is where it now plays.
//

import Foundation

private typealias Segment = TranscriptionEngine.Transcript.Segment
private typealias Word = TranscriptionEngine.Transcript.Word

public extension TranscriptionEngine.Transcript {
    /// The words that still play in `project`, at timeline times. The transcript covers the first take only.
    func onTimeline(of project: Project) -> TranscriptionEngine.Transcript {
        var placed: [(source: Int, heardUntil: TimeInterval, segment: Segment)] = []
        for clip in project.firstTakeClips where clip.recordingRef?.audioMuted != true {
            guard let ref = clip.recordingRef else { continue }
            let place = { (time: TimeInterval) in
                clip.timelineIn + (min(max(time, ref.sourceIn), ref.sourceOut) - ref.sourceIn) / clip.speed
            }
            for segment in segments where segment.start < ref.sourceOut && segment.end > ref.sourceIn {
                guard let kept = segment.part(from: ref.sourceIn, to: ref.sourceOut, place: place) else { continue }
                // A sentence cut in the middle (a removed pause) reads as one again.
                // A repeated or reordered clip says it again instead.
                let heardUntil = min(segment.end, ref.sourceOut)
                if let last = placed.last, last.source == segment.id, kept.start - last.segment.end < 0.6,
                   max(segment.start, ref.sourceIn) >= last.heardUntil - 0.001 {
                    placed[placed.count - 1] = (segment.id, heardUntil, last.segment.joined(with: kept))
                } else {
                    placed.append((segment.id, heardUntil, kept))
                }
            }
        }
        let result = placed.enumerated().map { index, item in
            Segment(id: index, start: item.segment.start, end: item.segment.end, text: item.segment.text, words: item.segment.words)
        }
        return TranscriptionEngine.Transcript(language: language, duration: result.last?.end ?? 0, segments: result)
    }

    /// SubRip text.
    var srt: String {
        segments.enumerated().map { index, segment in
            "\(index + 1)\n\(Self.timestamp(segment.start, ",")) --> \(Self.timestamp(segment.end, ","))\n\(segment.text)\n\n"
        }.joined()
    }

    /// WebVTT text.
    var vtt: String {
        "WEBVTT\n\n" + segments.enumerated().map { index, segment in
            "\(index + 1)\n\(Self.timestamp(segment.start, ".")) --> \(Self.timestamp(segment.end, "."))\n\(segment.text)\n\n"
        }.joined()
    }

    private static func timestamp(_ seconds: TimeInterval, _ separator: String) -> String {
        let ms = Int((seconds * 1000).rounded())
        return String(format: "%02d:%02d:%02d%@%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, separator, ms % 1000)
    }

    /// Replaces the text of the segments in `edits`, by segment id.
    func applying(_ edits: [Int: String]) -> TranscriptionEngine.Transcript {
        TranscriptionEngine.Transcript(language: language, duration: duration, segments: segments.map { segment in
            guard let text = edits[segment.id], text != segment.text else { return segment }
            return Segment(id: segment.id, start: segment.start, end: segment.end, text: text, words: segment.words)
        })
    }
}

public extension Project {
    /// Clips of the first take, the one that is transcribed, in playing order.
    internal var firstTakeClips: [TimelineClip] {
        (timeline.primaryTrack?.clips ?? [])
            .filter { clip in clip.recordingRef.map { $0.takeId == nil || $0.takeId == takes.first?.id } ?? false }
            .sorted { $0.timelineIn < $1.timelineIn }
    }

    /// Where a moment of the recording plays in the edited video; nil when it was cut.
    func timelineTime(ofRecorded time: TimeInterval) -> TimeInterval? {
        for clip in firstTakeClips {
            guard let ref = clip.recordingRef, (ref.sourceIn..<ref.sourceOut).contains(time) else { continue }
            return clip.timelineIn + (time - ref.sourceIn) / clip.speed
        }
        return nil
    }

    /// The parts of a recorded span that still play, at timeline times.
    internal func timelineSpans(ofRecorded span: ClosedRange<TimeInterval>) -> [ClosedRange<TimeInterval>] {
        AudioDucking.speechOnTimeline([span], clips: firstTakeClips)
    }
}

extension TranscriptionEngine.Transcript.Segment {
    /// Nil when nothing audible of the segment is left between the two source times.
    fileprivate func part(from sourceIn: TimeInterval, to sourceOut: TimeInterval, place: (TimeInterval) -> TimeInterval) -> Segment? {
        guard let words, !words.isEmpty else {
            // Without word times the text cannot be split: it goes whole where its middle plays.
            guard (sourceIn..<sourceOut).contains((start + end) / 2) else { return nil }
            return Segment(id: id, start: place(start), end: place(end), text: text)
        }
        let kept = words.filter { (sourceIn..<sourceOut).contains(($0.start + $0.end) / 2) }
        guard let first = kept.first, let last = kept.last else { return nil }
        let moved = kept.map { Word(text: $0.text, start: place($0.start), end: place($0.end), probability: $0.probability) }
        let complete = kept.count == words.count
        return Segment(id: id, start: place(complete ? start : first.start), end: place(complete ? end : last.end),
                       text: complete ? text : Self.text(of: kept), words: moved)
    }

    fileprivate func joined(with next: Segment) -> Segment {
        Segment(id: id, start: start, end: next.end, text: text + " " + next.text,
                words: words.flatMap { mine in next.words.map { mine + $0 } })
    }

    fileprivate static func text(of words: [Word]) -> String {
        words.map { $0.text.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
    }

    /// Lines short enough to read. Timed on the words when they still match the text, by length when it was edited.
    func cues(maxCharacters: Int = 42) -> [(text: String, start: TimeInterval, end: TimeInterval)] {
        let plain = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let words, plain == Self.text(of: words) else {
            return Project.SubtitleStyle.cues(forSegmentText: text, start: start, end: end, maxCharacters: maxCharacters)
        }
        // Even lines: filling each to the limit leaves a last word flashing by alone.
        let count = (Double(plain.count) / Double(maxCharacters)).rounded(.up)
        let limit = min(maxCharacters, Int(Double(plain.count) / count) + 6)
        var lines: [[Word]] = []
        for word in words {
            if let line = lines.last, Self.text(of: line + [word]).count <= limit {
                lines[lines.count - 1].append(word)
            } else {
                lines.append([word])
            }
        }
        return lines.map { (Self.text(of: $0), $0[0].start, max($0[$0.count - 1].end, $0[0].start + 0.2)) }
    }
}
