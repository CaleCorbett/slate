import Foundation
import SwiftData
import AppKit
import Combine

// MARK: - Codable Full-Fidelity Snapshot Models

public struct TaskSnapshot: Codable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let rawList: String
    public let rawStatus: Int
    public let notes: String?
    public let reminderDate: Date?
    public let creationDate: Date
    public let completionDate: Date?
    public let orderIndex: Int
    public let isArchived: Bool
    public let recurrenceRule: String?
    public let isEvening: Bool
    public let checklistJSON: String?
    public let lastTouchedDate: Date?
    public let focusSecondsLogged: Int
    public let deletedDate: Date?
    public let notionPageID: String?
    public let notionLastEditedTime: Date?
    public let snoozedUntil: Date?
    public let waitingOn: String?
    public let tagsRaw: String?
    
    public init(from task: TodoTask) {
        self.id = task.id
        self.title = task.title
        self.rawList = task.rawList
        self.rawStatus = task.rawStatus
        self.notes = task.notes
        self.reminderDate = task.reminderDate
        self.creationDate = task.creationDate
        self.completionDate = task.completionDate
        self.orderIndex = task.orderIndex
        self.isArchived = task.isArchived
        self.recurrenceRule = task.recurrenceRule
        self.isEvening = task.isEvening
        self.checklistJSON = task.checklistJSON
        self.lastTouchedDate = task.lastTouchedDate
        self.focusSecondsLogged = task.focusSecondsLogged
        self.deletedDate = task.deletedDate
        self.notionPageID = task.notionPageID
        self.notionLastEditedTime = task.notionLastEditedTime
        self.snoozedUntil = task.snoozedUntil
        self.waitingOn = task.waitingOn
        self.tagsRaw = task.tagsRaw
    }
    
    public func toTodoTask() -> TodoTask {
        let task = TodoTask(
            id: id,
            title: title,
            list: TaskListType(rawValue: rawList) ?? .today,
            status: TaskStatus(rawValue: rawStatus) ?? .incomplete,
            notes: notes,
            reminderDate: reminderDate,
            creationDate: creationDate,
            completionDate: completionDate,
            orderIndex: orderIndex,
            isArchived: isArchived,
            recurrenceRule: recurrenceRule,
            isEvening: isEvening,
            checklistJSON: checklistJSON,
            lastTouchedDate: lastTouchedDate ?? creationDate,
            focusSecondsLogged: focusSecondsLogged,
            deletedDate: deletedDate,
            notionPageID: notionPageID,
            notionLastEditedTime: notionLastEditedTime,
            snoozedUntil: snoozedUntil,
            waitingOn: waitingOn,
            tagsRaw: tagsRaw
        )
        // Preserve exact completionDate even if status setter touched it
        task.completionDate = completionDate
        return task
    }
}

public struct SlateBackupSnapshot: Codable, Sendable {
    public let schemaVersion: Int
    public let createdAt: Date
    public let tasks: [TaskSnapshot]
    
    public init(schemaVersion: Int = 1, createdAt: Date = Date(), tasks: [TaskSnapshot]) {
        self.schemaVersion = schemaVersion
        self.createdAt = createdAt
        self.tasks = tasks
    }
}

public struct BackupRecord: Identifiable, Equatable, Sendable {
    public let id: String
    public let url: URL
    public let createdAt: Date
    public let taskCount: Int
    public let activeCount: Int
    public let archivedCount: Int
    public let fileSizeBytes: Int64
    public let isPreRestoreSafety: Bool
    
    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }
}

public enum BackupRestoreMode: Sendable {
    case mergeMissing
    case replaceAll
}

public struct BackupRestoreResult: Equatable, Sendable {
    public let restoredCount: Int
    public let skippedCount: Int
    public let removedCount: Int
    public let safetyBackupURL: URL?
}

public struct BackupDiffEntry: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case missingInLive = "Deleted / Missing"
        case changed = "Modified"
    }
    public let id: UUID
    public let kind: Kind
    public let snapshot: TaskSnapshot
    public let liveTitle: String?
    public let liveStatus: Int?
}

public struct BackupDiff: Equatable, Sendable {
    public let backupURL: URL
    public let missingInLive: [BackupDiffEntry]
    public let modified: [BackupDiffEntry]
    public let onlyInLiveCount: Int
    public var allRestorable: [BackupDiffEntry] { missingInLive + modified }
}

