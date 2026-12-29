import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var main: MainWindow!
    private var asked: String?

    func applicationDidFinishLaunching(_ n: Notification) {
        main = MainWindow()
        buildMenu()
        main.showWindow(nil)
        NSApp.activate()
        if let asked { main.start(asked) }
    }
    /// A folder dropped on the Dock icon, or `open -a Sofitree <folder>`.
    func application(_ app: NSApplication, open urls: [URL]) {
        guard let p = urls.first(where: \.isFileURL)?.path else { return }
        if main == nil { asked = p } else { main.start(p) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }

    private func buildMenu() {
        let bar = NSMenu()
        func menu(_ title: String, _ fill: (NSMenu) -> Void) {
            let i = NSMenuItem(); i.submenu = NSMenu(title: title); fill(i.submenu!); bar.addItem(i)
        }
        func add(_ m: NSMenu, _ title: String, _ action: Selector, _ key: String = "",
                 _ mods: NSEvent.ModifierFlags = .command, to target: AnyObject? = nil) {
            let i = m.addItem(withTitle: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods; i.target = target
        }
        menu("Sofitree") { m in
            add(m, "About Sofitree", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
            m.addItem(.separator())
            add(m, "Hide Sofitree", #selector(NSApplication.hide(_:)), "h")
            add(m, "Quit Sofitree", #selector(NSApplication.terminate(_:)), "q")
        }
        menu("File") { m in
            add(m, "Scan This Mac", #selector(MainWindow.scanMac), "n", to: main)
            add(m, "Choose Folder…", #selector(MainWindow.chooseFolder), "o", to: main)
            add(m, "Rescan", #selector(MainWindow.rescan), "r", to: main)
            m.addItem(.separator())
            add(m, "Show in Finder", #selector(MainWindow.reveal), "r", [.command, .shift], to: main)
            add(m, "Copy Path", #selector(MainWindow.copyPath), "c", [.command, .option], to: main)
            add(m, "Move to Trash…", #selector(MainWindow.trash), "\u{8}", to: main)
            m.addItem(.separator())
            add(m, "Close", #selector(NSWindow.performClose(_:)), "w")
        }
        menu("View") { m in
            add(m, "Folders", #selector(MainWindow.showFolders), "1", to: main)
            add(m, "Largest Files", #selector(MainWindow.showFiles), "2", to: main)
            m.addItem(.separator())
            add(m, "Zoom In", #selector(MainWindow.zoomIn), "\u{F701}", to: main)
            add(m, "Zoom Out", #selector(MainWindow.zoomOut), "\u{F700}", to: main)
        }
        menu("Window") { m in
            add(m, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
            NSApp.windowsMenu = m
        }
        NSApp.mainMenu = bar
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
