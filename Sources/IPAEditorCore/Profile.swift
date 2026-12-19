import Foundation

public enum EditorError: LocalizedError {
    case invalidProfile, invalidIPA, invalidID, invalidArchivePath, duplicateEntry
    case embeddedExtensions, profileMismatch, expiredProfile, verificationFailed, missingExecutable
    case insufficientSpace, unsupportedFile, noChanges, entitlementsUnreadable
    public var errorDescription: String? {
        switch self {
        case .invalidProfile: return "Could not read a provisioning profile. Select a .mobileprovision file, not the certificate or ZIP."
        case .invalidIPA: return "This archive does not contain exactly one valid top-level iOS app."
        case .invalidID: return "Enter a valid reverse-DNS bundle ID using letters, numbers, dots and hyphens."
        case .invalidArchivePath: return "The IPA contains an unsafe archive path."
        case .duplicateEntry: return "The IPA contains duplicate archive entries."
        case .embeddedExtensions: return "This app has embedded apps or extensions. Automatic bundle ID changes are disabled for this version because those targets may require coordinated signing changes."
        case .profileMismatch: return "The chosen bundle ID is not authorized by this provisioning profile."
        case .expiredProfile: return "The chosen provisioning profile has expired."
        case .verificationFailed: return "The exported IPA failed validation. The original was not modified."
        case .missingExecutable: return "The app executable is missing."
        case .insufficientSpace: return "There is not enough free storage. Allow about three times the IPA size for working copies and export."
        case .unsupportedFile: return "Choose an IPA or .mobileprovision file."
        case .noChanges: return "No changes were requested."
        case .entitlementsUnreadable: return "Could not edit this app's entitlements. The original was not modified."
        }
    }
}

public struct Profile: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let applicationIdentifier: String
    public let teamID: String
    public let bundlePattern: String
    public let expires: Date?
    public let increasedMemory: Bool
    public let extendedAddressing: Bool
    /// All entitlement names the profile allows. Nil for profiles saved by version 1.0.
    public let entitlementKeys: [String]?
    public var isWildcard: Bool { bundlePattern.contains("*") }
    public var isExpired: Bool { expires.map { $0 <= Date() } ?? false }
    /// Entitlements the app asks for that this profile doesn't allow, or nil if
    /// the profile was saved without its entitlement list.
    public func unsupported(_ appKeys: [String]) -> [String]? {
        guard let entitlementKeys else { return nil }
        let allowed = Set(entitlementKeys)
        return appKeys.filter { !allowed.contains($0) && !EntitlementEditor.identityKeys.contains($0) }
    }
    public func authorizes(_ bundleID: String) -> Bool {
        if bundlePattern == "*" { return true }
        if bundlePattern.hasSuffix(".*") {
            let prefix = String(bundlePattern.dropLast())
            return bundleID.hasPrefix(prefix) && bundleID.count > prefix.count
        }
        return bundleID == bundlePattern
    }
    public static func parse(data: Data) throws -> Profile {
        guard data.count <= 16 * 1024 * 1024 else { throw EditorError.invalidProfile }
        let payload: Data
        if let decoded = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil), decoded is [String: Any] {
            payload = data
        } else if let cms = try? CMSContent.extract(data) {
            payload = cms
        } else {
            throw EditorError.invalidProfile
        }
        guard
            let plist = try? PropertyListSerialization.propertyList(from: payload, options: [], format: nil),
            let values = plist as? [String: Any],
            let ent = values["Entitlements"] as? [String: Any],
            let identifier = ent["application-identifier"] as? String,
            let split = identifier.firstIndex(of: ".")
        else { throw EditorError.invalidProfile }
        let appPrefix = String(identifier[..<split])
        let pattern = String(identifier[identifier.index(after: split)...])
        guard !appPrefix.isEmpty, pattern == "*" ||
              (pattern.hasSuffix(".*") && validBundleID(String(pattern.dropLast(2)) + ".placeholder")) ||
              validBundleID(pattern) else { throw EditorError.invalidProfile }
        return Profile(
            id: values["UUID"] as? String ?? identifier,
            name: values["Name"] as? String ?? "Provisioning profile",
            applicationIdentifier: identifier,
            teamID: appPrefix,
            bundlePattern: pattern,
            expires: values["ExpirationDate"] as? Date,
            increasedMemory: ent["com.apple.developer.kernel.increased-memory-limit"] as? Bool ?? false,
            extendedAddressing: ent["com.apple.developer.kernel.extended-virtual-addressing"] as? Bool ?? false,
            entitlementKeys: ent.keys.sorted()
        )
    }

    // Only the public profile metadata is saved, never certificates or keys.
    public static func validBundleID(_ value: String) -> Bool {
        guard value.utf8.count <= 255, !value.isEmpty,
              !value.hasPrefix("."), !value.hasSuffix("."), value.contains(".")
        else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")
        return value.split(separator: ".", omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && $0.unicodeScalars.allSatisfy { allowed.contains($0) }
        }
    }
}

