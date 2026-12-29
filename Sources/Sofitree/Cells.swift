import AppKit
import CScan
import UniformTypeIdentifiers

/// Table cells used by both the folder list and the largest files list.
enum Cells {
    private static var icons: [String: NSImage] = [:]

    static func name(_ v: NSTableView) -> NSTableCellView {
        let id = NSUserInterfaceItemIdentifier("name")
        if let c = v.makeView(withIdentifier: id, owner: nil) as? NSTableCellView { return c }
        let c = NSTableCellView(); c.identifier = id
        let image = NSImageView(), t = NSTextField(labelWithString: "")
        t.lineBreakMode = .byTruncatingTail
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for s in [image, t] { s.translatesAutoresizingMaskIntoConstraints = false; c.addSubview(s) }
        c.imageView = image; c.textField = t
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: c.leadingAnchor),
            image.centerYAnchor.constraint(equalTo: c.centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: 16),
            image.heightAnchor.constraint(equalToConstant: 16),
            t.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 5),
            t.trailingAnchor.constraint(equalTo: c.trailingAnchor),
            t.centerYAnchor.constraint(equalTo: c.centerYAnchor)])
        return c
    }

    static func file(_ v: NSTableView) -> FileCell {
        let id = NSUserInterfaceItemIdentifier("file")
        if let c = v.makeView(withIdentifier: id, owner: nil) as? FileCell { return c }
        let c = FileCell(); c.identifier = id
        return c
    }

    static func number(_ v: NSTableView, _ id: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        if let c = v.makeView(withIdentifier: id, owner: nil) as? NSTableCellView { return c }
        let c = NSTableCellView(); c.identifier = id
        let t = NSTextField(labelWithString: "")
        t.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        t.alignment = .right
        t.translatesAutoresizingMaskIntoConstraints = false
        c.addSubview(t); c.textField = t
        NSLayoutConstraint.activate([
            t.leadingAnchor.constraint(equalTo: c.leadingAnchor),
            t.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -4),
            t.centerYAnchor.constraint(equalTo: c.centerYAnchor)])
        return c
    }

    static func icon(_ scan: Scan, _ i: UInt32) -> NSImage {
        let ext = (scan.name(i) as NSString).pathExtension.lowercased()
        let folder = scan.isFolder(i)
        if folder, ext == "app", let p = scan.path(i) { return NSWorkspace.shared.icon(forFile: p) }
        let key = folder ? "/" : ext
        if let hit = icons[key] { return hit }
        let made = NSWorkspace.shared.icon(for: folder ? .folder : UTType(filenameExtension: ext) ?? .data)
        icons[key] = made
        return made
    }
}

/// A file's name with its folder on a second line.
final class FileCell: NSTableCellView {
    let place = NSTextField(labelWithString: "")
    override init(frame: NSRect) {
        super.init(frame: frame)
        let image = NSImageView(), name = NSTextField(labelWithString: "")
        name.lineBreakMode = .byTruncatingMiddle
        place.lineBreakMode = .byTruncatingMiddle
        place.font = .systemFont(ofSize: 10.5)
        place.textColor = .secondaryLabelColor
        for s in [image, name, place] { s.translatesAutoresizingMaskIntoConstraints = false; addSubview(s) }
        imageView = image; textField = name
        for t in [name, place] {
            t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            NSLayoutConstraint.activate([
                t.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 7),
                t.trailingAnchor.constraint(equalTo: trailingAnchor)])
        }
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            image.centerYAnchor.constraint(equalTo: centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: 22),
            image.heightAnchor.constraint(equalToConstant: 22),
            name.bottomAnchor.constraint(equalTo: centerYAnchor, constant: 1),
            place.topAnchor.constraint(equalTo: centerYAnchor, constant: 2)])
    }
    required init?(coder: NSCoder) { fatalError() }
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { place.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor }
    }
}
