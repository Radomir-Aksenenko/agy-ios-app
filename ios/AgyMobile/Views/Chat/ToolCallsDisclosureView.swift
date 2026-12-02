import SwiftUI

struct ToolCallsDisclosureView: View {
    let toolCalls: [ToolCallRecord]
    @State private var expanded = false

    private var activeCount: Int {
        toolCalls.filter(\.isRunning).count
    }

    private var summaryLabel: String {
        if activeCount > 0, let running = toolCalls.last(where: \.isRunning) {
            if let s = running.summary, !s.isEmpty {
                return "Working · \(running.name): \(s)"
            }
            return "Working · Running \(running.name)..."
        }
        let orderedUnique = toolCalls.reduce(into: [String]()) { acc, item in
            if !acc.contains(item.name) { acc.append(item.name) }
        }
        let names = orderedUnique.prefix(3).joined(separator: ", ")
        let countStr = toolCalls.count == 1 ? "1 tool" : "\(toolCalls.count) tools"
        return names.isEmpty ? countStr : "\(countStr) · \(names)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.snappy(duration: 0.22)) {
                    expanded.toggle()
                }
                AgyTheme.hapticLight()
            } label: {
                HStack(spacing: 8) {
                    if activeCount > 0 {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "wrench.and.screwdriver.fill")
                            .font(.caption2)
                            .foregroundStyle(AgyTheme.accent)
                    }
                    Text(summaryLabel)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(AgyTheme.bgSecondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(AgyTheme.border, lineWidth: 0.6)
                )
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(toolCalls) { call in
                        ToolCallRowView(call: call)
                    }
                }
                .padding(.leading, 4)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

private struct ToolCallRowView: View {
    let call: ToolCallRecord
    @State private var showDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    showDetails.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    statusIcon
                    Text(call.name)
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(.primary)
                    if let summary = call.summary, !summary.isEmpty {
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: showDetails ? "chevron.up" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)

            if showDetails {
                if let args = call.argsJSON, !args.isEmpty {
                    Text(args)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AgyTheme.codeBackground, in: RoundedRectangle(cornerRadius: 8))
                }
                if let output = call.output, !output.isEmpty {
                    Text(output)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.primary.opacity(0.85))
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AgyTheme.codeBackground, in: RoundedRectangle(cornerRadius: 8))
                }
                if let err = call.error, !err.isEmpty {
                    Text(err)
                        .font(.caption.monospaced())
                        .foregroundStyle(AgyTheme.danger)
                }
            }
        }
        .padding(9)
        .background(AgyTheme.bgSecondary.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private var statusIcon: some View {
        if call.isRunning {
            ProgressView().controlSize(.mini)
        } else if call.isError {
            Image(systemName: "xmark.circle.fill")
                .font(.caption)
                .foregroundStyle(AgyTheme.danger)
        } else {
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(AgyTheme.success)
        }
    }
}
