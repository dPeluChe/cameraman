import AVFoundation
import Darwin
import EngineKit
import Foundation

// cameraman-bench <projectId> <phase>   (CAMERAMAN_PROJECTS_DIR picks the library)
//   preview  composited frames a second, pulled through the preview's video composition
//   export   seconds for a web 1080p export
//   gif      seconds for a GIF export
// Prints one JSON line. One phase per process, so peak memory belongs to that phase. scripts/bench.sh runs them all.

func footprintMB() -> (now: Double, peak: Double) {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    guard result == KERN_SUCCESS else { return (-1, -1) }
    return (Double(info.phys_footprint) / 1_048_576, Double(info.ledger_phys_footprint_peak) / 1_048_576)
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("cameraman-bench: \(message)\n".utf8))
    exit(1)
}

func preview(_ project: Project, directory: URL) async throws -> [String: Any] {
    let engine = PreviewEngine()
    try await engine.loadProject(project, projectDirectory: directory.path)
    guard let source = await engine.renderSource() else { fail("the preview has nothing to render") }
    let reader = try AVAssetReader(asset: source.asset)
    let tracks = try await source.asset.loadTracks(withMediaType: .video)
    let output = AVAssetReaderVideoCompositionOutput(videoTracks: tracks, videoSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
    ])
    output.videoComposition = source.videoComposition
    output.alwaysCopiesSampleData = false
    reader.add(output)
    let seconds = min(try await source.asset.load(.duration).seconds, 30)
    reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: seconds, preferredTimescale: 600))
    guard reader.startReading() else { fail("reader: \(String(describing: reader.error))") }
    let start = Date()
    var frames = 0
    while let sample = output.copyNextSampleBuffer() {
        _ = sample
        frames += 1
    }
    let elapsed = Date().timeIntervalSince(start)
    if reader.status == .failed { fail("reader: \(String(describing: reader.error))") }
    return ["frames": frames, "videoSeconds": seconds, "fps": elapsed > 0 ? Double(frames) / elapsed : 0, "seconds": elapsed]
}

func export(_ projectId: ProjectId, gif: Bool) async throws -> [String: Any] {
    let engine = try await ProjectLibrary.shared.getExportEngine()
    let queue = try await ProjectLibrary.shared.getJobQueue()
    let name = "bench-\(gif ? "gif" : "mp4")"
    let start = Date()
    let jobId = gif
        ? try await engine.exportGIF(projectId: projectId, preset: .animatedGIF,
                                     options: ExportOptions(outputFilename: name, gifOptions: .default))
        : try await engine.export(projectId: projectId, preset: .web1080h264, options: ExportOptions(outputFilename: name, includeCameramanWatermark: true))
    while true {
        switch await queue.getJobStatus(jobId: jobId) {
        case .success:
            return ["seconds": Date().timeIntervalSince(start)]
        case .failed, .canceled, .none:
            fail("export did not finish: \(String(describing: await queue.getJob(jobId: jobId)))")
        default:
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }
}

let arguments = CommandLine.arguments
guard arguments.count == 3, let projectId = UUID(uuidString: arguments[1]) else {
    fail("usage: cameraman-bench <projectId> preview|export|gif")
}
let phase = arguments[2]
do {
    let project = try await ProjectLibrary.shared.getProject(projectId: projectId)
    let directory = try await ProjectLibrary.shared.getProjectDirectory(projectId: projectId)
    var result: [String: Any]
    switch phase {
    case "preview": result = try await preview(project, directory: directory)
    case "export": result = try await export(projectId, gif: false)
    case "gif": result = try await export(projectId, gif: true)
    default: fail("unknown phase \(phase)")
    }
    let memory = footprintMB()
    result["phase"] = phase
    result["peakMB"] = memory.peak
    result["endMB"] = memory.now
    let line = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
    print(String(decoding: line, as: UTF8.self))
} catch {
    fail("\(error)")
}
