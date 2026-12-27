import SwiftUI
import PackageKit

/// Requirements & Checks pane (honeypkg-window-plan.md §5.5, inspo5):
/// system & architecture constraints derived from the distribution, any
/// pre-flight check predicates it carries, and a read-only preview of the
/// distribution XML those checks compile to. Editor controls ("+ Add Check
/// Rule", pickers) arrive with WP3.
struct RequirementsPane: View {
    @Bindable var model: PkgDocumentModel

    private var distribution: PkgDistribution? { model.document?.distribution }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                constraintsCard

                if let distribution {
                    predicatesCard(distribution)
                    xmlPreviewCard(distribution)
                } else if model.isEditable, model.isDistributionProject,
                          let distribution = model.projectDistribution {
                    predicatesCard(distribution)
                    xmlPreviewCard(distribution)
                } else if model.isEditable {
                    Text("Flat project: requirements live on the component. Minimum macOS is set above.")
                        .font(.callout)
                        .foregroundStyle(HoneyPalette.textSecondary)
                } else {
                    noDistributionState
                }
            }
            .padding(24)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: System & architecture constraints

    private var constraintsCard: some View {
        ZimSection("System & Architecture Constraints") {
            if model.isEditable, let schema = model.schema {
                projectRequirementFields(schema)
            } else {
                ZimFieldRow("Distribution Spec Version",
                            value: specVersionLabel,
                            showsDivider: true)
            }

            architectureRow

            ZimFieldRow("Pre-flight Checks",
                        value: checkSummary,
                        showsDivider: false)
        }
    }

    /// Editable requirement fields for a project: minimum macOS and
    /// the `hostArchitectures` gate (§8.1 — templates depend only on
    /// `system.environment.architecture`).
    @ViewBuilder
    private func projectRequirementFields(_ schema: HoneySchema) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Minimum macOS")
                    .foregroundStyle(HoneyPalette.textSecondary)
                Spacer(minLength: 12)
                TextField("", text: Binding(
                    get: { schema.minOSVersion ?? "" },
                    set: { value in
                        model.updateSchema { $0.setMinOSVersion(
                            value.isEmpty ? nil : value) }
                    }))
                    .font(.system(.callout, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 160)
            }
            .padding(.vertical, 7)
            Divider().opacity(0.5)
        }
    }

    /// Supported-architecture filter chips reflecting the distribution's
    /// `hostArchitectures` (read-only in explore).
    private var architectureRow: some View {
        let archs = distribution?.hostArchitectures ?? []
        return VStack(alignment: .leading, spacing: 8) {
            Text("Supported Architectures")
                .foregroundStyle(HoneyPalette.textSecondary)
            HStack(spacing: 6) {
                archChip("Apple Silicon (arm64)", key: "arm64", archs: archs)
                archChip("Intel (x86_64)", key: "x86_64", archs: archs)
                archChip("Universal", key: "universal", archs: archs)
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
            Divider().opacity(0.5)
        }
    }

    private func archChip(_ title: String, key: String, archs: [String]) -> some View {
        let matches = archs.contains { $0.lowercased().contains(key) }
        return ZimChip(title: title, selected: matches) {
            guard model.isEditable, model.isDistributionProject else { return }
            var next = model.schema?.hostArchitectures ?? []
            if matches {
                next.removeAll { $0.lowercased().contains(key) }
            } else {
                next.append(key)
            }
            model.updateSchema { $0.setHostArchitectures(next) }
        }
    }

    private var specVersionLabel: String {
        guard let version = distribution?.minSpecVersion, !version.isEmpty else {
            return "Not declared"
        }
        return "Spec v\(version)"
    }

    private var checkSummary: String {
        guard let distribution else { return "Not declared" }
        var parts: [String] = []
        if distribution.hasInstallationCheck { parts.append("installation-check") }
        if distribution.hasVolumeCheck { parts.append("volume-check") }
        return parts.isEmpty ? "None declared" : parts.joined(separator: " • ")
    }

    // MARK: Pre-flight predicates

    /// Read-only rendering of the check elements this package declares;
    /// the card hides entirely when there are none (plan §5.5).
    @ViewBuilder
    private func predicatesCard(_ distribution: PkgDistribution) -> some View {
        if distribution.hasInstallationCheck || distribution.hasVolumeCheck {
            ZimSection("Custom Pre-flight Predicates") {
                VStack(spacing: 8) {
                    if distribution.hasInstallationCheck {
                        predicateRow(badge: "INSTALLATION-CHECK",
                                     badgeColor: HoneyPalette.alert,
                                     description: "Runs a script on the target volume before installation proceeds.")
                    }
                    if distribution.hasVolumeCheck {
                        predicateRow(badge: "VOLUME-CHECK",
                                     badgeColor: HoneyPalette.success,
                                     description: "Validates the selected destination volume before installation.")
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }

    private func predicateRow(badge: String, badgeColor: Color,
                              description: String) -> some View {
        HStack(spacing: 10) {
            Text(badge)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(badgeColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(badgeColor.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(badgeColor.opacity(0.35), lineWidth: 1)
                }
            Text(description)
                .font(.callout)
                .foregroundStyle(HoneyPalette.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(HoneyPalette.wellFill,
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    // MARK: Generated XML preview

    private func xmlPreviewCard(_ distribution: PkgDistribution) -> some View {
        ZimSection("Generated distribution.xml Preview (Read-Only)") {
            ScrollView {
                Text(distribution.rawText)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(maxHeight: 320)
            .zimWell()
            .padding(.vertical, 8)
        }
    }

    // MARK: Fallback state

    private var noDistributionState: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(model.destination.hue.color.opacity(0.16))
                Image(systemName: model.destination.systemImage)
                    .font(.system(size: 22))
                    .foregroundStyle(model.destination.hue.color)
            }
            .frame(width: 52, height: 52)
            Text("No Distribution Script")
                .font(.headline)
            Text("Requirements are declared in a product archive's Distribution script. This flat package declares none.")
                .font(.callout)
                .foregroundStyle(HoneyPalette.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}