import AppKit
import CScan

enum Palette {
    // Order matches SF_CAT_* in cscan.h.
    static let categories: [(name: String, rgb: UInt32)] = [
        ("Folder", 0x8A8F98), ("Video", 0xE2574C), ("Images", 0xF2A33A), ("Audio", 0xE56BB0),
        ("Archives", 0x9B6BE0), ("Documents", 0x4C8DF0), ("Code", 0x35B6B0),
        ("Apps", 0x5DB85B), ("Data", 0xC9B458), ("Other", 0x9AA3AE),
    ]
    static let raw = categories.map(\.rgb)
    static func color(_ rgb: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

/// One painted treemap, freed with its last user.
private final class Painting {
    let map: UnsafeMutablePointer<sf_map>
    let scan: Scan
    let image: NSImage
    let scale: CGFloat
    init(scan: Scan, map: UnsafeMutablePointer<sf_map>, scale: CGFloat) {
        self.scan = scan; self.map = map; self.scale = scale
        let w = Int(map.pointee.width), h = Int(map.pointee.height)
        let data = Data(bytes: map.pointee.pixels, count: w * h * 4)
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue)
            .union(.byteOrder32Little)
        let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                         bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: info, provider: CGDataProvider(data: data as CFData)!,
                         decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        image = NSImage(cgImage: cg, size: NSSize(width: CGFloat(w) / scale, height: CGFloat(h) / scale))
    }
    deinit { sf_map_free(map) }

    func node(at p: NSPoint) -> UInt32? {
        let x = Int(p.x * scale), y = Int(p.y * scale)
        guard x >= 0, y >= 0, x < map.pointee.width, y < map.pointee.height else { return nil }
        return map.pointee.ids[y * Int(map.pointee.width) + x]
    }
    func rect(of node: UInt32) -> NSRect? {
        guard let r = sf_map_find(scan.raw, map, node)?.pointee else { return nil }
        return points(r)
    }
    func points(_ r: sf_rect) -> NSRect {
        NSRect(x: CGFloat(r.x) / scale, y: CGFloat(r.y) / scale,
               width: CGFloat(r.w) / scale, height: CGFloat(r.h) / scale)
    }
}

/// Selection and hover outlines, kept apart so moving the mouse redraws only these.
private final class OutlineOverlay: NSView {
    var selection: NSRect? { didSet { needsDisplay = true } }
    var hover: NSRect? { didSet { if hover != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirty: NSRect) {
        if let r = hover {
            NSColor.white.withAlphaComponent(0.75).setStroke()
            let p = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)); p.lineWidth = 1; p.stroke()
        }
        if let r = selection {
            NSColor.black.withAlphaComponent(0.8).setStroke()
            var p = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)); p.lineWidth = 4; p.stroke()
            NSColor.white.setStroke()
            p = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5)); p.lineWidth = 2; p.stroke()
        }
    }
}

final class TreemapView: NSView {
    var onSelect: ((UInt32) -> Void)?
    var onHover: ((UInt32?) -> Void)?
    var onOpen: ((UInt32) -> Void)?
    var menuFor: ((UInt32) -> NSMenu?)?

    private var scan: Scan?
    private(set) var root: UInt32 = 0
    private var painting: Painting?
    private var ticket = 0
    private let overlay = OutlineOverlay()
    private let queue = DispatchQueue(label: "sofitree.paint", qos: .userInteractive)

