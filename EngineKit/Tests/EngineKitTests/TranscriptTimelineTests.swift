import XCTest
@testable import EngineKit

final class TranscriptTimelineTests: XCTestCase {
    private typealias Transcript = TranscriptionEngine.Transcript

    private func project(_ clips: [Project.TimelineClip]) -> Project {
        var project = Project(projectId: UUID(), name: "T", timeline: Project.Timeline(duration: 0, segments: []),
                              canvas: Project.Canvas(format: Project.Canvas.Format(aspect: "16:9", w: 1920, h: 1080),
                                   background: Project.Canvas.Background(type: "solid", value: "#000000", fitMode: nil),
                                   layout: Project.Canvas.Layout(type: "pip", camera: nil)))
        project.timeline.tracks = [Project.TimelineTrack(id: Project.TimelineTrack.primaryTrackId, type: .primary, clips: clips)]
        return project
    }

    private func clip(at timelineIn: TimeInterval, from sourceIn: TimeInterval, to sourceOut: TimeInterval, speed: Double = 1,
                      take: UUID? = nil) -> Project.TimelineClip {
        Project.TimelineClip(timelineIn: timelineIn,
                             content: .recording(Project.RecordingClipRef(takeId: take, sourceIn: sourceIn, sourceOut: sourceOut)),
                             speed: speed)
    }

    /// One word per second: "w10" is said from 10 to 10.8.
    private func sentence(_ id: Int, words range: Range<Int>) -> Transcript.Segment {
        let words = range.map { Transcript.Word(text: " w\($0)", start: Double($0), end: Double($0) + 0.8, probability: 1) }
        return .init(id: id, start: Double(range.lowerBound), end: Double(range.upperBound),
                     text: range.map { "w\($0)" }.joined(separator: " "), words: words)
    }

    private func transcript(_ segments: Transcript.Segment...) -> Transcript {
        Transcript(language: "en", duration: 100, segments: segments)
    }

    func testATrimmedStartMovesEverythingAndDropsWhatWasCut() {
        let placed = transcript(sentence(0, words: 5..<8), sentence(1, words: 92..<95)).onTimeline(of: project([clip(at: 0, from: 90, to: 200)]))
        XCTAssertEqual(placed.segments.map(\.text), ["w92 w93 w94"])
        XCTAssertEqual(placed.segments[0].start, 2, accuracy: 0.001)
        XCTAssertEqual(placed.segments[0].words?.last?.start ?? 0, 4, accuracy: 0.001)
    }

    func testACutInsideASentenceKeepsOnlyTheWordsThatPlay() {
        let placed = transcript(sentence(0, words: 0..<10))
            .onTimeline(of: project([clip(at: 0, from: 0, to: 3), clip(at: 3, from: 7, to: 20)]))
        XCTAssertEqual(placed.segments.map(\.text), ["w0 w1 w2 w7 w8 w9"], "both halves read as one sentence")
        XCTAssertEqual(placed.segments[0].end, 5.8, accuracy: 0.001)
    }

    func testSpeedAndReorderedClips() {
        let placed = transcript(sentence(0, words: 0..<4), sentence(1, words: 20..<24))
            .onTimeline(of: project([clip(at: 0, from: 20, to: 30, speed: 2), clip(at: 5, from: 0, to: 10)]))
        XCTAssertEqual(placed.segments.map(\.text), ["w20 w21 w22 w23", "w0 w1 w2 w3"])
        XCTAssertEqual(placed.segments[0].end, 2, accuracy: 0.001)
        XCTAssertEqual(placed.segments[1].start, 5, accuracy: 0.001)
    }

    func testARepeatedClipSaysItTwiceAndUntimedTextIsPlacedOnce() {
        let twice = transcript(sentence(0, words: 0..<5)).onTimeline(of: project([clip(at: 0, from: 0, to: 5), clip(at: 5, from: 0, to: 5)]))
        XCTAssertEqual(twice.segments.map(\.text), ["w0 w1 w2 w3 w4", "w0 w1 w2 w3 w4"])
        XCTAssertEqual(twice.segments.map(\.start), [0, 5])

        let untimed = transcript(.init(id: 0, start: 0, end: 10, text: "whole phrase"))
            .onTimeline(of: project([clip(at: 0, from: 0, to: 5), clip(at: 5, from: 5, to: 10)]))
        XCTAssertEqual(untimed.segments.map(\.text), ["whole phrase"])
    }

