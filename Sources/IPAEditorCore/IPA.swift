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
    /// Entitlement names found in the app and its extensions; nil if unreadable.
    public let entitlementKeys: [String]?
}
public struct MemoryEntitlements: Sendable {
    public let increasedMemory: Bool
    public let extendedAddressing: Bool
}
public struct ExportOptions: Sendable {
    public let bundleID: String
    public let enableFileSharing: Bool
    public let profile: Profile?
    public let removeEntitlements: Set<String>
    public init(bundleID: String, enableFileSharing: Bool, profile: Profile?, removeEntitlements: Set<String> = []) {
        self.bundleID = bundleID
        self.enableFileSharing = enableFileSharing
        self.profile = profile
        self.removeEntitlements = removeEntitlements.subtracting(EntitlementEditor.identityKeys)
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
    /// Executables of the main app and any nested apps or extensions.
    private static func executablePaths(_ archive: Archive, mainPlist: String) throws -> [String] {
        var paths: [String] = []
        for entry in archive where entry.type == .file && entry.path.hasPrefix("Payload/") && entry.path.hasSuffix("/Info.plist") {
            let folder = (entry.path as NSString).deletingLastPathComponent
            guard entry.path == mainPlist || folder.hasSuffix(".appex") || (folder.hasSuffix(".app") && folder.split(separator: "/").count > 2) else { continue }
            guard let p = try? plist(archive, entry), let exe = p["CFBundleExecutable"] as? String,
                  !exe.isEmpty, !exe.contains("/"), !exe.contains("\\"), exe != ".", exe != ".." else { continue }
            let path = folder + "/" + exe
            if archive[path]?.type == .file { paths.append(path) }
        }
        return paths
    }
    private static func withExtracted<T>(_ archive: Archive, _ path: String, _ body: (URL) throws -> T) -> T? {
        guard let entry = archive[path], entry.type == .file, entry.uncompressedSize < 700_000_000 else { return nil }
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            _ = try archive.extract(entry, to: temp)
            return try body(temp)
        } catch { return nil }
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
        var mainEntitlements: [String: Any]?
        var keys: Set<String>?
        if includeSignature {
            mainEntitlements = withExtracted(archive, execPath) { EntitlementEditor.read($0) } ?? nil
            if let mainEntitlements { keys = Set(mainEntitlements.keys) }
            for path in try executablePaths(archive, mainPlist: entry.path) where path != execPath {
                if let dict = withExtracted(archive, path, { EntitlementEditor.read($0) }) ?? nil {
                    keys = (keys ?? []).union(dict.keys)
                }
            }
        }
        return AppInfo(name: p["CFBundleDisplayName"] as? String ?? p["CFBundleName"] as? String ?? "App",
                       bundleID: id, version: p["CFBundleShortVersionString"] as? String ?? "Unknown",
                       build: p["CFBundleVersion"] as? String ?? "Unknown", plistPath: entry.path,
                       fileSharing: p["UIFileSharingEnabled"] as? Bool ?? false,
                       openInPlace: p["LSSupportsOpeningDocumentsInPlace"] as? Bool ?? false,
                       hasEmbeddedTargets: nested,
                       embeddedEntitlements: mainEntitlements.map {
                           MemoryEntitlements(
                               increasedMemory: $0["com.apple.developer.kernel.increased-memory-limit"] as? Bool ?? false,
                               extendedAddressing: $0["com.apple.developer.kernel.extended-virtual-addressing"] as? Bool ?? false)
                       },
                       entitlementKeys: keys?.sorted())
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
        let removals = options.removeEntitlements
        guard newID != original.bundleID || !removals.isEmpty
                || (options.enableFileSharing && (!original.fileSharing || !original.openInPlace)) else { throw EditorError.noChanges }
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
            var changed: Set<String> = [original.plistPath]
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
                if !removals.isEmpty {
                    for path in try executablePaths(archive, mainPlist: original.plistPath) {
                        guard let exeEntry = archive[path] else { continue }
                        let exeURL = staging.appendingPathComponent(path)
                        try fm.createDirectory(at: exeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                        _ = try archive.extract(exeEntry, to: exeURL)
                        guard try EntitlementEditor.remove(removals, from: exeURL) else { continue }
                        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exeURL.path)
                        try archive.remove(exeEntry)
                        try archive.addEntry(with: path, relativeTo: staging, compressionMethod: .deflate)
                        changed.insert(path)
                    }
                }
            }
            let after = try entryInventory(output)
            guard Set(before.keys) == Set(after.keys) else { throw EditorError.verificationFailed }
            for k in before.keys where !changed.contains(k) {
                guard before[k] == after[k] else { throw EditorError.verificationFailed }
            }
            let check = try inspect(output, includeSignature: !removals.isEmpty)
            if !removals.isEmpty, let left = check.entitlementKeys, !removals.isDisjoint(with: left) {
                throw EditorError.verificationFailed
            }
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
