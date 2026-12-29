import AppKit
import CScan

/// A row in the list. The outline view tracks rows by object, so each node keeps one.
final class Row: NSObject {
    let node: UInt32
    let leftover: Int       // > 0: stands for this many smaller items not listed
    init(_ node: UInt32, leftover: Int = 0) { self.node = node; self.leftover = leftover }
}

private final class ShareCell: NSView {
    var share: Double = 0 { didSet { needsDisplay = true } }
    override func draw(_ dirty: NSRect) {
        let bar = NSRect(x: 2, y: bounds.midY - 6, width: bounds.width - 4, height: 12)
        NSColor.quaternaryLabelColor.setFill()
        NSBezierPath(roundedRect: bar, xRadius: 3, yRadius: 3).fill()
        if share > 0 {
            var fill = bar; fill.size.width = max(3, bar.width * share)
            NSColor.controlAccentColor.withAlphaComponent(0.55).setFill()
            NSBezierPath(roundedRect: fill, xRadius: 3, yRadius: 3).fill()
        }
        let text = String(format: "%.1f%%", share * 100) as NSString
        let a: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
            .foregroundColor: NSColor.labelColor]
        let s = text.size(withAttributes: a)
        text.draw(at: NSPoint(x: bounds.midX - s.width / 2, y: bounds.midY - s.height / 2), withAttributes: a)
    }
}