    func testAWordOnTheCutPlaysOnce() {
        let placed = transcript(sentence(0, words: 0..<6))
            .onTimeline(of: project([clip(at: 0, from: 0, to: 2.3), clip(at: 2.3, from: 2.3, to: 6)]))
        XCTAssertEqual(placed.segments.map(\.text), ["w0 w1 w2 w3 w4 w5"])
    }

    func testOtherTakesAreNotTranscribed() {
        XCTAssertTrue(transcript(sentence(0, words: 0..<4)).onTimeline(of: project([clip(at: 0, from: 0, to: 10, take: UUID())])).segments.isEmpty)
    }

    func testCuesFollowTheWordsAndEditedTextFallsBackToLength() {
        let long = sentence(0, words: 10..<30)
        let cues = long.cues(maxCharacters: 20)
        XCTAssertTrue(cues.allSatisfy { $0.text.count <= 20 })
        for cue in cues {
            XCTAssertEqual(cue.start, Double(cue.text.split(separator: " ")[0].dropFirst()) ?? -1, accuracy: 0.001)
        }
        let edited = transcript(long).applying([0: "Something else"]).segments[0]
        XCTAssertEqual(edited.cues().map(\.text), ["Something else"])
        XCTAssertEqual(edited.cues()[0].start, 10, accuracy: 0.001)
    }

    func testCaptionTimestampsRoundInsteadOfDroppingAMillisecond() {
        let srt = Transcript(language: "en", duration: 1, segments: [.init(id: 0, start: 3661.999, end: 3662.9996, text: "Hi")]).srt
        XCTAssertEqual(srt, "1\n01:01:01,999 --> 01:01:03,000\nHi\n\n")
    }

    func testHiddenSubtitlesAreKeptButNotDrawnAndTheExportOptionDecides() throws {
        var edited = project([clip(at: 0, from: 0, to: 10)])
        XCTAssertEqual(edited.setSubtitles(from: transcript(sentence(0, words: 0..<4))), 1)
        XCTAssertEqual(edited.overlayConfigs.count, 1)
        edited.subtitlesHidden = true
        XCTAssertEqual(edited.overlayConfigs.count, 0)
        XCTAssertEqual(edited.prepared(for: ExportOptions()).overlayConfigs.count, 0, "as shown in the editor")
        XCTAssertEqual(edited.prepared(for: ExportOptions(includeSubtitles: true)).overlayConfigs.count, 1)
        let reloaded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(edited))
        XCTAssertTrue(reloaded.subtitlesHidden)
        XCTAssertEqual(reloaded.subtitles.count, 1)
    }

    func testSubtitleTextIsNeverSeeThrough() {
        var style = Project.SubtitleStyle.default
        style.textColor = "#FFFF0003"
        XCTAssertEqual(Project.Overlay.subtitle(text: "a", start: 0, end: 1, style: style).style.color, "#FFFF00")
    }

    func testTrimmingTheStartMovesSubtitlesWithTheirFrame() async {
        var edited = project([clip(at: 0, from: 0, to: 20), clip(at: 20, from: 30, to: 40)])
        edited.subtitles = [(1.0, 2.0), (6.0, 8.0), (18.0, 19.0), (21.0, 22.0)].map {
            Project.Overlay.subtitle(text: "\($0.0)", start: $0.0, end: $0.1, style: .default)
        }
        let id = edited.timeline.segments[0].id
        let editor = EditorModel(project: edited)
        guard case .success(let trimmed) = await editor.trimIn(segmentId: id, newSourceIn: 5) else { return XCTFail("trim failed") }
        XCTAssertEqual(trimmed.subtitles.map(\.start), [1, 13, 16])
        XCTAssertEqual(trimmed.timeline.segments.map(\.timelineIn), [0, 15])

        guard case .success(let restored) = await editor.trimIn(segmentId: id, newSourceIn: 0) else { return XCTFail("untrim failed") }
        XCTAssertEqual(restored.subtitles.map(\.start), [6, 18, 21])
        XCTAssertEqual(restored.timeline.segments.map(\.timelineIn), [0, 20])
    }

    func testSilenceSpansSkipWhatWasCut() {
        let edited = project([clip(at: 0, from: 10, to: 20), clip(at: 10, from: 30, to: 40)])
        XCTAssertEqual(edited.timelineSpans(ofRecorded: 18...32), [8...10, 10...12])
        XCTAssertNil(edited.timelineTime(ofRecorded: 25))
        XCTAssertEqual(edited.timelineTime(ofRecorded: 35), 15)
    }
}
