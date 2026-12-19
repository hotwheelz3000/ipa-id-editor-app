import Foundation

/// Reads and edits the entitlements stored in a Mach-O code signature.
///
/// Edits happen in place and never change the file size: the edited blob gets a
/// smaller length and the bytes it no longer uses are zeroed. The old signature
/// stops being valid, which is fine because the IPA is signed again afterwards.
public enum EntitlementEditor {
    /// Keys every signer rewrites from the profile. Never offered for removal.
    public static let identityKeys: Set<String> = [
        "application-identifier", "com.apple.developer.team-identifier",
        "keychain-access-groups", "get-task-allow"
    ]

    struct Blob { let offset: UInt64; let length: Int; let magic: UInt32 }
    static let xmlMagic: UInt32 = 0xfade7171
    static let derMagic: UInt32 = 0xfade7172

    private struct File {
        let handle: FileHandle
        let end: UInt64
        func read(_ offset: UInt64, _ count: Int) throws -> [UInt8] {
            guard count >= 0, offset <= end, UInt64(count) <= end - offset else { throw EditorError.invalidIPA }
            try handle.seek(toOffset: offset)
            guard let d = try handle.read(upToCount: count), d.count == count else { throw EditorError.invalidIPA }
            return Array(d)
        }
    }
    static func u32(_ a: [UInt8], _ i: Int, little: Bool) -> UInt32 {
        if little { return (0..<4).reduce(0) { $0 | (UInt32(a[i+$1]) << (8*$1)) } }
        return (0..<4).reduce(0) { ($0 << 8) | UInt32(a[i+$1]) }
    }
    static func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24 & 0xff), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)] }

    /// Every XML and DER entitlement blob in every slice of the Mach-O.
    private static func blobs(_ f: File) throws -> [Blob] {
        let first = try f.read(0, 8)
        let magic = u32(first, 0, little: false)
        var bases: [UInt64] = []
        if magic == 0xcafebabe || magic == 0xcafebabf {
            let wide = magic == 0xcafebabf
            let stride = wide ? 32 : 20
            let count = Int(u32(first, 4, little: false))
            guard count > 0, count <= 32 else { return [] }
            let arch = try f.read(8, count * stride)
            for j in 0..<count {
                var base = UInt64(u32(arch, j*stride + 8, little: false))
                if wide { base = (base << 32) | UInt64(u32(arch, j*stride + 12, little: false)) }
                bases.append(base)
            }
        } else {
            bases = [0]
        }
        var found: [Blob] = []
        for base in bases {
            let header = try f.read(base, 32)
            let m = u32(header, 0, little: true)
            guard m == 0xfeedfacf || m == 0xfeedface else { continue }
            let headerSize: UInt64 = m == 0xfeedfacf ? 32 : 28
            let count = Int(u32(header, 16, little: true))
            let length = Int(u32(header, 20, little: true))
            guard count <= 10000, length <= 4_000_000 else { continue }
            let cmds = try f.read(base + headerSize, length)
            var i = 0
            for _ in 0..<count {
                guard i + 8 <= cmds.count else { break }
                let kind = u32(cmds, i, little: true)
                let size = Int(u32(cmds, i+4, little: true))
                guard size >= 8, size <= cmds.count - i else { break }
                if kind == 0x1d, size >= 16 {
                    let start = base + UInt64(u32(cmds, i+8, little: true))
                    let len = Int(u32(cmds, i+12, little: true))
                    guard len >= 12, len <= 16_000_000 else { break }
                    let sig = try f.read(start, len)
                    guard u32(sig, 0, little: false) == 0xfade0cc0 else { break }
                    let n = Int(u32(sig, 8, little: false))
                    guard n <= 1024, 12 + 8*n <= sig.count else { break }
                    for k in 0..<n {
                        let type = u32(sig, 12 + 8*k, little: false)
                        guard type == 5 || type == 7 else { continue }
                        let loc = Int(u32(sig, 16 + 8*k, little: false))
                        guard loc <= sig.count - 8 else { continue }
                        let bm = u32(sig, loc, little: false)
                        let bl = Int(u32(sig, loc+4, little: false))
                        guard bm == (type == 5 ? xmlMagic : derMagic), bl >= 8, bl <= sig.count - loc else { continue }
                        found.append(Blob(offset: start + UInt64(loc), length: bl, magic: bm))
                    }
                }
                i += size
            }
        }
        return found
    }

    private static func xmlDict(_ payload: [UInt8]) -> [String: Any]? {
        var bytes = Data(payload)
        while bytes.last == 0 { bytes.removeLast() }
        return (try? PropertyListSerialization.propertyList(from: bytes, options: [], format: nil)) as? [String: Any]
    }

    /// The entitlements of the first slice that has XML entitlements, or nil.
    public static func read(_ url: URL) -> [String: Any]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(), end >= 32 else { return nil }
        let f = File(handle: handle, end: end)
        guard let list = try? blobs(f) else { return nil }
        for b in list where b.magic == xmlMagic {
            if let raw = try? f.read(b.offset + 8, b.length - 8), let dict = xmlDict(raw) { return dict }
        }
        return nil
    }

    /// Removes `keys` from every entitlement blob. Returns true if anything changed.
    @discardableResult
    public static func remove(_ keys: Set<String>, from url: URL) throws -> Bool {
        guard !keys.isEmpty else { return false }
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        guard end >= 32 else { return false }
        let f = File(handle: handle, end: end)
        var changed = false
        for b in try blobs(f) {
            let payload = try f.read(b.offset + 8, b.length - 8)
            let edited: [UInt8]?
            if b.magic == xmlMagic {
                guard var dict = xmlDict(payload) else { throw EditorError.entitlementsUnreadable }
                let before = dict.count
                for k in keys { dict.removeValue(forKey: k) }
                if dict.count == before {
                    edited = nil
                } else {
                    let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
                    edited = Array(data)
                }
            } else {
                edited = try DER.removing(keys, from: payload)
            }
            guard let edited else { continue }
            guard edited.count <= payload.count else { throw EditorError.entitlementsUnreadable }
            let newLength = UInt32(8 + edited.count)
            var replacement = be32(b.magic)
            replacement += be32(newLength)
            replacement += edited
            replacement += [UInt8](repeating: 0, count: payload.count - edited.count)
            try handle.seek(toOffset: b.offset)
            try handle.write(contentsOf: Data(replacement))
            changed = true
        }
        return changed
    }

    /// Minimal DER tree for Apple's DER entitlements:
    /// [APPLICATION 16] { INTEGER version, [CONTEXT 16] { SEQUENCE { UTF8String key, value }... } }
    enum DER {
        final class Node {
            let tag: UInt8
            var value: [UInt8]
            var children: [Node]?
            init(tag: UInt8, value: [UInt8], children: [Node]?) { self.tag = tag; self.value = value; self.children = children }
            func encoded() -> [UInt8] {
                let body = children.map { $0.flatMap { $0.encoded() } } ?? value
                return [tag] + DER.length(body.count) + body
            }
        }
        static func length(_ n: Int) -> [UInt8] {
            if n < 0x80 { return [UInt8(n)] }
            var bytes: [UInt8] = []
            var v = n
            while v > 0 { bytes.insert(UInt8(v & 0xff), at: 0); v >>= 8 }
            return [0x80 | UInt8(bytes.count)] + bytes
        }
        static func parse(_ b: [UInt8], _ cursor: inout Int, _ end: Int, depth: Int) throws -> Node {
            guard depth < 32, cursor + 2 <= end else { throw EditorError.entitlementsUnreadable }
            let tag = b[cursor]; cursor += 1
            guard tag & 0x1f != 0x1f else { throw EditorError.entitlementsUnreadable }
            var len = Int(b[cursor]); cursor += 1
            if len & 0x80 != 0 {
                let count = len & 0x7f
                guard count > 0, count <= 4, count <= end - cursor else { throw EditorError.entitlementsUnreadable }
                len = 0
                for _ in 0..<count { len = (len << 8) | Int(b[cursor]); cursor += 1 }
            }
            guard len <= end - cursor else { throw EditorError.entitlementsUnreadable }
            let stop = cursor + len
            if tag & 0x20 != 0 {
                var kids: [Node] = []
                while cursor < stop { kids.append(try parse(b, &cursor, stop, depth: depth + 1)) }
                return Node(tag: tag, value: [], children: kids)
            }
            let node = Node(tag: tag, value: Array(b[cursor..<stop]), children: nil)
            cursor = stop
            return node
        }
        static func removing(_ keys: Set<String>, from payload: [UInt8]) throws -> [UInt8]? {
            var cursor = 0
            let root = try parse(payload, &cursor, payload.count, depth: 0)
            guard root.tag == 0x70, let parts = root.children,
                  let dict = parts.first(where: { $0.tag == 0xb0 }), let entries = dict.children else { throw EditorError.entitlementsUnreadable }
            let kept = entries.filter { entry in
                guard entry.tag == 0x30, let kv = entry.children, let key = kv.first, key.tag == 0x0c,
                      let name = String(bytes: key.value, encoding: .utf8) else { return true }
                return !keys.contains(name)
            }
            guard kept.count != entries.count else { return nil }
            dict.children = kept
            return root.encoded()
        }
    }
}
