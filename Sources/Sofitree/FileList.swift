import AppKit
import CScan

/// The biggest files anywhere in the scan, whatever folder they are in.
final class FileList: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    let scroll = NSScrollView()
    let table = NSTableView()
    var onSelect: ((UInt32) -> Void)?
    var onOpen: ((UInt32) -> Void)?
    var menuFor: ((UInt32) -> NSMenu?)?

    private let limit = 1000
    private var scan: Scan?
    private var files: [UInt32] = []
    private var quiet = false

    override init() {
        super.init()
        for (id, title, width, min) in [("name", "Name", 330, 150), ("size", "Size", 66, 60)] {
            let c = NSTableColumn(identifier: .init(id))
            c.title = title; c.width = CGFloat(width); c.minWidth = CGFloat(min)
            if id == "size" { c.headerCell.alignment = .right }
            table.addTableColumn(c)
        }
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 38
        table.style = .fullWidth
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClick)
        let menu = NSMenu(); menu.delegate = self
        table.menu = menu
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(fit),
            name: NSView.frameDidChangeNotification, object: scroll.contentView)
    }
    @objc private func fit() {
        let name = table.tableColumns[0]
        let over = table.rect(ofColumn: 1).maxX - scroll.contentView.bounds.width
        name.width = max(name.minWidth, name.width - over)
    }

    /// Where the file is, starting from the scanned folder so the telling part comes first.
    private func place(_ i: UInt32) -> String {
        guard let scan else { return "" }
        let up = scan.node(i).parent
        if scan.root == "/" { return ((scan.path(up) ?? "") as NSString).abbreviatingWithTildeInPath }
        return scan.chain(up).map(scan.name).joined(separator: "/")
    }

    func show(_ scan: Scan?) {
        self.scan = scan
        files = []
        if let scan {
            var found = [UInt32](repeating: 0, count: limit)
            let n = sf_largest(scan.raw, &found, UInt32(limit))
            files = Array(found.prefix(Int(n)))
        }
        quiet = true
        table.reloadData()
        table.deselectAll(nil)
        quiet = false
    }

    func select(_ node: UInt32) {
        quiet = true; defer { quiet = false }
        guard let i = files.firstIndex(of: node) else { return table.deselectAll(nil) }
        table.selectRowIndexes([i], byExtendingSelection: false)
        table.scrollRowToVisible(i)
    }

    func numberOfRows(in v: NSTableView) -> Int { files.count }

    func tableView(_ v: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let scan, let id = column?.identifier else { return nil }
        let i = files[row]
        switch id.rawValue {
        case "name":
            let c = Cells.file(v)
            c.textField?.stringValue = scan.name(i)
            c.place.stringValue = place(i)
            c.imageView?.image = Cells.icon(scan, i)
            c.toolTip = scan.path(i)
            return c
        default:
            let c = Cells.number(v, id)
            c.textField?.stringValue = Format.size(scan.node(i).size)
            return c
        }
    }

    func tableViewSelectionDidChange(_ note: Notification) {
        guard !quiet, files.indices.contains(table.selectedRow) else { return }
        onSelect?(files[table.selectedRow])
    }
    @objc private func doubleClick() {
        if files.indices.contains(table.clickedRow) { onOpen?(files[table.clickedRow]) }
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard files.indices.contains(table.clickedRow) else { return }
        table.selectRowIndexes([table.clickedRow], byExtendingSelection: false)
        guard let made = menuFor?(files[table.clickedRow]) else { return }
        for item in made.items { made.removeItem(item); menu.addItem(item) }
    }
}
