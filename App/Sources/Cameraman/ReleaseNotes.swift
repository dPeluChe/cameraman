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
    static var latest: ReleaseNotes? { all.first }

    /// Notes for the versions installed since the last launch, marked as seen. A new user has nothing to compare with.
    static func takeUnseen(isNewUser: Bool, defaults: UserDefaults = .standard) -> [ReleaseNotes] {
        let key = "whatsNew.lastSeenVersion"
        let lastSeen = defaults.string(forKey: key)
        defaults.set(current, forKey: key)
        if lastSeen == nil && isNewUser { return [] }
        return unseen(since: lastSeen, current: current)
    }

    static func unseen(since lastSeen: String?, current: String, in notes: [ReleaseNotes] = all) -> [ReleaseNotes] {
        guard let lastSeen else { return notes.filter { $0.version == current } }
        return notes.filter {
            $0.version.compare(lastSeen, options: .numeric) == .orderedDescending
                && $0.version.compare(current, options: .numeric) != .orderedDescending
        }
    }
}
