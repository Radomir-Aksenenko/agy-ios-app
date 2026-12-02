import SwiftUI

struct QuotaSectionContent: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        if let quota = appState.quotaResponse, !quota.quotas.isEmpty {
            ForEach(quota.quotas) { entry in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.group)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(entry.limitName)
                                .font(.subheadline.weight(.semibold))
                        }
                        Spacer()
                        Text("\(entry.remainingPercent)%")
                            .font(.headline.monospacedDigit().weight(.bold))
                            .foregroundStyle(colorForPercent(entry.remainingPercent))
                    }

                    ProgressView(value: Double(max(0, min(100, entry.remainingPercent))), total: 100)
                        .tint(colorForPercent(entry.remainingPercent))

                    if !entry.formattedReset.isEmpty {
                        Text(entry.formattedReset)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 3)
            }
        } else if appState.isLoadingQuota {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Checking model quotas...")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } else {
            Button {
                Task { await appState.refreshQuota(force: true) }
            } label: {
                Label("Load Model Quotas & Limits", systemImage: "gauge.with.dots.needle.67percent")
            }
        }
    }

    private func colorForPercent(_ pct: Int) -> Color {
        if pct >= 50 { return AgyTheme.success }
        if pct >= 20 { return AgyTheme.warning }
        return AgyTheme.danger
    }
}
