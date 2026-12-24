import SwiftUI
import PackageKit

/// Signing & Notarization pane (honeypkg-window-plan.md §5.6 — shell now,
/// behavior later). Explore mode shows a read-only summary of what the
/// package's signature says; the identity picker, notary profile, and
/// staple controls are wired into the layout now and enabled with the
/// signing work package.
struct SigningPane: View {
    @Bindable var model: PkgDocumentModel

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
                disabledFieldRow("Installer Identity",
                                 value: identityLabel,
                                 placeholder: !model.isEditable)
                Divider().opacity(0.5)
                disabledFieldRow("Team Identifier",
                                 value: identityTeamValue,
                                 placeholder: !model.isEditable)
                Divider().opacity(0.5)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Secure Timestamp")
                        .foregroundStyle(HoneyPalette.textSecondary)
                    Toggle("Secure Timestamp", isOn: .constant(true))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(true)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.vertical, 9)
            }
        }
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
                disabledFieldRow("Notary Profile",
                                 value: "None configured",
                                 placeholder: !model.isEditable)
                Divider().opacity(0.5)
                HStack(spacing: 12) {
                    Text("Staple State")
                        .foregroundStyle(HoneyPalette.textSecondary)
                    Spacer(minLength: 12)
                    ZimStatusPill(text: stapleLabel,
                                  systemImage: "pin.slash",
                                  color: HoneyPalette.textSecondary)
                }
                .padding(.vertical, 9)
            }
        }
    }

    private var stapleLabel: String {
        // Staple state is only meaningful once a signed build exists;
        // the check itself arrives with the signing work package.
        signature?.isSigned == true ? "Not verified" : "Not applicable"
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