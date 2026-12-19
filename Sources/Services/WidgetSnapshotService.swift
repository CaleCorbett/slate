import Foundation

/// Lightweight, Codable snapshot exported for a future WidgetKit extension (or external desktop widgets).
public struct WidgetTaskItem: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let isCompleted: Bool
    public let isInProgress: Bool
    public let isEvening: Bool
    public let waitingOn: String?
    public let tags: [String]
}

public struct WidgetSnapshotPayload: Codable, Equatable, Sendable {
    public let updatedAt: Date
    public let remainingCount: Int
    public let totalCount: Int
    public let tasks: [WidgetTaskItem]
}

@MainActor
public enum WidgetSnapshotService {
    public static var snapshotURL: URL {
        let slateDir = DataStore.dedicatedStoreURL.deletingLastPathComponent()
        return slateDir.appendingPathComponent("today-widget.json")
    }

    public static func makePayload(todayTasks: [TodoTask], maxItems: Int = 12) -> WidgetSnapshotPayload {
        let sorted = todayTasks.sorted { a, b in
            if (a.status == .completed) != (b.status == .completed) {
                return a.status != .completed
            }
            return a.orderIndex < b.orderIndex
        }
        let items = sorted.prefix(maxItems).map { task in
            WidgetTaskItem(
                id: task.id,
                title: task.title,
                isCompleted: task.status == .completed,
                isInProgress: task.status == .inProgress,
                isEvening: task.isEvening,
                waitingOn: task.waitingOn,
                tags: task.tags
            )
        }
        let remaining = todayTasks.filter { $0.status != .completed }.count
        return WidgetSnapshotPayload(
            updatedAt: Date(),
            remainingCount: remaining,
            totalCount: todayTasks.count,
            tasks: items
        )
    }

    public static func writeSnapshotIfPersistent(todayTasks: [TodoTask]) {
        guard ProcessInfo.processInfo.environment["SLATE_IN_MEMORY_STORE"] != "1" else { return }
        let payload = makePayload(todayTasks: todayTasks)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(payload) else { return }

        let url = snapshotURL
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            try data.write(to: url, options: .atomic)
            chmod(url.path, 0o600)
        } catch {
            NSLog("[Slate] WidgetSnapshotService write failed: %@", String(describing: error))
        }
    }
}