    var selected: UInt32? { didSet { placeSelection() } }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        overlay.frame = bounds
        overlay.autoresizingMask = [.width, .height]
        addSubview(overlay)
        setAccessibilityLabel("Treemap")
        setAccessibilityRole(.image)
        setAccessibilityElement(true)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ scan: Scan?, root: UInt32) {
        if scan !== self.scan { painting = nil }
        self.scan = scan
        self.root = root
        overlay.hover = nil
        repaint()
    }

    func repaint() {
        ticket += 1
        guard let scan, bounds.width > 8, bounds.height > 8 else {
            painting = nil; needsDisplay = true; placeSelection(); return
        }
        let mine = ticket, root = root, size = bounds.size
        let scale = window?.backingScaleFactor ?? 2
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        queue.async { [weak self] in
            // Skip sizes that are already out of date while the window is being dragged.
            guard let self, DispatchQueue.main.sync(execute: { self.ticket == mine }) else { return }
            let map = scan.locked {
                sf_render(scan.raw, root, Int32(size.width * scale), Int32(size.height * scale),
                          Float(scale), Palette.raw, dark ? 0x3A3D42 : 0xE4E6EA,
                          dark ? 0x1C1D20 : 0x9DA2AA)!
            }
            let done = Painting(scan: scan, map: map, scale: scale)
            DispatchQueue.main.async {
                guard self.ticket == mine else { return }
                self.painting = done
                self.needsDisplay = true
                self.placeSelection()
            }
        }
    }

    private func placeSelection() {
        guard let painting, let selected, let scan, selected != root, scan.isInside(selected, root)
        else { overlay.selection = nil; return }
        overlay.selection = painting.rect(of: selected)
    }

    override func setFrameSize(_ size: NSSize) {
        let changed = size != frame.size
        super.setFrameSize(size)
        if changed { repaint() }
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); repaint() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); repaint() }

    // MARK: Drawing

    override func draw(_ dirty: NSRect) {
        guard let painting else {
            NSColor.windowBackgroundColor.setFill(); bounds.fill(); return
        }
        painting.image.draw(in: bounds, from: .zero, operation: .copy, fraction: 1,
                            respectFlipped: true, hints: nil)
        guard painting.image.size == bounds.size
            || abs(painting.image.size.width - bounds.width) < 1.5 else { return }
        drawLabels(painting)
    }

    private func drawLabels(_ p: Painting) {
        let clip = NSMutableParagraphStyle(); clip.lineBreakMode = .byTruncatingTail
        let header: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
            .foregroundColor: NSColor.labelColor, .paragraphStyle: clip]
        var headerSize = header
        headerSize[.foregroundColor] = NSColor.secondaryLabelColor
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = 2; shadow.shadowOffset = NSSize(width: 0, height: -0.5)
        let tile: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white, .shadow: shadow, .paragraphStyle: clip]
        for i in 0..<p.map.pointee.nrects {
            let r = p.map.pointee.rects[i]
            let isHeader = r.header != 0
            let box = p.points(r)
            guard isHeader || (box.width > 70 && box.height > 34) else { continue }
            let n = p.scan.node(r.node)
            if n.kind == UInt8(SF_DIR) && !isHeader && n.count > 0 { continue }   // its contents have labels
            if n.flags & UInt8(SF_REMOVED) != 0 { continue }
            let name = p.scan.name(r.node), size = Format.size(n.size)
            if isHeader {
                // The name may be shortened; the size is shown whole or not at all.
                let room = box.width - 10
                let sizeWidth = ceil((size as NSString).size(withAttributes: header).width)
                let nameWidth = ceil((name as NSString).size(withAttributes: header).width)
                let both = room >= min(nameWidth, 40) + 8 + sizeWidth
                let shown = both ? min(nameWidth, room - 8 - sizeWidth) : room
                (name as NSString).draw(in: NSRect(x: box.minX + 5, y: box.minY + 1.5, width: shown, height: 14),
                                        withAttributes: header)
                if both {
                    (size as NSString).draw(in: NSRect(x: box.minX + 5 + shown + 8, y: box.minY + 1.5,
                                                       width: sizeWidth + 1, height: 14), withAttributes: headerSize)
                }
            } else {
                (name as NSString).draw(in: NSRect(x: box.minX + 6, y: box.minY + 4, width: box.width - 12, height: 15),
                                        withAttributes: tile)
                (size as NSString).draw(in: NSRect(x: box.minX + 6, y: box.minY + 18, width: box.width - 12, height: 15),
                                        withAttributes: tile)
            }
        }
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited,
                                       .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    private func node(_ e: NSEvent) -> UInt32? {
        guard let n = painting?.node(at: convert(e.locationInWindow, from: nil)), let scan,
              scan.node(n).flags & UInt8(SF_REMOVED) == 0 else { return nil }
        return n
    }
    override func mouseMoved(with e: NSEvent) {
        let n = node(e)
        overlay.hover = n.flatMap { $0 == root ? nil : painting?.rect(of: $0) }
        onHover?(n)
    }
    override func mouseExited(with e: NSEvent) { overlay.hover = nil; onHover?(nil) }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        guard let n = node(e) else { return }
        if e.clickCount == 2 { onOpen?(n) } else if n != root { onSelect?(n) }
    }
    override func menu(for e: NSEvent) -> NSMenu? {
        guard let n = node(e), n != root else { return nil }
        onSelect?(n)
        return menuFor?(n)
    }
}

/// The colour key under the treemap.
final class LegendView: NSStackView {
    convenience init(_: Void = ()) {
        self.init(frame: .zero)
        orientation = .horizontal
        spacing = 10
        for (i, c) in Palette.categories.dropFirst().enumerated() {
            let dot = NSView()
            dot.wantsLayer = true
            dot.layer?.backgroundColor = Palette.color(c.rgb).cgColor
            dot.layer?.cornerRadius = 2.5
            dot.widthAnchor.constraint(equalToConstant: 10).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 10).isActive = true
            let label = NSTextField(labelWithString: c.name)
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            let pair = NSStackView(views: [dot, label])
            pair.spacing = 4
            addArrangedSubview(pair)
            // In a narrow window drop whole entries from the end rather than cutting one off.
            setVisibilityPriority(.init(900 - Float(i)), for: pair)
        }
        setClippingResistancePriority(.required, for: .horizontal)
        setHuggingPriority(.defaultLow, for: .horizontal)
    }
}
