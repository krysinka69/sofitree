// Checks which paths Sofitree refuses to trash. Run: Tests/run.sh
import Foundation
@main enum Check {
    static func main() {
        let h = NSHomeDirectory()
        let keep = ["/", "/System", "/System/Library/Fonts/x.ttf", "/usr", "/usr/bin/ls", "/usr/local", "/bin/ls",
                    "/Users", "/Users/someone", "/Applications", "/Library", "/Library/Caches", "/private/var",
                    "/private/var/db/x", "/private/etc/hosts", "/Volumes/Disk", h, h + "/Library", h + "/Library/Caches",
                    h + "/Library/Application Support", h + "/Library/Keychains/login.keychain-db",
                    h + "/Desktop", h + "/Downloads", h + "/Documents", h + "/.Trash", h + "/.Trash/old.zip"]
        let allow = ["/Applications/Some.app", "/usr/local/lib/x", "/opt/thing", "/private/tmp/junk", "/Users2/x",
                     h + "/Downloads/film.mkv", h + "/Library/Caches/com.example", h + "/Desktop/a", h + "/.Trashy",
                     h + "/node_modules", "/Systematic/x"]
        var bad = 0
        for p in keep where Access.reasonToKeep(p) == nil { print("FAIL should refuse", p); bad += 1 }
        for p in allow where Access.reasonToKeep(p) != nil { print("FAIL should allow", p); bad += 1 }
        print(bad == 0 ? "ok     \(keep.count) protected and \(allow.count) ordinary paths judged correctly" : "\(bad) wrong")
        exit(bad == 0 ? 0 : 1)
    }
}