public enum BackupError: LocalizedError {
    case unreadableFile
    case unsupportedFormat
    case emptyDatabase
    case writeFailed(String)
    
    public var errorDescription: String? {
        switch self {
        case .unreadableFile:
            return "Could not read the selected backup file."
        case .unsupportedFormat:
            return "The selected file is not a valid Slate JSON backup."
        case .emptyDatabase:
            return "Skipped automatic backup because there are no action items to save."
        case .writeFailed(let detail):
            return "Failed to save backup: \(detail)"
        }
    }
}

// MARK: - Periodic Local Backup & Restore Service

@MainActor
public final class BackupService: ObservableObject {
    public static let shared = BackupService()
    
    @Published public private(set) var backups: [BackupRecord] = []
    @Published public private(set) var lastBackupDate: Date? = nil
    @Published public private(set) var lastErrorMessage: String? = nil
    
    private static let autoPrefix = "slate-backup-"
    private static let preRestorePrefix = "slate-pre-restore-"
    private static let maxPreRestoreSnapshots = 10
    private static let checkIntervalSeconds: TimeInterval = 900 // check every 15 minutes
    private static let maxBackupFileBytes: Int = 50_000_000 // 50 MB guard
    
    private var timer: Timer?
    private let fileDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd-HHmmss-SSS"
        return df
    }()
    
    public static var defaultBackupDirectory: URL {
        let slateDir = DataStore.dedicatedStoreURL.deletingLastPathComponent()
        return slateDir.appendingPathComponent("Backups", isDirectory: true)
    }
    
    private init() {}
    
    // MARK: - Lifecycle & Periodic Scheduling
    
    public func startPeriodicBackups() {
        guard timer == nil else { return }
        refreshBackupsList()
        performBackupIfDue()
        
        timer = Timer.scheduledTimer(withTimeInterval: Self.checkIntervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.performBackupIfDue()
            }
        }
    }
    
    public func stopPeriodicBackups() {
        timer?.invalidate()
        timer = nil
    }
    
    @discardableResult
    public func performBackupIfDue(in directory: URL? = nil, store: DataStore? = nil) -> URL? {
        guard AppSettings.shared.autoBackupEnabled else { return nil }
        let targetDir = directory ?? Self.defaultBackupDirectory
        let targetStore = store ?? DataStore.shared
        
        // Never rotate away good backups with an empty database snapshot
        guard !fetchAllTasks(from: targetStore).isEmpty else { return nil }
        
        let records = listBackups(in: targetDir).filter { !$0.isPreRestoreSafety }
        let intervalSeconds = TimeInterval(max(1, AppSettings.shared.autoBackupIntervalHours) * 3600)
        
        if let newest = records.first, Date().timeIntervalSince(newest.createdAt) < intervalSeconds {
            return nil
        }
        
        return try? createBackup(
            in: targetDir,
            store: targetStore,
            prefix: Self.autoPrefix,
            allowEmpty: false,
            prune: true
        )
    }
    
    // MARK: - Backup Creation & Listing
    
    @discardableResult
    public func createBackup(
        in directory: URL? = nil,
        store: DataStore? = nil,
        prefix: String? = nil,
        allowEmpty: Bool = true,
        prune: Bool = true
    ) throws -> URL {
        let targetDir = directory ?? Self.defaultBackupDirectory
        let targetStore = store ?? DataStore.shared
        let filePrefix = prefix ?? Self.autoPrefix
        
        let allTasks = fetchAllTasks(from: targetStore)
        if !allowEmpty && allTasks.isEmpty {
            throw BackupError.emptyDatabase
        }
        
        let fm = FileManager.default
        do {
            try fm.createDirectory(
                at: targetDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            _ = chmod(targetDir.path, 0o700)
        } catch {
            let msg = error.localizedDescription
            lastErrorMessage = msg
            throw BackupError.writeFailed(msg)
        }
        
        let now = Date()
        let snapshot = SlateBackupSnapshot(
            schemaVersion: 1,
            createdAt: now,
            tasks: allTasks.map { TaskSnapshot(from: $0) }
        )
        
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        
        let data: Data
        do {
            data = try encoder.encode(snapshot)
        } catch {
            let msg = error.localizedDescription
            lastErrorMessage = msg
            throw BackupError.writeFailed(msg)
        }
        
        let filename = "\(filePrefix)\(fileDateFormatter.string(from: now)).json"
        let fileURL = targetDir.appendingPathComponent(filename)
        
        do {
            try data.write(to: fileURL, options: .atomic)
            _ = chmod(fileURL.path, 0o600)
        } catch {
            let msg = error.localizedDescription
            lastErrorMessage = msg
            throw BackupError.writeFailed(msg)
        }
        
        if prune {
            pruneBackups(in: targetDir, retentionCount: max(1, AppSettings.shared.autoBackupRetentionCount))
        }
        
        lastErrorMessage = nil
        if directory == nil {
            refreshBackupsList()
        }
        return fileURL
    }
    
    public func refreshBackupsList() {
        let records = listBackups(in: Self.defaultBackupDirectory)
        self.backups = records
        self.lastBackupDate = records.first(where: { !$0.isPreRestoreSafety })?.createdAt ?? records.first?.createdAt
    }
    
    public func listBackups(in directory: URL? = nil) -> [BackupRecord] {
        let targetDir = directory ?? Self.defaultBackupDirectory
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: targetDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        
        var records: [BackupRecord] = []
        for url in urls where url.pathExtension.lowercased() == "json" {
            let name = url.lastPathComponent
            let isSafety = name.hasPrefix(Self.preRestorePrefix)
            guard isSafety || name.hasPrefix(Self.autoPrefix) else { continue }
            guard let snapshot = try? loadSnapshot(from: url) else { continue }
            let attrs = try? url.resourceValues(forKeys: [.fileSizeKey])
            let size = Int64(attrs?.fileSize ?? 0)
            let active = snapshot.tasks.filter { !$0.isArchived && $0.deletedDate == nil }.count
            let archived = snapshot.tasks.filter { $0.isArchived && $0.deletedDate == nil }.count
            records.append(BackupRecord(
                id: name,
                url: url,
                createdAt: snapshot.createdAt,
                taskCount: snapshot.tasks.count,
                activeCount: active,
                archivedCount: archived,
                fileSizeBytes: size,
                isPreRestoreSafety: isSafety
            ))
        }
        return records.sorted { $0.createdAt > $1.createdAt }
    }
    
    public func pruneBackups(in directory: URL, retentionCount: Int) {
        let fm = FileManager.default
        let all = listBackups(in: directory)
        let autoRecords = all.filter { !$0.isPreRestoreSafety }
        let safetyRecords = all.filter { $0.isPreRestoreSafety }
        
        if autoRecords.count > retentionCount {
            for old in autoRecords.dropFirst(retentionCount) {
                try? fm.removeItem(at: old.url)
            }
        }
        if safetyRecords.count > Self.maxPreRestoreSnapshots {
            for old in safetyRecords.dropFirst(Self.maxPreRestoreSnapshots) {
                try? fm.removeItem(at: old.url)
            }
        }
    }
    
    // MARK: - Snapshot Loading & Restore
    
    public func loadSnapshot(from url: URL) throws -> SlateBackupSnapshot {
        let attrs = try? url.resourceValues(forKeys: [.fileSizeKey])
        if let size = attrs?.fileSize, size > Self.maxBackupFileBytes {
            throw BackupError.unsupportedFormat
        }
        guard let data = try? Data(contentsOf: url) else {
            throw BackupError.unreadableFile
        }
        
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let snapshot = try? decoder.decode(SlateBackupSnapshot.self, from: data) {
            return snapshot
        }
        
        // Backward compatibility with ExportService.generateJSONBackup() array format
        if let rawArray = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            let iso = ISO8601DateFormatter()
            var snapshots: [TaskSnapshot] = []
            for dict in rawArray {
                guard let title = dict["title"] as? String, !title.isEmpty else { continue }
                let id = (dict["id"] as? String).flatMap(UUID.init(uuidString:)) ?? UUID()
                let list = (dict["list"] as? String) ?? TaskListType.today.rawValue
                let status = (dict["status"] as? Int) ?? TaskStatus.incomplete.rawValue
                let isEvening = (dict["isEvening"] as? Bool) ?? false
                let isArchived = (dict["isArchived"] as? Bool) ?? false
                let focusSeconds = (dict["focusSecondsLogged"] as? Int) ?? 0
                let creationDate = (dict["creationDate"] as? String).flatMap(iso.date(from:)) ?? Date()
                let reminderDate = (dict["reminderDate"] as? String).flatMap(iso.date(from:))
                let notes = dict["notes"] as? String
                let recurrenceRule = dict["recurrenceRule"] as? String
                var checklistJSON: String? = nil
                if let rawChecklist = dict["checklist"] as? [[String: Any]] {
                    let items = rawChecklist.compactMap { entry -> ChecklistItem? in
                        guard let itemTitle = entry["title"] as? String, !itemTitle.isEmpty else { return nil }
                        let done = (entry["isCompleted"] as? Bool) ?? false
                        return ChecklistItem(title: itemTitle, isCompleted: done)
                    }
                    if !items.isEmpty,
                       let encoded = try? JSONEncoder().encode(items),
                       let str = String(data: encoded, encoding: .utf8) {
                        checklistJSON = str
                    }
                }
                snapshots.append(TaskSnapshot(from: TodoTask(
                    id: id,
                    title: title,
                    list: TaskListType(rawValue: list) ?? .today,
                    status: TaskStatus(rawValue: status) ?? .incomplete,
                    notes: notes,
                    reminderDate: reminderDate,
                    creationDate: creationDate,
                    orderIndex: snapshots.count,
                    isArchived: isArchived,
                    recurrenceRule: recurrenceRule,
                    isEvening: isEvening,
                    checklistJSON: checklistJSON,
                    lastTouchedDate: creationDate,
                    focusSecondsLogged: focusSeconds
                )))
            }
            return SlateBackupSnapshot(schemaVersion: 0, createdAt: Date(), tasks: snapshots)
        }
        
        throw BackupError.unsupportedFormat
    }
    
    @discardableResult
    public func restore(
        from url: URL,
        mode: BackupRestoreMode = .mergeMissing,
        backupDirectory: URL? = nil,
        store: DataStore? = nil
    ) throws -> BackupRestoreResult {
        let targetStore = store ?? DataStore.shared
        let targetDir = backupDirectory ?? Self.defaultBackupDirectory
        let snapshot = try loadSnapshot(from: url)
        
        // Save a safety snapshot of the current database before mutating anything
        var safetyURL: URL? = nil
        let existingTasks = fetchAllTasks(from: targetStore)
        if !existingTasks.isEmpty {
            safetyURL = try? createBackup(
                in: targetDir,
                store: targetStore,
                prefix: Self.preRestorePrefix,
                allowEmpty: false,
                prune: true
            )
        }
        
        var restoredCount = 0
        var skippedCount = 0
        var removedCount = 0
        
        switch mode {
        case .mergeMissing:
            let existingIDs = Set(existingTasks.map(\.id))
            for taskSnap in snapshot.tasks {
                if existingIDs.contains(taskSnap.id) {
                    skippedCount += 1
                    continue
                }
                let task = taskSnap.toTodoTask()
                targetStore.context.insert(task)
                if !task.isArchived && task.deletedDate == nil && task.status != .completed && task.reminderDate != nil {
                    ReminderService.shared.scheduleReminder(for: task)
                }
                restoredCount += 1
            }
            
        case .replaceAll:
            ReminderService.shared.cancelReminders(for: existingTasks)
            for existing in existingTasks {
                targetStore.context.delete(existing)
                removedCount += 1
            }
            for taskSnap in snapshot.tasks {
                let task = taskSnap.toTodoTask()
                targetStore.context.insert(task)
                if !task.isArchived && task.deletedDate == nil && task.status != .completed && task.reminderDate != nil {
                    ReminderService.shared.scheduleReminder(for: task)
                }
                restoredCount += 1
            }
        }
        
        targetStore.saveContext()
        targetStore.reloadAll()
        if backupDirectory == nil {
            refreshBackupsList()
        }
        
        SoundManager.shared.play(.notification)
        if mode == .mergeMissing {
            UndoToastManager.shared.showInfo("Restored \(restoredCount) missing to-do\(restoredCount == 1 ? "" : "s") from backup")
        } else {
            UndoToastManager.shared.showInfo("Restored \(restoredCount) to-do\(restoredCount == 1 ? "" : "s") (replaced previous state)")
        }
        
        return BackupRestoreResult(
            restoredCount: restoredCount,
            skippedCount: skippedCount,
            removedCount: removedCount,
            safetyBackupURL: safetyURL
        )
    }

    // MARK: - Diff & Selective Restore

    public func computeDiff(from url: URL, store: DataStore? = nil) throws -> BackupDiff {
        let targetStore = store ?? DataStore.shared
        let snapshot = try loadSnapshot(from: url)
        let liveTasks = fetchAllTasks(from: targetStore)
        let liveByID = Dictionary(uniqueKeysWithValues: liveTasks.map { ($0.id, $0) })
        let snapIDs = Set(snapshot.tasks.map(\.id))

        var missing: [BackupDiffEntry] = []
        var modified: [BackupDiffEntry] = []

        for snap in snapshot.tasks {
            guard let live = liveByID[snap.id] else {
                missing.append(BackupDiffEntry(id: snap.id, kind: .missingInLive, snapshot: snap, liveTitle: nil, liveStatus: nil))
                continue
            }
            let diffFound = (live.title != snap.title)
                || (live.rawStatus != snap.rawStatus)
                || (live.rawList != snap.rawList)
                || (live.notes != snap.notes)
                || (live.isArchived != snap.isArchived)
            if diffFound {
                modified.append(BackupDiffEntry(id: snap.id, kind: .changed, snapshot: snap, liveTitle: live.title, liveStatus: live.rawStatus))
            }
        }

        let onlyInLive = liveTasks.filter { !snapIDs.contains($0.id) }.count
        return BackupDiff(backupURL: url, missingInLive: missing, modified: modified, onlyInLiveCount: onlyInLive)
    }

    @discardableResult
    public func restoreSelectedTasks(
        ids: Set<UUID>,
        from url: URL,
        store: DataStore? = nil,
        backupDirectory: URL? = nil
    ) throws -> BackupRestoreResult {
        guard !ids.isEmpty else {
            return BackupRestoreResult(restoredCount: 0, skippedCount: 0, removedCount: 0, safetyBackupURL: nil)
        }
        let targetStore = store ?? DataStore.shared
        let targetDir = backupDirectory ?? Self.defaultBackupDirectory
        let snapshot = try loadSnapshot(from: url)
        let existingTasks = fetchAllTasks(from: targetStore)
        let existingByID = Dictionary(uniqueKeysWithValues: existingTasks.map { ($0.id, $0) })

        var safetyURL: URL? = nil
        if !existingTasks.isEmpty {
            safetyURL = try? createBackup(in: targetDir, store: targetStore, prefix: Self.preRestorePrefix, allowEmpty: false, prune: true)
        }

        var restoredCount = 0
        for snap in snapshot.tasks where ids.contains(snap.id) {
            if let existing = existingByID[snap.id] {
                existing.title = snap.title
                existing.rawList = snap.rawList
                existing.rawStatus = snap.rawStatus
                existing.notes = snap.notes
                existing.reminderDate = snap.reminderDate
                existing.completionDate = snap.completionDate
                existing.orderIndex = snap.orderIndex
                existing.isArchived = snap.isArchived
                existing.recurrenceRule = snap.recurrenceRule
                existing.isEvening = snap.isEvening
                existing.checklistJSON = snap.checklistJSON
                existing.lastTouchedDate = snap.lastTouchedDate ?? snap.creationDate
                existing.deletedDate = snap.deletedDate
                existing.snoozedUntil = snap.snoozedUntil
                existing.waitingOn = snap.waitingOn
                existing.tagsRaw = snap.tagsRaw
            } else {
                targetStore.context.insert(snap.toTodoTask())
            }
            restoredCount += 1
        }

        targetStore.saveContext()
        targetStore.reloadAll()
        if backupDirectory == nil {
            refreshBackupsList()
        }
        SoundManager.shared.play(.notification)
        UndoToastManager.shared.showInfo("Restored \(restoredCount) selected to-do\(restoredCount == 1 ? "" : "s")")
        return BackupRestoreResult(restoredCount: restoredCount, skippedCount: 0, removedCount: 0, safetyBackupURL: safetyURL)
    }
    
    public func revealBackupsFolderInFinder() {
        let dir = Self.defaultBackupDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }
    
    // MARK: - Helpers
    
    private func fetchAllTasks(from store: DataStore) -> [TodoTask] {
        let descriptor = FetchDescriptor<TodoTask>(sortBy: [SortDescriptor(\.orderIndex, order: .forward)])
        return (try? store.context.fetch(descriptor)) ?? []
    }
}
