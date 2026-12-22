import SwiftUI
import PackageKit

/// Signing & Notarization pane (zimpkg-window-plan.md §5.6 — shell now,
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
        }
    }

    @ViewBuilder
    private var statusPill: some View {
        switch signature?.state {
        case .signed:
            ZimStatusPill(text: "Signed",
                          systemImage: "checkmark.seal.fill",
                          color: Color(red: 0.063, green: 0.725, blue: 0.506))
        case .unsigned:
            ZimStatusPill(text: "Unsigned",
                          systemImage: "exclamationmark.seal",
                          color: Color(red: 0.961, green: 0.620, blue: 0.043))
        default:
            ZimStatusPill(text: "Unknown",
                          systemImage: "questionmark.seal",
                          color: ZimPalette.textSecondary)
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
                                 value: "Not selected",
                                 placeholder: !model.isEditable)
                Divider().opacity(0.5)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Secure Timestamp")
                        .foregroundStyle(ZimPalette.textSecondary)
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
            if signature?.isSigned == true { return "Present in package" }
            return "None embedded"
        }
        return "Developer ID Installer"
    }

    /// A read-only field row (well-styled value) used while the editor's
    /// pickers are not yet wired up.
    private func disabledFieldRow(_ label: String, value: String,
                                  placeholder: Bool) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .foregroundStyle(ZimPalette.textSecondary)
            Spacer(minLength: 12)
            Text(value)
                .font(.callout)
                .foregroundStyle(placeholder
                                 ? ZimPalette.textSecondary
                                 : ZimPalette.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(ZimPalette.wellFill,
                            in: RoundedRectangle(cornerRadius: 7,
                                                 style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(ZimPalette.wellStroke, lineWidth: 1)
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
                        .foregroundStyle(ZimPalette.textSecondary)
                    Spacer(minLength: 12)
                    ZimStatusPill(text: stapleLabel,
                                  systemImage: "pin.slash",
                                  color: ZimPalette.textSecondary)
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
                .foregroundStyle(ZimPalette.textSecondary)
            Text("This is a read-only view of the package's signature. Clone the package to configure signing in an editable project.")
                .font(.callout)
                .foregroundStyle(ZimPalette.textSecondary)
            Spacer(minLength: 0)
        }
        .zimMicroLabelStyle()
    }
}