// Drives the real window: scan, select a row, press the dialog's buttons, look at the disk.
// Works on a junk folder it makes itself, and takes its one item back out of the Trash.
import AppKit
import CScan

@main enum TrashCheck {
    static var bad = 0
    static func expect(_ ok: Bool, _ what: String) { print(ok ? "ok    " : "FAIL  ", what); if !ok { bad += 1 } }
    static func spin(_ limit: TimeInterval = 5, until done: () -> Bool) {
        let end = Date().addingTimeInterval(limit)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
    static func all<T: NSView>(_ type: T.Type, in v: NSView?) -> [T] {
        guard let v else { return [] }
        return (v as? T).map { [$0] } ?? [] + v.subviews.flatMap { all(type, in: $0) }
    }

    static func main() {
        let fm = FileManager.default
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let tag = "sofitree-check-\(UUID().uuidString.prefix(8))"
        let dir = "/private/tmp/\(tag)", junk = "\(tag)-junk"
        for f in [junk, "swapped", "stays"] {
            try! fm.createDirectory(atPath: "\(dir)/\(f)", withIntermediateDirectories: true)
            try! Data(count: 40000).write(to: URL(fileURLWithPath: "\(dir)/\(f)/file.bin"))
        }

        let big = "\(tag)-big.mov"
        try! Data(count: 90000).write(to: URL(fileURLWithPath: "\(dir)/stays/\(big)"))

        let c = MainWindow(), w = c.window!
        w.alphaValue = 0
        w.orderBack(nil)
        c.start(dir)
        let outline = all(NSOutlineView.self, in: w.contentView).first!
        func names() -> [String] {
            (0..<outline.numberOfRows).compactMap {
                (outline.view(atColumn: 0, row: $0, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue }
        }
        func total() -> String {
            (outline.view(atColumn: outline.column(withIdentifier: .init("size")), row: 0, makeIfNecessary: true)
                as? NSTableCellView)?.textField?.stringValue ?? "?"
        }
        spin { outline.numberOfRows == 4 }
        expect(outline.numberOfRows == 4, "scan shows the folder and its three items: \(names().dropFirst().sorted())")
        let before = total()

        func sheetText() -> String { all(NSTextField.self, in: w.attachedSheet?.contentView).map(\.stringValue).joined(separator: " | ") }
        func press(_ title: String) {
            all(NSButton.self, in: w.attachedSheet?.contentView).first { $0.title == title }?.performClick(nil)
        }
        func select(_ name: String) {
            outline.selectRowIndexes([names().firstIndex(of: name)!], byExtendingSelection: false)
        }

        c.trash()
        expect(w.attachedSheet == nil, "nothing selected: nothing happens")

        select(junk); c.trash()
        spin { w.attachedSheet != nil }
        expect(sheetText().contains("Move “\(junk)” to the Trash?") && fm.fileExists(atPath: "\(dir)/\(junk)"),
               "asks first, with nothing moved yet")
        press("Cancel"); spin { w.attachedSheet == nil }
        expect(fm.fileExists(atPath: "\(dir)/\(junk)") && names().contains(junk), "Cancel leaves it alone")

        select("swapped")
        try! fm.moveItem(atPath: "\(dir)/swapped", toPath: "\(dir)/old")
        try! fm.createDirectory(atPath: "\(dir)/swapped", withIntermediateDirectories: false)
        c.trash(); spin { w.attachedSheet != nil }
        let ask = w.attachedSheet
        press("Move to Trash"); spin { w.attachedSheet != nil && w.attachedSheet !== ask }
        expect(sheetText().contains("has changed since the scan") && fm.fileExists(atPath: "\(dir)/swapped"),
               "refuses a folder that was replaced after the scan")
        press("OK"); spin { w.attachedSheet == nil }

        select(junk); c.trash()
        spin { w.attachedSheet != nil }
        press("Move to Trash"); spin { !fm.fileExists(atPath: "\(dir)/\(junk)") && outline.numberOfRows == 3 }
        let binned = Access.home + "/.Trash/" + junk
        expect(!fm.fileExists(atPath: "\(dir)/\(junk)") && fm.fileExists(atPath: binned + "/file.bin"),
               "confirming moves it to the Trash, contents intact")
        expect(!names().contains(junk) && names().contains("stays") && total() != before,
               "the list drops it and the total goes from \(before) to \(total())")
        if junk.hasPrefix("sofitree-check-") { try? fm.removeItem(atPath: binned) }

        // The Largest Files view.
        let table = all(NSTableView.self, in: w.contentView).first { !($0 is NSOutlineView) }!
        func files() -> [String] {
            (0..<table.numberOfRows).map { row in
                let c = table.view(atColumn: 0, row: row, makeIfNecessary: true) as! FileCell
                return (c.place.stringValue + "/" + c.textField!.stringValue).replacingOccurrences(of: tag + "/", with: "")
            }
        }
        let tabs = all(NSSegmentedControl.self, in: w.contentView).first!
        tabs.selectedSegment = 1; tabs.sendAction(tabs.action, to: tabs.target)
        expect(!table.isHiddenOrHasHiddenAncestor && outline.isHiddenOrHasHiddenAncestor, "Largest Files takes the folder list's place")
        expect(files().first == "stays/\(big)" && Set(files()) == ["stays/\(big)", "stays/file.bin", "swapped/file.bin"],
               "lists files from every folder, biggest first, without the trashed one")
        table.selectRowIndexes([0], byExtendingSelection: false)
        c.trash(); spin { w.attachedSheet != nil }
        expect(sheetText().contains("Move “\(big)” to the Trash?"), "a file picked there can be trashed too")
        press("Move to Trash"); spin { table.numberOfRows == 2 }
        let binnedBig = Access.home + "/.Trash/" + big
        expect(!fm.fileExists(atPath: "\(dir)/stays/\(big)") && fm.fileExists(atPath: binnedBig) && !files().contains("stays/\(big)"),
               "it goes to the Trash and leaves the list")
        if big.hasPrefix("sofitree-check-") { try? fm.removeItem(atPath: binnedBig) }
        tabs.selectedSegment = 0; tabs.sendAction(tabs.action, to: tabs.target)
        expect(!outline.isHiddenOrHasHiddenAncestor && table.isHiddenOrHasHiddenAncestor, "Folders brings the folder list back")
        try? fm.removeItem(atPath: dir)
        exit(bad == 0 ? 0 : 1)
    }
}
