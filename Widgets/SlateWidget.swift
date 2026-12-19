// NOTE: Standalone WidgetKit extension scaffold.
// Slate currently uses ad-hoc signing (`CODE_SIGN_IDENTITY: "-"` in project.yml).
// To activate this interactive macOS Desktop widget:
// 1. Add a Widget Extension target in Xcode with a paid/personal Apple Development team.
// 2. Enable an App Group (e.g. `group.com.cale.Slate`) on both Slate and the Widget target.
// 3. Point `WidgetSnapshotService.snapshotURL` to the shared App Group container URL.

import SwiftUI
import WidgetKit

struct SlateWidgetEntry: TimelineEntry {
    let date: Date
    let remainingCount: Int
    let totalCount: Int
    let titles: [String]
}

struct SlateWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> SlateWidgetEntry {
        SlateWidgetEntry(date: .now, remainingCount: 3, totalCount: 5, titles: ["Review Q2 proposal", "Reply to Sarah", "Ship release"])
    }

    func getSnapshot(in context: Context, completion: @escaping (SlateWidgetEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SlateWidgetEntry>) -> Void) {
        let entry = loadEntry()
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: .now) ?? .now.addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private func loadEntry() -> SlateWidgetEntry {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Slate/today-widget.json")
        guard let url, let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return SlateWidgetEntry(date: .now, remainingCount: 0, totalCount: 0, titles: [])
        }
        let remaining = json["remainingCount"] as? Int ?? 0
        let total = json["totalCount"] as? Int ?? 0
        let tasks = (json["tasks"] as? [[String: Any]]) ?? []
        let titles = tasks.compactMap { ($0["isCompleted"] as? Bool == true) ? nil : ($0["title"] as? String) }
        return SlateWidgetEntry(date: .now, remainingCount: remaining, totalCount: total, titles: Array(titles.prefix(5)))
    }
}

struct SlateWidgetView: View {
    let entry: SlateWidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Today")
                    .font(.headline)
                Spacer()
                Text("\(entry.remainingCount) left")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if entry.titles.isEmpty {
                Text("All caught up!")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(entry.titles, id: \.self) { title in
                    HStack(spacing: 6) {
                        Circle().strokeBorder(.secondary, lineWidth: 1.2).frame(width: 9, height: 9)
                        Text(title).font(.caption).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

@main
struct SlateWidget: Widget {
    let kind: String = "SlateTodayWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SlateWidgetProvider()) { entry in
            SlateWidgetView(entry: entry)
        }
        .configurationDisplayName("Slate Today")
        .description("Glance at your remaining Today tasks.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
