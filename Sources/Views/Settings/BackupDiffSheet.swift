import SwiftUI

public struct IdentifiedBackupDiff: Identifiable {
    public let id: String
    public let diff: BackupDiff
    public init(diff: BackupDiff) {
        self.id = diff.backupURL.path
        self.diff = diff
    }
}

public struct BackupDiffSheet: View {
    public let diff: BackupDiff
    @Environment(\.dismiss) private var dismiss

    @State private var selectedIDs: Set<UUID> = []
    @State private var errorMessage: String? = nil

    public init(diff: BackupDiff) {
        self.diff = diff
        _selectedIDs = State(initialValue: Set(diff.missingInLive.map(\.id)))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Compare & Selective Restore")
                        .font(.geist(.bold, size: 17))
                        .foregroundColor(SlateColors.primary)
                    Text("\(diff.missingInLive.count) missing · \(diff.modified.count) modified · \(diff.onlyInLiveCount) newer in live store")
                        .font(.geist(.regular, size: 12))
                        .foregroundColor(SlateColors.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            Divider()

            if diff.allRestorable.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "checkmark.seal")
                        .font(.system(size: 24))
                        .foregroundColor(.green)
                    Text("Snapshot matches your current tasks.")
                        .font(.geist(.medium, size: 13))
                        .foregroundColor(SlateColors.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack {
                    Button("Select Missing") {
                        selectedIDs = Set(diff.missingInLive.map(\.id))
                    }
                    .controlSize(.small)
                    Button("Select All") {
                        selectedIDs = Set(diff.allRestorable.map(\.id))
                    }
                    .controlSize(.small)
                    Button("Clear") {
                        selectedIDs.removeAll()
                    }
                    .controlSize(.small)
                    Spacer()
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(diff.allRestorable) { entry in
                            let isSelected = selectedIDs.contains(entry.id)
                            HStack(spacing: 10) {
                                Toggle("", isOn: Binding(
                                    get: { isSelected },
                                    set: { newValue in
                                        if newValue { selectedIDs.insert(entry.id) }
                                        else { selectedIDs.remove(entry.id) }
                                    }
                                ))
                                .toggleStyle(.checkbox)
                                .labelsHidden()

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.snapshot.title)
                                        .font(.geist(.medium, size: 13))
                                        .foregroundColor(SlateColors.primary)
                                        .lineLimit(1)
                                    Text(entry.kind == .missingInLive ? "Missing from live store (in \(entry.snapshot.rawList))" : "Modified (live: \"\(entry.liveTitle ?? "")\")")
                                        .font(.geist(.regular, size: 11))
                                        .foregroundColor(entry.kind == .missingInLive ? .orange : SlateColors.secondary)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(SlateColors.hair.opacity(0.5))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.geist(.regular, size: 11))
                    .foregroundColor(.red)
            }

            Divider()

            HStack {
                Text("An automatic pre-restore backup is created before applying.")
                    .font(.geist(.regular, size: 11))
                    .foregroundColor(SlateColors.secondary)
                Spacer()
                Button("Restore Selected (\(selectedIDs.count))") {
                    do {
                        _ = try BackupService.shared.restoreSelectedTasks(ids: selectedIDs, from: diff.backupURL)
                        dismiss()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedIDs.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 540, height: 420)
        .background(SlateColors.bg)
    }
}