// Extract the encapsulated plist from DER CMS SignedData. This is metadata
// parsing, not cryptographic signature or certificate validation.
private enum CMSContent {
    private struct Node { let tag: UInt8; let value: Range<Int> }
    private struct Reader {
        let bytes: [UInt8]
        func read(_ cursor: inout Int, within end: Int) throws -> Node {
            guard cursor >= 0, cursor + 2 <= end else { throw EditorError.invalidProfile }
            let tag = bytes[cursor]; cursor += 1
            let first = Int(bytes[cursor]); cursor += 1
            var length = first
            if first & 0x80 != 0 {
                let count = first & 0x7f
                guard count > 0, count <= 4, count <= end - cursor else { throw EditorError.invalidProfile }
                length = 0
                for _ in 0..<count { length = (length << 8) | Int(bytes[cursor]); cursor += 1 }
            }
            guard length <= end - cursor else { throw EditorError.invalidProfile }
            let node = Node(tag: tag, value: cursor..<(cursor + length))
            cursor += length
            return node
        }
        func children(_ node: Node) throws -> [Node] {
            var position = node.value.lowerBound
            var output: [Node] = []
            while position < node.value.upperBound {
                guard output.count < 4096 else { throw EditorError.invalidProfile }
                output.append(try read(&position, within: node.value.upperBound))
            }
            return output
        }
        func octets(_ node: Node, depth: Int = 0) throws -> Data {
            guard depth <= 10 else { throw EditorError.invalidProfile }
            if node.tag == 0x04 { return Data(bytes[node.value]) }
            guard node.tag == 0x24 || node.tag == 0xa0 else { throw EditorError.invalidProfile }
            var data = Data()
            for child in try children(node) { data.append(try octets(child, depth: depth + 1)) }
            return data
        }
    }
    static func extract(_ data: Data) throws -> Data {
        let r = Reader(bytes: Array(data))
        var offset = 0
        let outer = try r.read(&offset, within: r.bytes.count)
        guard outer.tag == 0x30 else { throw EditorError.invalidProfile }
        let content = try r.children(outer)
        let signedDataOID: [UInt8] = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x07, 0x02]
        guard content.count == 2, content[0].tag == 0x06, Array(r.bytes[content[0].value]) == signedDataOID, content[1].tag == 0xa0 else { throw EditorError.invalidProfile }
        let explicit = try r.children(content[1])
        guard let inner = explicit.first, inner.tag == 0x30 else { throw EditorError.invalidProfile }
        let signed = try r.children(inner)
        guard signed.count >= 3, signed[2].tag == 0x30 else { throw EditorError.invalidProfile }
        let encap = try r.children(signed[2])
        guard encap.count >= 2, encap[1].tag == 0xa0 else { throw EditorError.invalidProfile }
        return try r.octets(encap[1])
    }
}
