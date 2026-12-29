import AppKit

/// What macOS lets us read, and what we refuse to move to the Trash.
enum Access {
    /// This database can be opened only by apps with Full Disk Access, and
    /// trying never shows a prompt.
    static var hasFullDiskAccess: Bool {
        let fd = open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        if fd >= 0 { close(fd) }
        return fd >= 0
    }

    /// Without Full Disk Access these only bring up a stream of prompts about
    /// other apps' data.
    static var foldersToSkip: [String] {
        hasFullDiskAccess ? [] : ["Containers", "Group Containers"].map { home + "/Library/" + $0 }
    }

    static func openSettings() {
        NSWorkspace.shared.open(URL(string:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }

    static let home = NSHomeDirectory()

    /// Why this must not be trashed, or nil if it may be.
    static func reasonToKeep(_ path: String) -> String? {
        func under(_ dir: String) -> Bool { path == dir || path.hasPrefix(dir + "/") }

        if under(home + "/.Trash") {
            return "This is already in the Trash. Empty the Trash in Finder to free its space."
        }
        let system = ["/System", "/bin", "/sbin", "/dev", "/private/etc", "/private/var/db",
                      "/Library/Apple", home + "/Library/Keychains"]
        if system.contains(where: under) || (under("/usr") && !path.hasPrefix("/usr/local/")) {
            return "macOS needs this to work, so Sofitree won’t touch it."
        }
        let standard = ["/", "/Users", "/Applications", "/Library", "/private", "/private/var",
                        "/private/tmp", "/opt", "/Volumes", "/cores", home]
            + ["Applications", "Desktop", "Documents", "Downloads", "Library", "Movies",
               "Music", "Pictures", "Public"].map { home + "/" + $0 }
        let parent = (path as NSString).deletingLastPathComponent
        if standard.contains(path) || ["/Users", "/Volumes", "/Library", home + "/Library"].contains(parent) {
            return "This is a standard folder that macOS and your apps expect to find. Open it and pick something inside instead."
        }
        return nil
    }
}
