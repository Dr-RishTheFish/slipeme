import AppKit
import SwiftUI

struct TrashQueueSheet: View {
    @Bindable var viewModel: DeckViewModel
    @Environment(\.dismiss) private var dismiss

    private let destructiveCoral = Color(red: 0.88, green: 0.27, blue: 0.25)

    var body: some View {
        VStack(spacing: 0) {
            header

            Divider()

            if viewModel.stagedForTrash.isEmpty {
                emptyState
            } else {
                queueList
            }

            if let errorMessage = viewModel.lastError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(destructiveCoral)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(destructiveCoral.opacity(0.08))
            }

            Divider()

            footer
        }
        .frame(width: 520, height: 470)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Trash Queue")
                    .font(.headline)

                Text(reclaimSummaryText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer()

            Button("Done") {
                dismiss()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "trash")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text("No files staged for Trash")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text("Swipe left on files in the deck to queue them here before removing.")
                .font(.subheadline)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private var queueList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(viewModel.stagedForTrash) { item in
                    HStack(spacing: 12) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 28, height: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                                .font(.body.weight(.medium))
                                .lineLimit(1)
                                .truncationMode(.middle)

                            Text("\(item.formattedSize) · \(item.formattedAge)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 12)

                        Button("Restore") {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                viewModel.restoreFromQueue(item)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(viewModel.isCommittingTrash)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)

                    Rectangle()
                        .fill(Color.primary.opacity(0.06))
                        .frame(height: 1)
                        .padding(.leading, 60)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Button("Keep Reviewing") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            .disabled(viewModel.isCommittingTrash)

            Spacer()

            if viewModel.isCommittingTrash {
                ProgressView()
                    .controlSize(.small)
            }

            Button(role: .destructive) {
                viewModel.commitTrash()
            } label: {
                Text(commitButtonTitle)
                    .fontWeight(.medium)
            }
            .buttonStyle(.borderedProminent)
            .tint(destructiveCoral)
            .disabled(viewModel.stagedForTrash.isEmpty || viewModel.isCommittingTrash)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var reclaimSummaryText: String {
        let count = viewModel.stagedForTrash.count
        let noun = count == 1 ? "item" : "items"
        if count == 0 {
            return "Queue is empty"
        }
        return "\(count) \(noun) · \(viewModel.formattedReclaimedSize) to reclaim"
    }

    private var commitButtonTitle: String {
        let count = viewModel.stagedForTrash.count
        if count == 1 {
            return "Move 1 Item to Trash"
        }
        return "Move \(count) Items to Trash"
    }
}
