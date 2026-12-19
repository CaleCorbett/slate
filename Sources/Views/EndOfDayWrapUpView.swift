import SwiftUI
import AppKit

public struct EndOfDayWrapUpView: View {
    @ObservedObject private var store = DataStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var copiedSummary = false
    @State private var aiSummaryText: String? = nil
    @State private var isGeneratingAISummary = false
    @State private var aiSummaryError: String? = nil

    public init() {}

    private var completedToday: [TodoTask] {
        let cal = Calendar.current
        let combined = store.todayTasks + store.archivedTasks
        var seen = Set<UUID>()
        return combined.filter { task in
            guard seen.insert(task.id).inserted else { return false }
            guard task.status == .completed else { return false }
            let doneDate = task.completionDate ?? task.lastTouchedDate ?? task.creationDate
            return cal.isDateInToday(doneDate)
        }
    }

    private var remainingToday: [TodoTask] {
        store.todayTasks.filter { $0.status != .completed }
    }

    private var tomorrowNineAM: Date {
        let cal = Calendar.current
        let base = cal.startOfDay(for: Date())
        let next = cal.date(byAdding: .day, value: 1, to: base) ?? Date().addingTimeInterval(86400)
        return cal.date(bySettingHour: 9, minute: 0, second: 0, of: next) ?? next
    }

    private func summaryText() -> String {
        let doneLines = completedToday.map { "- [x] \($0.title)" }
        let openLines = remainingToday.map { "- [ ] \($0.title)" }
        var sections: [String] = ["# Slate Daily Wrap-Up"]
        if !doneLines.isEmpty {
            sections.append("\n## Completed (\(doneLines.count))\n" + doneLines.joined(separator: "\n"))
        }
        if !openLines.isEmpty {
            sections.append("\n## Carrying Over (\(openLines.count))\n" + openLines.joined(separator: "\n"))
        }
        return sections.joined(separator: "\n")
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("End-of-Day Wrap-Up")
                        .font(.geist(.bold, size: 18))
                        .foregroundColor(SlateColors.primary)
                    Text("\(completedToday.count) completed · \(remainingToday.count) remaining in Today")
                        .font(.geist(.regular, size: 12))
                        .foregroundColor(SlateColors.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !completedToday.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Completed Today")
                                .font(.geist(.semiBold, size: 12))
                                .foregroundColor(SlateColors.secondary)
                            ForEach(completedToday) { task in
                                HStack(spacing: 8) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(.green)
                                        .font(.system(size: 12))
                                    Text(task.title)
                                        .font(.geist(.regular, size: 13))
                                        .foregroundColor(SlateColors.secondary)
                                        .strikethrough()
                                    Spacer()
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Remaining in Today")
                                .font(.geist(.semiBold, size: 12))
                                .foregroundColor(SlateColors.secondary)
                            Spacer()
                            if !remainingToday.isEmpty {
                                Button("Snooze All → Tomorrow") {
                                    let target = tomorrowNineAM
                                    for task in remainingToday {
                                        store.snoozeTask(task, until: target)
                                    }
                                    UndoToastManager.shared.showInfo("Snoozed remaining tasks to tomorrow 9 AM")
                                }
                                .font(.geist(.medium, size: 11))
                            }
                        }

                        if remainingToday.isEmpty {
                            Text("Today is completely clear. Nice work!")
                                .font(.geist(.medium, size: 13))
                                .foregroundColor(SlateColors.primary)
                                .padding(.vertical, 12)
                        } else {
                            ForEach(remainingToday) { task in
                                HStack(spacing: 8) {
                                    Text(task.title)
                                        .font(.geist(.medium, size: 13))
                                        .foregroundColor(SlateColors.primary)
                                        .lineLimit(1)
                                    Spacer()
                                    Button("Tomorrow") {
                                        store.snoozeTask(task, until: tomorrowNineAM)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    Button("Next") {
                                        store.moveTask(task, to: .next)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    Button("Done") {
                                        store.closeOrReopenTask(task)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(SlateColors.hair.opacity(0.6))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                    }
                }
            }

            if let aiSummaryText {
                VStack(alignment: .leading, spacing: 4) {
                    Text("AI Daily Narrative")
                        .font(.geist(.semiBold, size: 11.5))
                        .foregroundColor(SlateColors.secondary)
                    Text(aiSummaryText)
                        .font(.geist(.regular, size: 12.5))
                        .foregroundColor(SlateColors.primary)
                        .textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(SlateColors.hair.opacity(0.65))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            } else if let aiSummaryError {
                Text(aiSummaryError)
                    .font(.geist(.regular, size: 11))
                    .foregroundColor(.red)
            }

            Divider()

            HStack {
                Button {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(aiSummaryText ?? summaryText(), forType: .string)
                    copiedSummary = true
                } label: {
                    Label(copiedSummary ? "Copied Summary" : "Copy Daily Summary", systemImage: copiedSummary ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.bordered)

                Button {
                    isGeneratingAISummary = true
                    aiSummaryError = nil
                    copiedSummary = false
                    let doneTitles = completedToday.map(\.title)
                    let openTitles = remainingToday.map(\.title)
                    Task { @MainActor in
                        defer { isGeneratingAISummary = false }
                        do {
                            aiSummaryText = try await AIService.shared.generateDailySummary(completed: doneTitles, remaining: openTitles)
                        } catch {
                            aiSummaryError = error.localizedDescription
                        }
                    }
                } label: {
                    Label(isGeneratingAISummary ? "Writing…" : "AI Summary", systemImage: "sparkles")
                }
                .buttonStyle(.bordered)
                .disabled(isGeneratingAISummary)

                Spacer()

                if !completedToday.isEmpty {
                    Button("Archive Completed") {
                        store.clearCompleted(in: .today)
                    }
                    .buttonStyle(.bordered)
                }

                Button("Finish Wrap-Up") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 520, height: 440)
        .background(SlateColors.bg)
    }
}