final class FolderList: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    let scroll = NSScrollView()
    let outline = NSOutlineView()
    var onSelect: ((UInt32) -> Void)?
    var onOpen: ((UInt32) -> Void)?
    var menuFor: ((UInt32) -> NSMenu?)?

    /// Folders can hold hundreds of thousands of files; past this many, the rest share a row.
    private let limit = 1000
    private var scan: Scan?
    private var rows: [UInt32: Row] = [:]
    private var leftovers: [UInt32: Row] = [:]
    private var quiet = false

    override init() {
        super.init()
        func column(_ id: String, _ title: String, _ width: CGFloat, _ min: CGFloat, right: Bool = false) {
            let c = NSTableColumn(identifier: .init(id))
            c.title = title; c.width = width; c.minWidth = min
            if right { c.headerCell.alignment = .right }
            outline.addTableColumn(c)
        }
        column("name", "Name", 210, 120)
        column("share", "Share", 58, 50)
        column("size", "Size", 66, 60, right: true)
        column("files", "Files", 70, 46, right: true)
        outline.outlineTableColumn = outline.tableColumns[0]
        outline.columnAutoresizingStyle = .noColumnAutoresizing
        outline.autoresizesOutlineColumn = false
        outline.usesAlternatingRowBackgroundColors = true
        outline.rowHeight = 22
        outline.style = .fullWidth
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.doubleAction = #selector(doubleClick)
        let menu = NSMenu(); menu.delegate = self
        outline.menu = menu
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(fitName),
            name: NSView.frameDidChangeNotification, object: scroll.contentView)
    }

    /// The name takes whatever the number columns leave, so sizes are always in view.
    @objc private func fitName() {
        let name = outline.tableColumns[0], last = outline.numberOfColumns - 1
        let over = outline.rect(ofColumn: last).maxX - scroll.contentView.bounds.width
        name.width = max(name.minWidth, name.width - over)
    }

    func show(_ scan: Scan?) {
        self.scan = scan
        rows = [:]; leftovers = [:]
        quiet = true
        outline.reloadData()
        if scan != nil { outline.expandItem(row(0)) }
        quiet = false
    }

    /// Sizes changed after something was trashed; keep what is open open.
    func refresh() {
        quiet = true
        let open = (0..<outline.numberOfRows).compactMap { outline.item(atRow: $0) as? Row }
            .filter { outline.isItemExpanded($0) }
        leftovers = [:]
        outline.reloadData()
        for r in open { outline.expandItem(r) }
        quiet = false
    }

    func select(_ node: UInt32) {
        guard let scan else { return }
        quiet = true; defer { quiet = false }
        var target = row(0)
        for n in scan.chain(node).dropFirst() {
            outline.expandItem(target)
            guard outline.row(forItem: row(n)) >= 0 else {       // beyond the limit
                if let rest = leftovers[target.node] { target = rest }
                break
            }
            target = row(n)
        }
        let i = outline.row(forItem: target)
        guard i >= 0 else { return }
        outline.selectRowIndexes([i], byExtendingSelection: false)
        outline.scrollRowToVisible(i)
    }

    private func row(_ n: UInt32) -> Row {
        if let r = rows[n] { return r }
        let r = Row(n); rows[n] = r; return r
    }

    // MARK: Data

    func outlineView(_ v: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let scan else { return 0 }
        guard let r = item as? Row else { return 1 }
        let n = Int(scan.node(r.node).count)
        return n > limit ? limit + 1 : n
    }
    func outlineView(_ v: NSOutlineView, child i: Int, ofItem item: Any?) -> Any {
        guard let scan, let r = item as? Row else { return row(0) }
        if i == limit {
            if let l = leftovers[r.node] { return l }
            let l = Row(r.node, leftover: Int(scan.node(r.node).count) - limit)
            leftovers[r.node] = l
            return l
        }
        return row(scan.child(r.node, i))
    }
    func outlineView(_ v: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let scan, let r = item as? Row, r.leftover == 0 else { return false }
        return scan.node(r.node).count > 0
    }

    // MARK: Cells

    func outlineView(_ v: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        guard let scan, let r = item as? Row, let id = column?.identifier else { return nil }
        let n = scan.node(r.node)
        if r.leftover > 0 {
            guard id.rawValue == "name" else { return nil }
            let c = Cells.name(v)
            c.textField?.stringValue = "\(Format.number(r.leftover)) smaller items"
            c.textField?.textColor = .secondaryLabelColor
            c.imageView?.image = nil
            return c
        }
        switch id.rawValue {
        case "name":
            let c = Cells.name(v)
            var name = scan.name(r.node)
            if n.flags & UInt8(SF_UNREADABLE) != 0 { name += "  (no access)" }
            if n.flags & UInt8(SF_MOUNT) != 0 { name += "  (another disk)" }
            if n.flags & UInt8(SF_HARDLINK) != 0 { name += "  (counted elsewhere)" }
            c.textField?.stringValue = name
            c.textField?.textColor = n.flags & UInt8(SF_UNREADABLE | SF_MOUNT | SF_HARDLINK) != 0
                ? .secondaryLabelColor : .labelColor
            c.toolTip = name
            c.imageView?.image = Cells.icon(scan, r.node)
            return c
        case "share":
            let c = v.makeView(withIdentifier: id, owner: nil) as? ShareCell ?? {
                let c = ShareCell(); c.identifier = id; return c }()
            let whole = n.parent == UInt32.max ? n.size : scan.node(n.parent).size
            c.share = whole > 0 ? Double(n.size) / Double(whole) : 0
            return c
        default:
            let c = Cells.number(v, id)
            c.textField?.stringValue = id.rawValue == "size" ? Format.size(n.size)
                : n.kind == UInt8(SF_DIR) ? Format.number(n.files) : ""
            return c
        }
    }

    // MARK: Events

    func outlineViewSelectionDidChange(_ note: Notification) {
        guard !quiet, let r = outline.item(atRow: outline.selectedRow) as? Row else { return }
        onSelect?(r.node)
    }
    @objc private func doubleClick() {
        guard let r = outline.item(atRow: outline.clickedRow) as? Row, r.leftover == 0 else { return }
        onOpen?(r.node)
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let r = outline.item(atRow: outline.clickedRow) as? Row, r.leftover == 0, r.node != 0 else { return }
        outline.selectRowIndexes([outline.clickedRow], byExtendingSelection: false)
        guard let made = menuFor?(r.node) else { return }
        for item in made.items { made.removeItem(item); menu.addItem(item) }
    }
}
