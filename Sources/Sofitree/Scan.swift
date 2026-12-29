import CScan
import Foundation

/// Owns one finished or running scan. Drawing happens off the main thread, so
/// anything that changes the tree takes the same lock as drawing.
final class Scan {
    let raw: OpaquePointer
    let root: String
    private let lock = NSLock()

    init(root: String, skipping: [String]) {
        self.root = root
        raw = sf_create(root, 0)
        for p in skipping { sf_skip(raw, p) }
    }
    deinit { sf_free(raw) }

    func locked<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    func node(_ i: UInt32) -> sf_node { sf_get(raw, i).pointee }
    /// For showing only: file names may hold line breaks (Finder's "Icon\r" does).
    func name(_ i: UInt32) -> String {
        if i == 0 { return displayRoot }
        let s = String(cString: sf_name(raw, i))
        guard s.unicodeScalars.contains(where: { $0.value < 32 }) else { return s }
        return String(String.UnicodeScalarView(s.unicodeScalars.filter { $0.value >= 32 }))
    }
    func child(_ dir: UInt32, _ n: Int) -> UInt32 { sf_child(raw, dir, UInt32(n)) }
    func isFolder(_ i: UInt32) -> Bool { node(i).kind == UInt8(SF_DIR) }

    var displayRoot: String {
        root == "/" ? "This Mac" : (root as NSString).lastPathComponent
    }

    func path(_ i: UInt32) -> String? {
        var buf = [CChar](repeating: 0, count: 65536)
        return sf_path(raw, i, &buf, buf.count) > 0 ? String(cString: buf) : nil
    }

    /// From the scanned folder down to `i`, both included.
    func chain(_ i: UInt32) -> [UInt32] {
        var out = [i], n = i
        while n != 0 { n = node(n).parent; out.append(n) }
        return out.reversed()
    }

    func isInside(_ i: UInt32, _ folder: UInt32) -> Bool {
        var n = i
        while n != folder { if n == 0 { return false }; n = node(n).parent }
        return true
    }
}

enum Format {
    private static let bytes: ByteCountFormatter = {
        let f = ByteCountFormatter(); f.countStyle = .file; return f
    }()
    private static let count: NumberFormatter = {
        let f = NumberFormatter(); f.numberStyle = .decimal; return f
    }()
    static func size(_ n: UInt64) -> String { bytes.string(fromByteCount: Int64(clamping: n)) }
    static func number(_ n: some BinaryInteger) -> String { count.string(from: NSNumber(value: Int64(n))) ?? "\(n)" }
    static func files(_ n: some BinaryInteger) -> String { number(n) + (n == 1 ? " file" : " files") }
}
