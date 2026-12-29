// Command-line checks for the scanner.
//   scantool <folder> [threads]   time a scan and show the biggest items
//   scantool check <folder>       also verify the totals, treemap and removal
import CScan
import Foundation

var args = Array(CommandLine.arguments.dropFirst())
let checking = args.first == "check"
if checking { args.removeFirst() }
guard let folder = args.first else { print("usage: scantool [check] <folder> [threads]"); exit(2) }
let s = sf_create(folder, Int32(args.count > 1 ? Int(args[1]) ?? 0 : 0))!
let t0 = Date()
let ok = sf_run(s)
let took = Date().timeIntervalSince(t0)
guard ok else { print("failed: \(String(cString: strerror(sf_error(s))))"); exit(1) }
let root = sf_get(s, 0).pointee
print(String(format: "%.2f s  %u items  %u files  %llu KB  %u unreadable",
             took, sf_node_count(s), root.files, root.size / 1024, sf_unreadable(s)))
if !checking {
    for i in 0..<min(root.count, 8) {
        let c = sf_child(s, 0, i)
        print(String(format: "%10.2f GB  ", Double(sf_get(s, c).pointee.size) / 1e9) + String(cString: sf_name(s, c)))
    }
    exit(0)
}

var bad = 0
func expect(_ ok: Bool, _ what: String) { print(ok ? "  ok    " : "  FAIL  ", what); if !ok { bad += 1 } }

func totalsHold() -> Bool {
    for i in 0..<sf_node_count(s) {
        let n = sf_get(s, i).pointee
        if n.kind != UInt8(SF_DIR) || n.count == 0 || n.flags & UInt8(SF_REMOVED) != 0 { continue }
        var size: UInt64 = 0, files: UInt32 = 0, last = UInt64.max
        for k in 0..<n.count {
            let c = sf_get(s, sf_child(s, i, k)).pointee
            if c.parent != i || c.size > last { return false }
            last = c.size; size += c.size; files += c.files
        }
        if size != n.size || files != n.files { return false }
    }
    return true
}
expect(totalsHold(), "every folder equals the sum of its contents, biggest first")

let palette = [UInt32](repeating: 0x808080, count: Int(SF_CAT_COUNT))
let (w, h) = (2400, 1500)
let t1 = Date()
let m = sf_render(s, 0, Int32(w), Int32(h), 2, palette, 0xEEEEEE, 0x999999)!
print(String(format: "  treemap painted in %.0f ms, %d tiles", Date().timeIntervalSince(t1) * 1000, m.pointee.nrects))
func inspect(_ m: UnsafeMutablePointer<sf_map>) -> (owned: Bool, error: Double) {
    var area: [UInt32: Int] = [:]
    for p in 0..<(w * h) { area[m.pointee.ids[p], default: 0] += 1 }
    var off = 0.0
    for (i, a) in area where a > 4000 && sf_get(s, i).pointee.kind == UInt8(SF_FILE) {
        let fair = Double(sf_get(s, i).pointee.size) / Double(root.size) * Double(w * h)
        off = max(off, abs(Double(a) / fair - 1))
    }
    return (area.keys.allSatisfy { $0 < sf_node_count(s) }, off)
}
expect(inspect(m).owned, "every pixel belongs to an item")
// Folder title strips take room from what is inside, so judge areas without them:
// at this scale no folder is big enough to get one.
let bare = sf_render(s, 0, Int32(w), Int32(h), 10000, palette, 0xEEEEEE, 0x999999)!
let error = inspect(bare).error
expect(error < 0.05, String(format: "tile areas match file sizes (worst %.1f%% off)", error * 100))
sf_map_free(bare)
sf_map_free(m)

/// Compares the quick list with sorting every file.
func largestHolds() -> Bool {
    func gone(_ i: UInt32) -> Bool {
        var n = i
        while n != UInt32.max { if sf_get(s, n).pointee.flags & UInt8(SF_REMOVED) != 0 { return true }; n = sf_get(s, n).pointee.parent }
        return false
    }
    let every = (1..<max(1, sf_node_count(s))).filter {
        let n = sf_get(s, $0).pointee
        return n.kind == UInt8(SF_FILE) && n.size > 0 && !gone($0)
    }.sorted { (sf_get(s, $0).pointee.size, $1) > (sf_get(s, $1).pointee.size, $0) }
    for limit in [1, 2, 7, 1000] {
        var got = [UInt32](repeating: 0, count: limit)
        let n = Int(sf_largest(s, &got, UInt32(limit)))
        if Array(got.prefix(n)) != Array(every.prefix(limit)) { return false }
    }
    return true
}
let t2 = Date()
var top = [UInt32](repeating: 0, count: 1000)
_ = sf_largest(s, &top, 1000)
print(String(format: "  largest files found in %.0f ms", Date().timeIntervalSince(t2) * 1000))
expect(largestHolds(), "largest files match a full sort")

if root.count > 0 {
    var gone = sf_child(s, 0, 0)
    while sf_get(s, gone).pointee.count > 1 { gone = sf_child(s, gone, 0) }
    let g = sf_get(s, gone).pointee
    sf_remove(s, gone); sf_remove(s, gone)      // the second must do nothing
    let now = sf_get(s, 0).pointee
    expect(now.size == root.size - g.size && now.files == root.files - g.files, "removing an item lowers the total by its size, once")
    expect(totalsHold(), "totals still add up after removing it")
    expect(largestHolds(), "largest files leave out what was removed")
}
exit(bad == 0 ? 0 : 1)
