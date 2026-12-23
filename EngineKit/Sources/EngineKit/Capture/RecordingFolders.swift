import Foundation

/// A recording's files move into its project, which leaves an empty `recording_*` folder behind.
public enum RecordingFolders {
    /// Removes the `recording_*` folders that hold no file. A folder that can't be read in full is kept.
    public static func removeEmpty(in directory: URL = AppDirectories.recordings) {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for folder in folders where folder.lastPathComponent.hasPrefix("recording_") && isEmptyFolder(folder) {
            try? fm.removeItem(at: folder)
        }
    }

    private static func isEmptyFolder(_ url: URL) -> Bool {
        func isDirectory(_ url: URL) -> Bool { (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        var readable = true
        guard isDirectory(url), let items = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.isDirectoryKey],
            errorHandler: { _, _ in readable = false; return false }
        ) else { return false }
        for case let item as URL in items where item.lastPathComponent != ".DS_Store" && !isDirectory(item) { return false }
        return readable
    }
}
