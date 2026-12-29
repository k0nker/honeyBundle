import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ArchiveKit
import PackageKit

/// Signing & Notarization pane (honeypkg-window-plan.md §5.6 — shell now,
/// behavior later). Explore mode shows a read-only summary of what the
/// package's signature says; the identity picker, notary profile, and
/// staple controls are wired into the layout now and enabled with the
/// signing work package.
struct SigningPane: View {
    @Bindable var model: PkgEditorModel
    @State private var showOnboarding = false

    private var signature: PkgSignature? { model.document?.signature }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                signatureStatusCard
                identityCard
                notarizationCard

                if !model.isEditable {
                    readOnlyNote
                }
            }
            .padding(24)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .sheet(isPresented: $showOnboarding) {
            NotaryOnboardingSheet(model: model)
        }
    }

    // MARK: Signature status

    private var signatureStatusCard: some View {
        ZimSection("Current Signature State") {
            HStack(spacing: 12) {
                statusPill
                VStack(alignment: .leading, spacing: 3) {
                    Text(signature?.displayText ?? "Signature not checked")
                        .font(.callout)
                    Text("Reported by /usr/sbin/pkgutil --check-signature")
                        .zimMicroLabelStyle()
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 9)

            if let certificate = signature?.certificate,
               !certificate.signerName.isEmpty {
                Divider().opacity(0.5)
                certificateDetails(certificate)
            }
        }
    }

    /// Leaf signer, team id, expiry, and the issuing chain reported by
    /// pkgutil for a signed package.
    private func certificateDetails(_ certificate: PkgSignature.CertificateInfo) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Label("Signed By", systemImage: "person.badge.shield.checkmark")
                    .foregroundStyle(HoneyPalette.textSecondary)
                    .fixedSize()
                // Fill the remaining width instead of a Spacer so long
                // signer names get all the space and wrap, not truncate.
                Text(certificate.signerName)
                    .font(.callout)
                    .textSelection(.enabled)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.vertical, 9)
            .overlay(alignment: .bottom) { Divider().opacity(0.5) }

            ZimFieldRow("Team Identifier",
                        value: certificate.teamId.isEmpty ? "—" : certificate.teamId,
                        showsDivider: !certificate.expires.isEmpty)
            {
                if !certificate.teamId.isEmpty {
                    Image(systemName: "building.2")
                        .font(.system(size: 10))
                        .foregroundStyle(HoneyPalette.textSecondary)
                }
            }

            if !certificate.expires.isEmpty {
                ZimFieldRow("Leaf Expires", value: certificate.expires)
            }

            if !certificate.authorities.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("CERTIFICATE CHAIN")
                        .zimMicroLabelStyle()
                    ForEach(Array(certificate.authorities.enumerated()), id: \.offset) { _, authority in
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 8))
                                .foregroundStyle(HoneyPalette.textSecondary)
                            Text(authority)
                                .font(.callout)
                                .foregroundStyle(HoneyPalette.textSecondary)
                        }
                    }
                }
                .padding(.top, 9)
            }
        }
    }

    @ViewBuilder
    private var statusPill: some View {
        switch signature?.state {
        case .signed:
            ZimStatusPill(text: "Signed",
                          systemImage: "checkmark.seal.fill",
                          color: HoneyPalette.success)
        case .unsigned:
            ZimStatusPill(text: "Unsigned",
                          systemImage: "exclamationmark.seal",
                          color: HoneyPalette.warning)
        default:
            ZimStatusPill(text: "Unknown",
                          systemImage: "questionmark.seal",
                          color: HoneyPalette.textSecondary)
        }
    }

    // MARK: Signing identity

    private var identityCard: some View {
        ZimSection("Signing Identity") {
            VStack(spacing: 0) {
                if model.isEditable {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Installer Identity")
                            .foregroundStyle(HoneyPalette.textSecondary)
                        // HStack + Spacer pins the menu picker to
                        // the leading edge below the header.
                        HStack(spacing: 0) {
                            Picker("", selection: identitySelection) {
                                Text("None (unsigned)").tag(String?.none)
                                // Only installer identities sign packages —
                                // `productsign` rejects application identities
                                // ("Developer ID Application", …).
                                ForEach(model.signingIdentities.filter(\.isInstaller)) { identity in
                                    Text(identity.displayName)
                                        .tag(String?.some(identity.displayName))
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            Spacer(minLength: 0)
                        }
                        if !model.signingIdentities.contains(where: \.isInstaller) {
                            Text("No installer identity found. Create a Developer ID Installer certificate to sign packages.")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(.vertical, 9)
                    Divider().opacity(0.5)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("DMG Identity")
                            .foregroundStyle(HoneyPalette.textSecondary)
                        HStack(spacing: 0) {
                            Picker("", selection: applicationIdentitySelection) {
                                Text("None").tag(String?.none)
                                // DMGs are signed with codesign, which
                                // rejects Installer identities ("this
                                // identity cannot be used for signing
                                // code"); only Application identities work.
                                ForEach(model.signingIdentities.filter(\.isApplication)) { identity in
                                    Text(identity.displayName)
                                        .tag(String?.some(identity.displayName))
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            Spacer(minLength: 0)
                        }
                        if !model.signingIdentities.contains(where: \.isApplication) {
                            Text("No application identity found. Create a Developer ID Application certificate to sign DMGs.")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(.vertical, 9)
                    Divider().opacity(0.5)
                    disabledFieldRow("Team Identifier",
                                     value: selectedIdentityTeamValue,
                                     placeholder: selectedIdentity == nil)
                    Divider().opacity(0.5)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Secure Timestamp")
                            .foregroundStyle(HoneyPalette.textSecondary)
                        Toggle("Secure Timestamp",
                               isOn: Binding(
                                   get: { model.buildOptions.useTimestamp },
                                   set: { value in
                                       model.updateBuildOptions {
                                           $0.useTimestamp = value
                                       }
                                   }))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .padding(.vertical, 9)
                    Divider().opacity(0.5)
                    Button("Refresh Identities") {
                        model.refreshSigning()
                    }
                    .padding(.vertical, 9)
                } else {
                    disabledFieldRow("Installer Identity",
                                     value: identityLabel,
                                     placeholder: true)
                    Divider().opacity(0.5)
                    disabledFieldRow("Team Identifier",
                                     value: identityTeamValue,
                                     placeholder: true)
                }
            }
        }
    }

    private var identitySelection: Binding<String?> {
        Binding(
            get: { model.buildOptions.signingIdentity },
            set: { newValue in
                model.selectSigningIdentity(
                    model.signingIdentities.first {
                        $0.displayName == newValue
                    })
            })
    }

    private var applicationIdentitySelection: Binding<String?> {
        Binding(
            get: { model.buildOptions.applicationIdentity },
            set: { newValue in
                model.selectApplicationIdentity(
                    model.signingIdentities.first {
                        $0.displayName == newValue
                    })
            })
    }

    private var selectedIdentity: SigningIdentity? {
        model.signingIdentities.first {
            $0.displayName == model.buildOptions.signingIdentity
        }
    }

    private var selectedIdentityTeamValue: String {
        guard let team = selectedIdentity?.teamId, !team.isEmpty else {
            return "Not selected"
        }
        return team
    }

    private var identityLabel: String {
        if !model.isEditable {
            // Explore surfaces what the package itself says; identity
            // pickers are editor-only.
            if let name = signature?.certificate?.signerName, !name.isEmpty {
                return name
            }
            if signature?.isSigned == true { return "Present in package" }
            return "None embedded"
        }
        return "Developer ID Installer"
    }

    /// Explore reports the team id parsed from the leaf certificate; the
    /// editor picker arrives with the signing work package.
    private var identityTeamValue: String {
        if !model.isEditable {
            if let team = signature?.certificate?.teamId, !team.isEmpty {
                return team
            }
            return signature?.isSigned == true ? "Present in package" : "None embedded"
        }
        return "Not selected"
    }

    /// A read-only field row (well-styled value) used while the editor's
    /// pickers are not yet wired up.
    private func disabledFieldRow(_ label: String, value: String,
                                  placeholder: Bool) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .foregroundStyle(HoneyPalette.textSecondary)
            Spacer(minLength: 12)
            Text(value)
                .font(.callout)
                .foregroundStyle(placeholder
                                 ? HoneyPalette.textSecondary
                                 : HoneyPalette.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(HoneyPalette.wellFill,
                            in: RoundedRectangle(cornerRadius: 7,
                                                 style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(HoneyPalette.wellStroke, lineWidth: 1)
                }
        }
        .padding(.vertical, 9)
    }

    // MARK: Notarization

    private var notarizationCard: some View {
        ZimSection("Notarization & Stapling") {
            VStack(spacing: 0) {
                if model.isEditable {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Notary Profile")
                            .foregroundStyle(HoneyPalette.textSecondary)
                        HStack(spacing: 8) {
                            TextField("Profile name (e.g. sschatmix-notary)",
                                      text: Binding(
                                        get: {
                                            model.buildOptions.keychainProfile
                                                ?? ""
                                        },
                                        set: { model.selectNotaryProfile(
                                            $0.isEmpty ? nil : $0) }))
                                .textFieldStyle(.roundedBorder)
                            Button("Validate") {
                                model.validateNotaryProfile()
                            }
                            if let valid = model.notaryProfileValid {
                                ZimStatusPill(
                                    text: valid ? "Profile valid"
                                                : "Profile not found",
                                    systemImage: valid
                                        ? "checkmark.seal.fill"
                                        : "exclamationmark.seal",
                                    color: valid ? HoneyPalette.success
                                                 : HoneyPalette.warning)
                            }
                        }
                        Text("Profiles are stored in the keychain by name and are never enumerated — type the name you created, then Validate runs `xcrun notarytool history --keychain-profile <name>`. At build time the same name goes to `notarytool submit --keychain-profile`.")
                            .font(.callout)
                            .foregroundStyle(HoneyPalette.textSecondary)
                        DisclosureGroup("How to create a notary profile") {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Apple ID + app-specific password:")
                                    .font(.callout)
                                Text("xcrun notarytool store-credentials <name> --apple-id <you@example.com> --team-id <TEAMID> --password <app-specific password>")
                                    .font(.callout.monospaced())
                                    .foregroundStyle(HoneyPalette.textSecondary)
                                Text("App Store Connect API key:")
                                    .font(.callout)
                                Text("xcrun notarytool store-credentials <name> --key <AuthKey_XXXX.p8> --key-id <ID> --issuer <ID>")
                                    .font(.callout.monospaced())
                                    .foregroundStyle(HoneyPalette.textSecondary)
                                Text("Or use “Add Profile…” below — it runs the same `store-credentials` call. Create the profile once; the same name works for the app and for pkg builds.")
                                    .font(.callout)
                                    .foregroundStyle(HoneyPalette.textSecondary)
                            }
                            .padding(.top, 6)
                        }
                        Button("Add Profile…") {
                            showOnboarding = true
                        }
                    }
                    .padding(.vertical, 9)
                    Divider().opacity(0.5)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Notarize after signing")
                            .foregroundStyle(HoneyPalette.textSecondary)
                        Toggle("Notarize after signing",
                               isOn: Binding(
                                   get: { model.buildOptions.notarize },
                                   set: { value in
                                       model.updateBuildOptions {
                                           $0.notarize = value
                                       }
                                   }))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .padding(.vertical, 9)
                } else {
                    disabledFieldRow("Notary Profile",
                                     value: "None configured",
                                     placeholder: true)
                }
                Divider().opacity(0.5)
                HStack(spacing: 12) {
                    Text("Staple State")
                        .foregroundStyle(HoneyPalette.textSecondary)
                    Spacer(minLength: 12)
                    ZimStatusPill(text: stapleLabel,
                                  systemImage: stapleImage,
                                  color: stapleColor)
                }
                .padding(.vertical, 9)
                .overlay(alignment: .bottom) { Divider().opacity(0.5) }

                HStack(spacing: 12) {
                    Text("Purge policy-scan cache (spctl --purge; needs admin)")
                        .foregroundStyle(HoneyPalette.textSecondary)
                    Spacer(minLength: 12)
                    ZimBubbleButton(title: "Purge…", systemImage: "trash") {
                        model.purgePolicyCache()
                    }
                }
                .padding(.vertical, 9)
                if let purgeResult = model.purgeResult {
                    HStack(spacing: 8) {
                        Text(purgeResult)
                            .font(.caption)
                            .foregroundStyle(HoneyPalette.textSecondary)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 6)
                }
            }
        }
    }

    private var stapleLabel: String {
        if let summary = model.lastBuildSummary {
            if summary.notarized { return "Stapled" }
            if summary.signed { return "Not verified" }
            return "Unsigned"
        }
        return signature?.isSigned == true ? "Not verified" : "Not applicable"
    }

    private var stapleImage: String {
        model.lastBuildSummary?.notarized == true
            ? "pin.fill" : "pin.slash"
    }

    private var stapleColor: Color {
        model.lastBuildSummary?.notarized == true
            ? HoneyPalette.success : HoneyPalette.textSecondary
    }

    // MARK: Read-only note

    private var readOnlyNote: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .font(.system(size: 10))
                .foregroundStyle(HoneyPalette.textSecondary)
            Text("This is a read-only view of the package's signature. Clone the package to configure signing in an editable project.")
                .font(.callout)
                .foregroundStyle(HoneyPalette.textSecondary)
            Spacer(minLength: 0)
        }
        .zimMicroLabelStyle()
    }
}

/// Onboarding sheet wrapping `xcrun notarytool store-credentials`
/// (plan §6.4): Apple ID + app-specific password, or an App Store
/// Connect API key.
struct NotaryOnboardingSheet: View {
    @Bindable var model: PkgEditorModel
    @Environment(\.dismiss) private var dismiss

    enum Mode: String, CaseIterable {
        case appleID = "Apple ID"
        case apiKey = "API Key"
    }

    @State private var mode: Mode = .appleID
    @State private var profileName = "Notary"
    @State private var appleId = ""
    @State private var teamId = ""
    @State private var password = ""
    @State private var keyId = ""
    @State private var issuer = ""
    @State private var keyURL: URL?
    @State private var resultMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Notary Profile")
                .font(.headline)
            Picker("", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            sheetField("Profile name", text: $profileName)
            if mode == .appleID {
                sheetField("Apple ID", text: $appleId)
                sheetField("Team ID", text: $teamId)
                SecureField("App-specific password", text: $password)
                    .textFieldStyle(.roundedBorder)
            } else {
                sheetField("Key ID", text: $keyId)
                sheetField("Issuer ID", text: $issuer)
                HStack {
                    Text(keyURL?.lastPathComponent ?? "No .p8 key selected")
                        .font(.callout)
                        .foregroundStyle(HoneyPalette.textSecondary)
                    Spacer()
                    Button("Choose .p8…") { pickKeyFile() }
                }
            }

            if let resultMessage {
                Text(resultMessage)
                    .font(.callout)
                    .foregroundStyle(HoneyPalette.textSecondary)
            }

            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Store Profile") { storeProfile() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!isValid)
            }
        }
        .padding(24)
        .frame(minWidth: 420)
    }

    private var isValid: Bool {
        !profileName.trimmingCharacters(in: .whitespaces).isEmpty &&
        (mode == .appleID
            ? !appleId.isEmpty && !teamId.isEmpty && !password.isEmpty
            : !keyId.isEmpty && !issuer.isEmpty && keyURL != nil)
    }

    private func sheetField(_ label: String,
                            text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.callout)
                .foregroundStyle(HoneyPalette.textSecondary)
            TextField(label, text: text)
                .textFieldStyle(.roundedBorder)
        }
    }

    private func pickKeyFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.init(filenameExtension: "p8") ?? .data]
        if panel.runModal() == .OK {
            keyURL = panel.url
        }
    }

    private func storeProfile() {
        let name = profileName.trimmingCharacters(in: .whitespaces)
        let stored: ProcessResult?
        switch mode {
        case .appleID:
            stored = model.storeAppleIDProfile(profile: name,
                                               appleId: appleId,
                                               team: teamId,
                                               password: password)
        case .apiKey:
            guard let keyURL else { return }
            stored = model.storeAPIKeyProfile(profile: name,
                                              keyId: keyId,
                                              issuer: issuer,
                                              keyURL: keyURL)
        }
        if let stored {
            resultMessage = "Profile stored: \(stored.outputText)"
            dismiss()
        } else {
            resultMessage = "store-credentials failed. Check the fields and try again."
        }
    }
}