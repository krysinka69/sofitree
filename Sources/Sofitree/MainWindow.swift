import AppKit
import CScan

final class MainWindow: NSWindowController, NSToolbarDelegate, NSToolbarItemValidation, NSMenuItemValidation {
    private let list = FolderList()
    private let files = FileList()
    private let views = NSSegmentedControl(labels: ["Folders", "Largest Files"], trackingMode: .selectOne,
                                           target: nil, action: nil)
    private let map = TreemapView()
    private let split = NSSplitView()
    private let status = NSTextField(labelWithString: "")
    private let crumbs = NSTextField(labelWithString: "")
    private let upButton = NSButton()
    private let banner = NSStackView()
    private let cover = NSVisualEffectView()
    private let coverTitle = NSTextField(labelWithString: "")
    private let coverText = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private let coverButtons = NSStackView()

    private var scan: Scan?          // the finished one on screen
    private var running: Scan?
    private var ticker: Timer?
    private var selected: UInt32?
    private var summary = ""

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 780),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.title = "Sofitree"
        w.minSize = NSSize(width: 860, height: 520)
        w.tabbingMode = .disallowed
        super.init(window: w)
        build()
        w.center()
        w.setFrameAutosaveName("main")
        showWelcome()
        NotificationCenter.default.addObserver(self, selector: #selector(checkAccess),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
        checkAccess()
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout

    private func build() {
        let bar = NSToolbar(identifier: "main")
        bar.delegate = self
        bar.displayMode = .iconAndLabel
        window!.toolbar = bar
        window!.toolbarStyle = .expanded

        let note = NSTextField(labelWithString: "Some folders stay hidden until you give Sofitree Full Disk Access. Then quit and reopen it.")
        note.lineBreakMode = .byTruncatingTail
        note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let shield = NSImageView(image: NSImage(systemSymbolName: "lock.shield", accessibilityDescription: nil)!)
        banner.setViews([shield, note], in: .leading)
        banner.setViews([NSButton(title: "Open Settings", target: self, action: #selector(openAccess))], in: .trailing)
        banner.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        banner.wantsLayer = true
        banner.layer?.backgroundColor = NSColor.systemYellow.withAlphaComponent(0.18).cgColor

        upButton.image = NSImage(systemSymbolName: "arrow.up", accessibilityDescription: "Zoom out")
        upButton.bezelStyle = .accessoryBarAction
        upButton.target = self; upButton.action = #selector(zoomOut)
        upButton.toolTip = "Show the folder above"
        crumbs.lineBreakMode = .byTruncatingHead
        crumbs.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let top = NSStackView(views: [upButton, crumbs])
        top.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)

        let legend = LegendView(())
        legend.edgeInsets = NSEdgeInsets(top: 5, left: 8, bottom: 5, right: 8)
        let right = NSView()
        for v in [top, map, legend] { v.translatesAutoresizingMaskIntoConstraints = false; right.addSubview(v) }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: right.topAnchor),
            top.leadingAnchor.constraint(equalTo: right.leadingAnchor),
            top.trailingAnchor.constraint(lessThanOrEqualTo: right.trailingAnchor),
            top.heightAnchor.constraint(equalToConstant: 30),
            map.topAnchor.constraint(equalTo: top.bottomAnchor),
            map.leadingAnchor.constraint(equalTo: right.leadingAnchor),
            map.trailingAnchor.constraint(equalTo: right.trailingAnchor),
            map.bottomAnchor.constraint(equalTo: legend.topAnchor),
            legend.leadingAnchor.constraint(equalTo: right.leadingAnchor),
            legend.trailingAnchor.constraint(lessThanOrEqualTo: right.trailingAnchor),
            legend.bottomAnchor.constraint(equalTo: right.bottomAnchor)])

        split.isVertical = true
        split.dividerStyle = .thin
        views.target = self; views.action = #selector(switchView)
        views.selectedSegment = 0
        files.scroll.isHidden = true
        let left = NSView()
        for v in [views, list.scroll, files.scroll] { v.translatesAutoresizingMaskIntoConstraints = false; left.addSubview(v) }
        NSLayoutConstraint.activate([
            views.centerXAnchor.constraint(equalTo: left.centerXAnchor),
            views.centerYAnchor.constraint(equalTo: left.topAnchor, constant: 15)])
        for v in [list.scroll, files.scroll] {
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: left.topAnchor, constant: 30),
                v.leadingAnchor.constraint(equalTo: left.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: left.trailingAnchor),
                v.bottomAnchor.constraint(equalTo: left.bottomAnchor)])
        }
        split.addArrangedSubview(left)
        split.addArrangedSubview(right)
        split.setHoldingPriority(.defaultHigh, forSubviewAt: 0)
        left.widthAnchor.constraint(greaterThanOrEqualToConstant: 410).isActive = true
        right.widthAnchor.constraint(greaterThanOrEqualToConstant: 360).isActive = true

        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingMiddle
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        coverTitle.font = .systemFont(ofSize: 24, weight: .semibold)
        coverText.alignment = .center
        coverText.textColor = .secondaryLabelColor
        coverText.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        spinner.style = .spinning
        let middle = NSStackView(views: [coverTitle, coverText, spinner, coverButtons])
        middle.orientation = .vertical
        middle.spacing = 14
        middle.translatesAutoresizingMaskIntoConstraints = false
        cover.material = .windowBackground
        cover.addSubview(middle)

        let content = window!.contentView!
        let column = NSStackView(views: [banner, split])
        column.orientation = .vertical
        column.spacing = 0
        column.detachesHiddenViews = true
        for v in [column, status, cover] { v.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(v) }
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: content.topAnchor),
            column.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            column.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -4),
            banner.widthAnchor.constraint(equalTo: column.widthAnchor),
            split.widthAnchor.constraint(equalTo: column.widthAnchor),
            status.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            status.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            status.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -5),
            cover.topAnchor.constraint(equalTo: split.topAnchor),
            cover.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            cover.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            cover.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            middle.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
            middle.centerYAnchor.constraint(equalTo: cover.centerYAnchor),
            coverText.widthAnchor.constraint(lessThanOrEqualToConstant: 460)])
        content.layoutSubtreeIfNeeded()
        split.setPosition(450, ofDividerAt: 0)

        list.onSelect = { [weak self] n in self?.pick(n, from: .folders) }
        list.onOpen = { [weak self] n in self?.zoom(to: n) }
        list.menuFor = { [weak self] n in self?.menu(for: n) }
        files.onSelect = { [weak self] n in self?.pick(n, from: .files) }
        files.onOpen = { [weak self] n in self?.zoom(to: n) }
        files.menuFor = { [weak self] n in self?.menu(for: n) }
        map.onSelect = { [weak self] n in self?.pick(n, from: .treemap) }
        map.onHover = { [weak self] n in self?.describe(n ?? self?.selected) }
        map.menuFor = { [weak self] n in self?.menu(for: n) }
        map.onOpen = { [weak self] n in
            // One level at a time, towards what was clicked.
            guard let self, let scan = self.scan else { return }
            let chain = scan.chain(n)
            if let at = chain.firstIndex(of: self.map.root), at + 1 < chain.count { self.zoom(to: chain[at + 1]) }
        }
    }

    // MARK: Cover: welcome, progress, problems

    private func cover(_ title: String, _ text: String, busy: Bool, buttons: [NSButton]) {
        coverTitle.stringValue = title
        coverText.stringValue = text
        spinner.isHidden = !busy
        if busy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        coverButtons.setViews(buttons, in: .center)
        cover.isHidden = false
    }
    private func showWelcome(_ title: String = "See what’s taking up space",
                             _ text: String = "Scan the whole Mac or just one folder.") {
        let all = NSButton(title: "Scan This Mac", target: self, action: #selector(scanMac))
        all.keyEquivalent = "\r"
        cover(title, text, busy: false,
              buttons: [all, NSButton(title: "Choose Folder…", target: self, action: #selector(chooseFolder))])
    }

    @objc private func checkAccess() { banner.isHidden = Access.hasFullDiskAccess }
    @objc private func openAccess() { Access.openSettings() }

    // MARK: Scanning

    @objc func scanMac() { start("/") }
    @objc func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false
        p.showsHiddenFiles = true
        p.prompt = "Scan"
        p.beginSheetModal(for: window!) { [weak self] r in
            if r == .OK, let u = p.url { self?.start(u.path) }
        }
    }
    @objc func rescan() { if let scan { start(scan.root) } }
    @objc func cancelScan() { if let running { sf_cancel(running.raw) } }

    func start(_ path: String) {
        guard running == nil else { return }
        // Follow links such as /tmp, so paths shown later are the real ones.
        let real = realpath(path, nil).map { p -> String in defer { free(p) }; return String(cString: p) } ?? path
        let s = Scan(root: real, skipping: Access.foldersToSkip)
        running = s
        let stop = NSButton(title: "Cancel", target: self, action: #selector(cancelScan))
        stop.keyEquivalent = "\u{1b}"
        cover("Scanning \(s.displayRoot)…", " ", busy: true, buttons: [stop])
        ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.coverText.stringValue =
                "\(Format.number(sf_progress_items(s.raw))) items · \(Format.size(sf_progress_bytes(s.raw)))"
        }
        window?.toolbar?.validateVisibleItems()
        let began = Date()
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = sf_run(s.raw)
            let took = Date().timeIntervalSince(began)
            DispatchQueue.main.async { self.finish(s, ok: ok, took: took) }
        }
    }

    private func finish(_ s: Scan, ok: Bool, took: TimeInterval) {
        ticker?.invalidate(); ticker = nil
        running = nil
        defer { window?.toolbar?.validateVisibleItems() }
        guard ok else {
            let code = sf_error(s.raw)
            if code != 0 {
                showWelcome("Couldn’t scan \(s.displayRoot)", String(cString: strerror(code)) + ".")
            } else if scan != nil { cover.isHidden = true } else { showWelcome() }
            return
        }
        scan = s
        selected = nil
        let top = s.node(0), missed = sf_unreadable(s.raw)
        var parts = [Format.files(top.files), Format.size(top.size), String(format: "scanned in %.1f s", took)]
        if missed > 0 { parts.append("\(Format.number(missed)) folder\(missed == 1 ? "" : "s") couldn’t be read") }
        if let v = try? URL(fileURLWithPath: s.root).resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey]),
           let free = v.volumeAvailableCapacity, let total = v.volumeTotalCapacity {
            parts.append("\(Format.size(UInt64(free))) free of \(Format.size(UInt64(total)))")
        }
        summary = parts.joined(separator: " · ")
        window?.title = "Sofitree: \(s.displayRoot)"
        cover.isHidden = true
        list.show(s)
        files.show(s)
        zoom(to: 0)
        describe(nil)
    }

    // MARK: Moving around

    private enum Source { case folders, files, treemap }
    private func pick(_ n: UInt32, from source: Source) {
        guard let scan else { return }
        selected = n == 0 ? nil : n
        if source != .treemap, !scan.isInside(n, map.root) { zoom(to: scan.isFolder(n) ? n : scan.node(n).parent) }
        map.selected = selected
        if source != .folders { list.select(n) }
        if source != .files { files.select(n) }
        describe(selected)
        window?.toolbar?.validateVisibleItems()
    }

    @objc private func switchView() {
        let showFiles = views.selectedSegment == 1
        files.scroll.isHidden = !showFiles
        list.scroll.isHidden = showFiles
        // What is selected may be far down in the list that just came up.
        if let selected { if showFiles { files.select(selected) } else { list.select(selected) } }
    }
    @objc func showFolders() { views.selectedSegment = 0; switchView() }
    @objc func showFiles() { views.selectedSegment = 1; switchView() }

    private func zoom(to n: UInt32) {
        guard let scan else { return }
        let folder = scan.isFolder(n) ? n : scan.node(n).parent
        map.selected = selected
        map.show(scan, root: folder)
        crumbs.stringValue = scan.chain(folder).map(scan.name).joined(separator: " ▸ ")
            + "   " + Format.size(scan.node(folder).size)
        upButton.isEnabled = folder != 0
        window?.toolbar?.validateVisibleItems()
    }
    @objc func zoomOut() {
        guard let scan, map.root != 0 else { return }
        zoom(to: scan.node(map.root).parent)
    }
    @objc func zoomIn() { if let selected { zoom(to: selected) } }

    private func describe(_ n: UInt32?) {
        guard let scan, let n, let p = scan.path(n) else { status.stringValue = summary; return }
        let node = scan.node(n)
        status.stringValue = "\(p)   \(Format.size(node.size))"
            + (scan.isFolder(n) ? " · \(Format.files(node.files))" : "")
    }

    // MARK: Actions on the selection

    private func menu(for n: UInt32) -> NSMenu {
        let m = NSMenu()
        func add(_ title: String, _ action: Selector) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: ""); i.target = self; m.addItem(i)
        }
        if scan?.isFolder(n) == true { add("Zoom In", #selector(zoomIn)) }
        add("Show in Finder", #selector(reveal))
        add("Copy Path", #selector(copyPath))
        m.addItem(.separator())
        add("Move to Trash…", #selector(trash))
        return m
    }

    @objc func reveal() {
        guard let scan, let selected, let p = scan.path(selected) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
    }
    @objc func copyPath() {
        guard let scan, let selected, let p = scan.path(selected) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(p, forType: .string)
    }

    private func tell(_ title: String, _ text: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = text
        a.beginSheetModal(for: window!)
    }

    @objc func trash() {
        guard let scan, running == nil, let n = selected, let path = scan.path(n) else { return }
        let name = scan.name(n), node = scan.node(n)
        if let why = Access.reasonToKeep(path) { return tell("“\(name)” can’t be moved to the Trash", why) }
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = "Move “\(name)” to the Trash?"
        a.informativeText = "\(path)\n\n\(Format.size(node.size))"
            + (scan.isFolder(n) ? ", \(Format.files(node.files))" : "")
            + ". The space is freed when you empty the Trash; until then you can put it back."
        a.addButton(withTitle: "Move to Trash").hasDestructiveAction = true
        a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: window!) { [weak self] r in
            if r == .alertFirstButtonReturn { self?.moveToTrash(n, name, path, in: scan) }
        }
    }

    private func moveToTrash(_ n: UInt32, _ name: String, _ path: String, in scan: Scan) {
        guard scan === self.scan else { return }
        // The scan may be old: only touch the very item that was measured.
        guard sf_unchanged(scan.raw, n) else {
            return tell("“\(name)” has changed since the scan", "Nothing was moved. Scan again to see what’s there now.")
        }
        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
        } catch {
            return tell("“\(name)” couldn’t be moved to the Trash", error.localizedDescription)
        }
        let size = scan.node(n).size, parent = scan.node(n).parent
        scan.locked { sf_remove(scan.raw, n) }
        selected = nil
        list.refresh()
        files.show(scan)
        zoom(to: scan.isInside(map.root, n) ? parent : map.root)
        status.stringValue = "Moved “\(name)” to the Trash. Empty the Trash to free \(Format.size(size))."
    }

    // MARK: Toolbar and menus

    private struct Tool { let id, title, symbol, tip: String; let action: Selector }
    private let tools = [
        Tool(id: "mac", title: "Scan This Mac", symbol: "internaldrive", tip: "Scan the whole Mac", action: #selector(scanMac)),
        Tool(id: "folder", title: "Choose Folder", symbol: "folder", tip: "Scan one folder", action: #selector(chooseFolder)),
        Tool(id: "again", title: "Rescan", symbol: "arrow.clockwise", tip: "Scan the same place again", action: #selector(rescan)),
        Tool(id: "reveal", title: "Show in Finder", symbol: "magnifyingglass", tip: "Show the selected item in Finder", action: #selector(reveal)),
        Tool(id: "trash", title: "Move to Trash", symbol: "trash", tip: "Move the selected item to the Trash (asks first)", action: #selector(trash)),
    ]
    func toolbarDefaultItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] {
        ["mac", "folder", "again"].map { .init($0) } + [.flexibleSpace] + ["reveal", "trash"].map { .init($0) }
    }
    func toolbarAllowedItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(t) }
    func toolbar(_ t: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar: Bool) -> NSToolbarItem? {
        guard let tool = tools.first(where: { $0.id == id.rawValue }) else { return nil }
        let i = NSToolbarItem(itemIdentifier: id)
        i.label = tool.title; i.toolTip = tool.tip
        i.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: tool.title)
        i.target = self; i.action = tool.action
        i.isBordered = true
        return i
    }
    private func allowed(_ action: Selector?) -> Bool {
        switch action {
        case #selector(scanMac), #selector(chooseFolder): return running == nil
        case #selector(rescan): return running == nil && scan != nil
        case #selector(reveal), #selector(trash), #selector(copyPath): return running == nil && selected != nil
        case #selector(zoomIn): return running == nil && selected.map { scan?.isFolder($0) ?? false } ?? false
        case #selector(zoomOut): return running == nil && scan != nil && map.root != 0
        default: return true
        }
    }
    func validateToolbarItem(_ item: NSToolbarItem) -> Bool { allowed(item.action) }
    func validateMenuItem(_ item: NSMenuItem) -> Bool { allowed(item.action) }
}
