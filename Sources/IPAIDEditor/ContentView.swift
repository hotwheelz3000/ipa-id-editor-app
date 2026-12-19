import SwiftUI
import UIKit
import UniformTypeIdentifiers
import IPAEditorCore

struct ContentView: View {
    @State private var profiles: [Profile] = Self.loadProfiles()
    @State private var selectedProfileID: String?
    @State private var inputURL: URL?
    @State private var appInfo: AppInfo?
    @State private var proposedID = ""
    @State private var enableSharing = false
    @State private var removeKeys: Set<String> = []
    @State private var exportedURL: URL?
    @State private var isImporting = false
    @State private var importKind: ImportKind = .ipa
    @State private var busy: String?
    @State private var notice: String?
    @State private var confirming = false
    @State private var workspace = FileManager.default.temporaryDirectory
        .appendingPathComponent("IPA-ID-Editor-\(UUID().uuidString)", isDirectory: true)
    private enum ImportKind { case ipa, profile }
    private let accent = Color(red: 0.64, green: 0.69, blue: 1)
    private var profile: Profile? { profiles.first { $0.id == selectedProfileID } }
    private var bundleID: String { proposedID.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool {
        guard let appInfo, Profile.validBundleID(bundleID), let inputURL else { return false }
        guard FileManager.default.fileExists(atPath: inputURL.path) else { return false }
        if let profile, profile.isExpired || !profile.authorizes(bundleID) { return false }
        if appInfo.hasEmbeddedTargets && bundleID != appInfo.bundleID { return false }
        return bundleID != appInfo.bundleID || !removeKeys.isEmpty || (enableSharing && (!appInfo.fileSharing || !appInfo.openInPlace))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "lock.shield")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(accent)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("IPA ID Editor").font(.largeTitle.bold())
                            Text("Edit an IPA before signing. Your files stay on this device.")
                                .foregroundStyle(.secondary).font(.subheadline)
                        }
                    }
                    profileSection
                    ipaSection
                    if let info = appInfo { editSection(info); removalSection(info); entitlementSection(info); exportSection }
                    if let busy {
                        HStack(spacing: 14) {
                            ProgressView().tint(accent)
                            Text(busy).font(.callout).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding()
                    }
                    if let url = exportedURL {
                        panel {
                            Label("IPA ready for signing", systemImage: "checkmark.seal.fill")
                                .font(.headline).foregroundStyle(.green)
                            Text(url.lastPathComponent).font(.subheadline).textSelection(.enabled)
                            ShareLink(item: url) {
                                Label("Share or save IPA", systemImage: "square.and.arrow.up")
                                    .frame(maxWidth: .infinity, minHeight: 52)
                            }.buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
                            Text("Choose Save to Files, then import the IPA into Feather or upload it to Signulous. Re-signing is required.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if inputURL != nil || exportedURL != nil {
                        Button("Clear working copies", role: .destructive, action: clearWorkspace)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .accessibilityHint("Removes temporary files only. Original files and exported copies saved elsewhere remain.")
                    }
                    Text(BuildInfo.label)
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
                .padding(20)
                .frame(maxWidth: 650)
                .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemBackground))
            .navigationBarTitleDisplayMode(.inline)
            .preferredColorScheme(.dark)
        }
        .disabled(busy != nil)
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            handleImport(result)
        }
        .alert("IPA ID Editor", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) { notice = nil }
        } message: { Text(notice ?? "") }
        .confirmationDialog("Export modified IPA?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Create modified copy", action: export)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The original stays untouched. Apps with the same bundle ID may replace one another when installed. The modified IPA must be signed again.")
        }
        .onAppear { if selectedProfileID == nil { selectedProfileID = profiles.first?.id } }
    }

    private var profileSection: some View {
        panel {
            Label("Provisioning profile", systemImage: "doc.badge.gearshape").font(.headline)
            if !profiles.isEmpty {
                Picker("Profile", selection: $selectedProfileID) {
                    Text("Manual mode").tag(String?.none)
                    ForEach(profiles) { p in Text(p.name).tag(Optional(p.id)) }
                }
                .pickerStyle(.menu)
                .frame(minHeight: 48)
                .onChange(of: selectedProfileID) { _, _ in applyProfile() }
            }
            if let p = profile {
                Text(p.bundlePattern).font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .accessibilityLabel("Authorized bundle identifier: \(p.bundlePattern)")
                if p.isExpired {
                    Label("Profile expired", systemImage: "xmark.circle.fill").foregroundStyle(.red)
                } else if let expires = p.expires {
                    Text("Expires " + expires.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                }
                if p.isWildcard { Text("Wildcard profile: choose a matching identifier.").font(.caption).foregroundStyle(.secondary) }
                Button("Remove saved profile", role: .destructive) {
                    profiles.removeAll { $0.id == p.id }
                    selectedProfileID = profiles.first?.id
                    saveProfiles()
                    applyProfile()
                }.font(.subheadline).frame(minHeight: 44)
            } else {
                Text("Import a .mobileprovision file to detect the allowed identifier automatically, or enter an ID manually.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            primaryButton("Import profile", icon: "doc.badge.plus") {
                importKind = .profile; isImporting = true
            }
            Text("No private certificate or password needed. Only profile metadata is saved on this phone.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var ipaSection: some View {
        panel {
            Label("IPA file", systemImage: "shippingbox").font(.headline)
            if let a = appInfo {
                Text(a.name).font(.title2.bold())
                Text("Version \(a.version) · Build \(a.build)").font(.caption).foregroundStyle(.secondary)
                Text(a.bundleID).font(.system(.subheadline, design: .monospaced)).textSelection(.enabled)
                Text(inputURL?.lastPathComponent ?? "").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Choose an IPA from the Files app. The original will not be edited.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            primaryButton(appInfo == nil ? "Choose IPA" : "Choose another IPA", icon: "folder") {
                importKind = .ipa; isImporting = true
            }
        }
    }

    private func editSection(_ info: AppInfo) -> some View {
        panel {
            Label("Bundle identifier", systemImage: "fingerprint").font(.headline)
            TextField("com.example.app", text: $proposedID)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .font(.system(.body, design: .monospaced))
                .textFieldStyle(.roundedBorder)
                .frame(minHeight: 52)
                .accessibilityLabel("New bundle identifier")
                .onChange(of: proposedID) { _, _ in exportedURL = nil }
            HStack(spacing: 10) {
                Button("Original ID") { proposedID = info.bundleID }
                    .frame(minHeight: 48)
                Spacer()
                if profile != nil { Button("Match profile", action: applyProfile).frame(minHeight: 48) }
            }
            if let p = profile, !p.authorizes(bundleID) {
                Label("ID does not match the selected profile.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.subheadline)
            } else if !Profile.validBundleID(bundleID) {
                Text("Enter a valid bundle ID.").foregroundStyle(.orange).font(.subheadline)
            } else if let p = profile, p.authorizes(bundleID) {
                Label("ID matches the selected profile", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green).font(.subheadline)
            }
            if info.hasEmbeddedTargets {
                Label("Embedded apps or extensions detected. ID changes are blocked because these targets require additional signing configuration.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.footnote)
            }
            Divider()
            Toggle("Enable file sharing", isOn: $enableSharing)
                .frame(minHeight: 52).tint(accent)
                .onChange(of: enableSharing) { _, _ in exportedURL = nil }
            Text("Adds document sharing and opening-in-place flags. It does not grant unrestricted file access or fix every file picker issue.")
                .font(.footnote).foregroundStyle(.secondary)
            if info.fileSharing && info.openInPlace {
                Text("Both flags are already enabled in this IPA.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func removalSection(_ a: AppInfo) -> some View {
        let keys = (a.entitlementKeys ?? []).filter { !EntitlementEditor.identityKeys.contains($0) }
        let unsupported = Set(profile?.unsupported(keys) ?? [])
        return panel {
            Label("Entitlements", systemImage: "checklist").font(.headline)
            if a.entitlementKeys == nil {
                Text("Could not read this app's entitlements.").font(.subheadline).foregroundStyle(.secondary)
            } else if keys.isEmpty {
                Text("This app asks for no special entitlements.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                if let p = profile, p.entitlementKeys == nil {
                    Label("Import this profile again so the app can spot entitlements it doesn't allow.", systemImage: "arrow.clockwise")
                        .font(.footnote).foregroundStyle(.orange)
                } else if !unsupported.isEmpty {
                    Label("\(unsupported.count) not allowed by your profile. Remove them so the app installs.", systemImage: "exclamationmark.triangle")
                        .font(.subheadline).foregroundStyle(.orange)
                } else if profile != nil {
                    Label("All allowed by your profile", systemImage: "checkmark.circle.fill")
                        .font(.subheadline).foregroundStyle(.green)
                }
                ForEach(keys, id: \.self) { key in
                    Toggle(isOn: Binding(
                        get: { removeKeys.contains(key) },
                        set: { on in
                            if on { removeKeys.insert(key) } else { removeKeys.remove(key) }
                            exportedURL = nil
                        })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(key).font(.system(.caption, design: .monospaced)).lineLimit(2)
                            if unsupported.contains(key) {
                                Text("Not in profile").font(.caption2.bold()).foregroundStyle(.orange)
                            }
                        }
                    }
                    .tint(.red).frame(minHeight: 44)
                    .accessibilityLabel("Remove \(key)")
                }
                Text("Turned-on entitlements are removed from the app before signing. Features that rely on them won't work.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func entitlementSection(_ a: AppInfo) -> some View {
        panel {
            Label("Memory entitlements", systemImage: "memorychip").font(.headline)
            Text("Read-only compatibility check").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Text("Profile").font(.caption.bold()).frame(width: 63)
                Text("IPA").font(.caption.bold()).frame(width: 63)
            }
            memoryRow("Increased memory", profile?.increasedMemory, a.embeddedEntitlements?.increasedMemory)
            memoryRow("Extended virtual addressing", profile?.extendedAddressing, a.embeddedEntitlements?.extendedAddressing)
            Text("The IPA column reads original XML code-signature entitlements when available. The signer must regenerate the signature and retain required permissions; this editor cannot grant or validate them.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
    private func memoryRow(_ name: String, _ p: Bool?, _ a: Bool?) -> some View {
        HStack {
            Text(name).font(.subheadline)
            Spacer(minLength: 8)
            entitlementIcon(p).frame(width: 63)
            entitlementIcon(a).frame(width: 63)
        }.padding(.vertical, 5)
    }
    private func entitlementIcon(_ value: Bool?) -> some View {
        Image(systemName: value == true ? "checkmark.circle.fill" : value == false ? "xmark.circle" : "questionmark.circle")
            .foregroundStyle(value == true ? Color.green : value == false ? Color.orange : Color.secondary)
            .accessibilityLabel(value == true ? "Present" : value == false ? "Not present" : "Unknown")
    }

    private var exportSection: some View {
        panel {
            Label("Export", systemImage: "square.and.arrow.up").font(.headline)
            if let info = appInfo, info.bundleID != bundleID {
                Label("Apps sharing this ID can replace each other. Back up app data first.", systemImage: "exclamationmark.shield")
                    .font(.subheadline).foregroundStyle(.orange)
            }
            primaryButton("Create modified IPA", icon: "wrench.and.screwdriver") { confirming = true }
                .disabled(!valid)
            Text("The existing signature will no longer be valid after editing. Sign the exported copy in Feather or Signulous.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
    }
    private func primaryButton(_ label: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: icon).font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 54)
        }.buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
    }
    private func applyProfile() {
        if let profile, !profile.isWildcard { proposedID = profile.bundlePattern }
        else if let appInfo { proposedID = appInfo.bundleID }
        selectUnsupported()
        exportedURL = nil
    }
    private func selectUnsupported() {
        removeKeys = Set(profile?.unsupported(appInfo?.entitlementKeys ?? []) ?? [])
    }
    private static func loadProfiles() -> [Profile] {
        guard let raw = UserDefaults.standard.data(forKey: "ipa-profile-metadata-v1") else { return [] }
        return (try? JSONDecoder().decode([Profile].self, from: raw)) ?? []
    }
    private func saveProfiles() {
        if let data = try? JSONEncoder().encode(profiles) { UserDefaults.standard.set(data, forKey: "ipa-profile-metadata-v1") }
    }
    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            if (error as NSError).code != NSUserCancelledError { notice = error.localizedDescription }
        case .success(let urls):
            guard let url = urls.first else { return }
            if importKind == .profile { importProfile(url) } else { importIPA(url) }
        }
    }
    private func importProfile(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            guard url.pathExtension.lowercased() == "mobileprovision" else { throw EditorError.unsupportedFile }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 16 * 1024 * 1024 else { throw EditorError.invalidProfile }
            let p = try Profile.parse(data: Data(contentsOf: url))
            profiles.removeAll { $0.id == p.id }; profiles.append(p)
            selectedProfileID = p.id; saveProfiles(); applyProfile()
        } catch { notice = error.localizedDescription }
    }
    private func importIPA(_ url: URL) {
        guard url.pathExtension.lowercased() == "ipa" else { notice = EditorError.unsupportedFile.localizedDescription; return }
        busy = "Copying and inspecting IPA…"
        let root = workspace
        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) { () -> (URL, AppInfo) in
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let dest = folder.appendingPathComponent(url.lastPathComponent)
                    do {
                        try FileManager.default.copyItem(at: url, to: dest)
                        return (dest, try IPAEditor.inspect(dest))
                    } catch {
                        try? FileManager.default.removeItem(at: folder)
                        throw error
                    }
                }.value
                if let old = inputURL { try? FileManager.default.removeItem(at: old.deletingLastPathComponent()) }
                inputURL = result.0
                appInfo = result.1
                proposedID = result.1.bundleID
                if let profile, !profile.isWildcard { proposedID = profile.bundlePattern }
                enableSharing = false; exportedURL = nil
                selectUnsupported()
            } catch { notice = error.localizedDescription }
            busy = nil
        }
    }
    private func export() {
        guard valid, let input = inputURL else { return }
        busy = "Creating and verifying modified IPA…"; exportedURL = nil
        let options = ExportOptions(bundleID: bundleID, enableFileSharing: enableSharing, profile: profile, removeEntitlements: removeKeys)
        let root = workspace
        Task {
            do {
                let output = try await Task.detached(priority: .userInitiated) { () -> URL in
                    let folder = root.appendingPathComponent("Export-\(UUID().uuidString)", isDirectory: true)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let originalName = input.deletingPathExtension().lastPathComponent
                    let dest = folder.appendingPathComponent(originalName + "-Edited.ipa")
                    do {
                        try IPAEditor.export(input: input, output: dest, options: options)
                        return dest
                    } catch {
                        try? FileManager.default.removeItem(at: folder)
                        throw error
                    }
                }.value
                exportedURL = output
            } catch { notice = error.localizedDescription }
            busy = nil
        }
    }
    private func clearWorkspace() {
        try? FileManager.default.removeItem(at: workspace)
        inputURL = nil; appInfo = nil; exportedURL = nil; proposedID = ""; enableSharing = false; removeKeys = []
    }
}
