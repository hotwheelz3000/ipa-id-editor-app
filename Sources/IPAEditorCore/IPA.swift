import Foundation
import ZIPFoundation

public struct AppInfo: Sendable {
    public let name: String
    public let bundleID: String
    public let version: String
    public let build: String
    public let plistPath: String
    public let fileSharing: Bool
    public let openInPlace: Bool
    public let hasEmbeddedTargets: Bool
    public let embeddedEntitlements: MemoryEntitlements?
}
public struct MemoryEntitlements: Sendable {
    public let increasedMemory: Bool
    public let extendedAddressing: Bool
}
public struct ExportOptions: Sendable {
    public let bundleID: String
    public let enableFileSharing: Bool
    public let profile: Profile?
    public init(bundleID: String, enableFileSharing: Bool, profile: Profile?) {
        self.bundleID = bundleID
        self.enableFileSharing = enableFileSharing
        self.profile = profile
    }
}
public enum IPAEditor {
    private static let maxPlist = 8 * 1024 * 1024
    private static func plistBytes(_ archive: Archive, _ entry: Entry) throws -> Data {
        guard entry.uncompressedSize <= UInt64(maxPlist) else { throw EditorError.invalidIPA }
        var bytes = Data()
        _ = try archive.extract(entry) { chunk in
            guard chunk.count <= maxPlist - bytes.count else { throw EditorError.invalidIPA }
            bytes.append(chunk)
        }
        return bytes
    }
    private static func plist(_ archive: Archive, _ entry: Entry) throws -> [String: Any] {
        let bytes = try plistBytes(archive, entry)
        guard let p = try PropertyListSerialization.propertyList(from: bytes, options: [], format: nil) as? [String: Any] else {
            throw EditorError.invalidIPA
        }
        return p
    }
    private static func scan(_ archive: Archive) throws -> (Entry, Bool) {
        var entries: [Entry] = []
        var seen = Set<String>()
        var nested = false
        for entry in archive {
            let path = entry.path
            let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard !path.hasPrefix("/"), !path.contains("\\"), !parts.contains(".."), !parts.contains(".") else { throw EditorError.invalidArchivePath }
            guard seen.insert(path).inserted else { throw EditorError.duplicateEntry }
            if parts.count == 3, parts[0] == "Payload", parts[1].hasSuffix(".app"), parts[2] == "Info.plist", entry.type == .file {
                entries.append(entry)
            }
            if parts.count > 3, parts.first == "Payload", parts[1].hasSuffix(".app"),
               parts.dropFirst(2).contains(where: { $0.hasSuffix(".appex") || $0.hasSuffix(".app") }) { nested = true }
        }
        guard entries.count == 1, let main = entries.first else { throw EditorError.invalidIPA }
        return (main, nested)
    }
    private static func readEntitlements(archive: Archive, path: String) -> MemoryEntitlements? {
        guard let entry = archive[path], entry.type == .file, entry.uncompressedSize < 700_000_000 else { return nil }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            _ = try archive.extract(entry, to: temp)
            let file = try FileHandle(forReadingFrom: temp)
            defer { try? file.close() }
            let end = try file.seekToEnd()
            func read(_ offset: UInt64, _ count: Int) throws -> [UInt8] {
                guard count >= 0, offset <= end, UInt64(count) <= end - offset else { throw EditorError.invalidIPA }
                try file.seek(toOffset: offset)
                guard let d = try file.read(upToCount: count), d.count == count else { throw EditorError.invalidIPA }
                return Array(d)
            }
            func u32(_ a: [UInt8], _ i: Int, little: Bool) -> UInt32 {
                if little { return (0..<4).reduce(0) { $0 | (UInt32(a[i+$1]) << (8*$1)) } }
                return (0..<4).reduce(0) { ($0 << 8) | UInt32(a[i+$1]) }
            }
            // Scan a thin little-endian arm64 Mach-O or the first arm64 fat slice.
            var base: UInt64 = 0
            let initial = try read(0, 8)
            let magic = u32(initial, 0, little: false)
            if magic == 0xcafebabe || magic == 0xcafebabf {
                let wide = magic == 0xcafebabf
                let stride = wide ? 32 : 20
                let count = Int(u32(initial, 4, little: false))
                guard count > 0, count <= 32 else { return nil }
                let arch = try read(8, count * stride)
                var found = false
                for j in 0..<count {
                    let pos = j * stride
                    if u32(arch, pos, little: false) == 0x0100000c {
                        base = UInt64(u32(arch, pos+8, little: false))
                        if wide { base = (base << 32) | UInt64(u32(arch, pos+12, little: false)) }
                        found = true; break
                    }
                }
                guard found else { return nil }
            }
            let header = try read(base, 32)
            guard u32(header, 0, little: true) == 0xfeedfacf else { return nil }
            let count = Int(u32(header, 16, little: true))
            let length = Int(u32(header, 20, little: true))
            guard count <= 10000, length <= 4_000_000 else { return nil }
            let cmds = try read(base+32, length)
            var i = 0
            for _ in 0..<count {
                guard i+8 <= cmds.count else { return nil }
                let kind = u32(cmds, i, little: true)
                let size = Int(u32(cmds, i+4, little: true))
                guard size >= 8, size <= cmds.count-i else { return nil }
                if kind == 0x1d, size >= 16 {
                    let start = UInt64(u32(cmds, i+8, little: true))
                    let len = Int(u32(cmds, i+12, little: true))
                    guard len >= 12, len <= 16_000_000 else { return nil }
                    let sig = try read(base+start, len)
                    guard u32(sig, 0, little: false) == 0xfade0cc0 else { return nil }
                    let blobs = Int(u32(sig, 8, little: false))
                    guard blobs <= 1024, 12+8*blobs <= sig.count else { return nil }
                    for k in 0..<blobs {
                        let slot = 12+8*k
                        guard u32(sig, slot, little: false) == 5 else { continue }
                        let loc = Int(u32(sig, slot+4, little: false))
                        guard loc <= sig.count-8, u32(sig, loc, little: false) == 0xfade7171 else { return nil }
                        let blobLen = Int(u32(sig, loc+4, little: false))
                        guard blobLen >= 8, blobLen <= sig.count-loc else { return nil }
                        var bytes = Data(sig[(loc+8)..<(loc+blobLen)])
                        while bytes.last == 0 { bytes.removeLast() }
                        guard let dict = try PropertyListSerialization.propertyList(from: bytes, options: [], format: nil) as? [String: Any] else { return nil }
                        return MemoryEntitlements(
                            increasedMemory: dict["com.apple.developer.kernel.increased-memory-limit"] as? Bool ?? false,
                            extendedAddressing: dict["com.apple.developer.kernel.extended-virtual-addressing"] as? Bool ?? false
                        )
                    }
                }
                i += size
            }
        } catch { return nil }
        return nil
    }
    public static func inspect(_ url: URL, includeSignature: Bool = true) throws -> AppInfo {
        let archive = try Archive(url: url, accessMode: .read)
        let (entry, nested) = try scan(archive)
        let p = try plist(archive, entry)
        guard let id = p["CFBundleIdentifier"] as? String,
              let executable = p["CFBundleExecutable"] as? String,
              !executable.isEmpty, !executable.contains("/"), !executable.contains("\\"), executable != ".", executable != "..",
              p["CFBundlePackageType"] as? String == "APPL"
        else { throw EditorError.invalidIPA }
        let execPath = (entry.path as NSString).deletingLastPathComponent + "/" + executable
        guard archive[execPath]?.type == .file else { throw EditorError.missingExecutable }
        return AppInfo(name: p["CFBundleDisplayName"] as? String ?? p["CFBundleName"] as? String ?? "App",
                       bundleID: id, version: p["CFBundleShortVersionString"] as? String ?? "Unknown",
                       build: p["CFBundleVersion"] as? String ?? "Unknown", plistPath: entry.path,
                       fileSharing: p["UIFileSharingEnabled"] as? Bool ?? false,
                       openInPlace: p["LSSupportsOpeningDocumentsInPlace"] as? Bool ?? false,
                       hasEmbeddedTargets: nested,
                       embeddedEntitlements: includeSignature ? readEntitlements(archive: archive, path: execPath) : nil)
    }
    public static func export(input: URL, output: URL, options: ExportOptions) throws {
        guard input.standardizedFileURL != output.standardizedFileURL, !FileManager.default.fileExists(atPath: output.path) else { throw EditorError.verificationFailed }
        let original = try inspect(input, includeSignature: false)
        let newID = options.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Profile.validBundleID(newID) else { throw EditorError.invalidID }
        if let p = options.profile {
            guard !p.isExpired else { throw EditorError.expiredProfile }
            guard p.authorizes(newID) else { throw EditorError.profileMismatch }
        }
        if original.hasEmbeddedTargets, newID != original.bundleID { throw EditorError.embeddedExtensions }
        guard newID != original.bundleID || (options.enableFileSharing && (!original.fileSharing || !original.openInPlace)) else { throw EditorError.noChanges }
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        do {
            let size = (try input.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
            let disk = try output.deletingLastPathComponent().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
            if let disk, size > 0, disk < Int64(size) * 3 + 50_000_000 { throw EditorError.insufficientSpace }
            try fm.copyItem(at: input, to: output)
            let before = try entryInventory(input)
            // Scope the archive so its file handle closes before reopening to validate.
            do {
                let archive = try Archive(url: output, accessMode: .update)
                guard let entry = archive[original.plistPath] else { throw EditorError.invalidIPA }
                let bytes = try plistBytes(archive, entry)
                var format = PropertyListSerialization.PropertyListFormat.xml
                guard var p = try PropertyListSerialization.propertyList(from: bytes, options: [], format: &format) as? [String: Any] else { throw EditorError.invalidIPA }
                p["CFBundleIdentifier"] = newID
                if options.enableFileSharing {
                    p["UIFileSharingEnabled"] = true
                    p["LSSupportsOpeningDocumentsInPlace"] = true
                }
                let newBytes = try PropertyListSerialization.data(fromPropertyList: p, format: format, options: 0)
                let plistURL = staging.appendingPathComponent(original.plistPath)
                try fm.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try newBytes.write(to: plistURL)
                try archive.remove(entry)
                try archive.addEntry(with: original.plistPath, relativeTo: staging, compressionMethod: .deflate)
            }
            let after = try entryInventory(output)
            guard Set(before.keys) == Set(after.keys) else { throw EditorError.verificationFailed }
            for k in before.keys where k != original.plistPath {
                guard before[k] == after[k] else { throw EditorError.verificationFailed }
            }
            let check = try inspect(output, includeSignature: false)
            guard check.bundleID == newID,
                  !options.enableFileSharing || (check.fileSharing && check.openInPlace) else { throw EditorError.verificationFailed }
        } catch {
            try? fm.removeItem(at: output)
            throw error
        }
    }
    private static func entryInventory(_ url: URL) throws -> [String: String] {
        let archive = try Archive(url: url, accessMode: .read)
        _ = try scan(archive)
        return Dictionary(uniqueKeysWithValues: archive.map { ($0.path, "\($0.uncompressedSize):\($0.checksum)") })
    }
}
