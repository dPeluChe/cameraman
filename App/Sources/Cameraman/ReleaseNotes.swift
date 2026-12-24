import Combine
import Foundation

/// What the user sees after an update. Newest first; `make check` requires an entry for the version being built.
struct ReleaseNotes: Identifiable {
    struct Item: Identifiable {
        let icon: String
        let title: String
        let detail: String
        var id: String { title }
    }

    let version: String
    let items: [Item]
    var id: String { version }

    static let all: [ReleaseNotes] = [
        ReleaseNotes(version: "0.7.2", items: [
            Item(icon: "captions.bubble", title: "Subtitles follow your edit",
                 detail: "Trim, cut or change the speed and they stay in time. A new switch shows or hides them."),
            Item(icon: "speedometer", title: "Faster exports",
                 detail: "Videos with the camera background blurred or removed export several times faster, with the time left on screen."),
            Item(icon: "music.note", title: "Music that develops",
                 detail: "All six styles now move through sections, so a long video does not repeat the same loop."),
            Item(icon: "mic.badge.xmark", title: "A warning when the mic is silent",
                 detail: "If no sound arrives while you record, Cameraman says which input it is using."),
            Item(icon: "trash", title: "Deleted projects go to the Trash",
                 detail: "Get one back with Put Back in Finder."),
            Item(icon: "house", title: "A new Home",
                 detail: "Start a recording, bring in files or open a recent project from one place."),
        ]),
    ]

    static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    static func unseen(since lastSeen: String?, current: String, in notes: [ReleaseNotes] = all) -> [ReleaseNotes] {
        guard let lastSeen else { return notes.filter { $0.version == current } }
        return notes.filter {
            $0.version.compare(lastSeen, options: .numeric) == .orderedDescending
                && $0.version.compare(current, options: .numeric) != .orderedDescending
        }
    }
}

/// What the main window's What's New sheet shows. Shared so the Help menu works with that window closed.
@MainActor
final class WhatsNewCenter: ObservableObject {
    static let shared = WhatsNewCenter()

    @Published private(set) var notes: [ReleaseNotes] = []
    private let defaults: UserDefaults
    private let key = "whatsNew.lastSeenVersion"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// A new user has nothing to compare with, so this version counts as seen.
    func showAfterUpdate(isNewUser: Bool) {
        let lastSeen = defaults.string(forKey: key)
        let unseen = lastSeen == nil && isNewUser ? [] : ReleaseNotes.unseen(since: lastSeen, current: ReleaseNotes.current)
        if unseen.isEmpty { markSeen() } else { notes = unseen }
    }

    func showLatest() { notes = Array(ReleaseNotes.all.prefix(1)) }

    /// Seen only once the sheet closes, so quitting before that shows it again.
    func dismiss() {
        notes = []
        markSeen()
    }

    private func markSeen() { defaults.set(ReleaseNotes.current, forKey: key) }
}
