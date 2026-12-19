import Foundation
import SwiftData
import SwiftUI
import Combine
import SQLite3

@MainActor
public final class DataStore: ObservableObject {
    public static let shared = DataStore()
    
    public let container: ModelContainer
    public var context: ModelContext { container.mainContext }
    
    public private(set) var todayTasks: [TodoTask] = []
    public private(set) var nextTasks: [TodoTask] = []
    public private(set) var somedayTasks: [TodoTask] = []
    public private(set) var archivedTasks: [TodoTask] = []
    public private(set) var deletedTasks: [TodoTask] = []
    public private(set) var snoozedTasks: [TodoTask] = []
    public private(set) var todayRemainingCount: Int = 0
    public private(set) var todayTotalCount: Int = 0
    public private(set) var isUsingInMemoryFallback: Bool = false
    
    public var refreshTrigger: UUID = UUID() {
        didSet {
            reloadAll()
        }
    }
    
    private init() {
        let schema = Schema([TodoTask.self])
        let inMemoryEnv = ProcessInfo.processInfo.environment["SLATE_IN_MEMORY_STORE"] == "1"
        
        if inMemoryEnv {
            let memConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            self.container = (try? ModelContainer(for: schema, configurations: [memConfig])) ?? {
                fatalError("Fatal: Failed to initialize in-memory ModelContainer")
            }()
        } else {
            let storeURL = Self.dedicatedStoreURL
            Self.migrateLegacyDefaultStoreIfNeeded(to: storeURL)
            let config = ModelConfiguration(schema: schema, url: storeURL)
            if let persistentContainer = try? ModelContainer(for: schema, configurations: [config]) {
                self.container = persistentContainer
            } else {
                // Persistent container failed to load (e.g. incompatible schema file from old pre-v2 build).
                // Safely back up the incompatible store files and re-create a clean, persistent on-disk database.
                Self.recoverIncompatibleStore(at: storeURL)
                if let freshPersistentContainer = try? ModelContainer(for: schema, configurations: [config]) {
                    self.container = freshPersistentContainer
                } else {
                    self.isUsingInMemoryFallback = true
                    NSLog("[Slate] WARNING: Falling back to temporary in-memory store because persistent store at %@ could not be opened.", storeURL.path)
                    let fallbackConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
                    self.container = (try? ModelContainer(for: schema, configurations: [fallbackConfig])) ?? {
                        fatalError("Fatal: Failed to initialize ModelContainer")
                    }()
                }
            }
        }
        
        seedStarterTasksIfNeeded()
        normalizeExistingSourceNotes()
        reloadAll()
    }
    
    /// Dedicated per-app SQLite store URL inside `~/Library/Application Support/Slate/Slate.store`.
    /// Unsandboxed macOS apps using SwiftData's default `ModelConfiguration` otherwise collide on
    /// `~/Library/Application Support/default.store`, causing cross-app lightweight migrations to drop tables.
    public static var dedicatedStoreURL: URL {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        let slateDir = appSupport.appendingPathComponent("Slate", isDirectory: true)
        try? fm.createDirectory(at: slateDir, withIntermediateDirectories: true)
        return slateDir.appendingPathComponent("Slate.store")
    }
    
    /// One-time read-only check: if the dedicated store doesn't exist yet and the legacy shared
    /// `default.store` contains `ZTODOTASK` rows, copy it into Slate's dedicated directory without
    /// modifying or opening `default.store` via SwiftData/CoreData.
    private static func migrateLegacyDefaultStoreIfNeeded(to targetURL: URL) {
        // Under macOS App Sandbox, Slate's container is OS-isolated and cannot access the legacy
        // shared ~/Library/Application Support/default.store path.
        if ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil {
            return
        }
        let fm = FileManager.default
        guard !fm.fileExists(atPath: targetURL.path) else { return }
        
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        let legacyURL = appSupport.appendingPathComponent("default.store")
        guard fm.fileExists(atPath: legacyURL.path) else { return }
        
        var db: OpaquePointer?
        guard sqlite3_open_v2(legacyURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return
        }
        defer { sqlite3_close(db) }
        
        var stmt: OpaquePointer?
        var taskCount: Int32 = 0
        if sqlite3_prepare_v2(db, "SELECT count(*) FROM ZTODOTASK;", -1, &stmt, nil) == SQLITE_OK {
            if sqlite3_step(stmt) == SQLITE_ROW {
                taskCount = sqlite3_column_int(stmt, 0)
            }
            sqlite3_finalize(stmt)
        }
        
        guard taskCount > 0 else { return }
        
        let legacyPath = legacyURL.path
        let targetPath = targetURL.path
        do {
            try fm.copyItem(atPath: legacyPath, toPath: targetPath)
            for suffix in ["-wal", "-shm"] {
                let src = legacyPath + suffix
                let dst = targetPath + suffix
                if fm.fileExists(atPath: src) {
                    try? fm.copyItem(atPath: src, toPath: dst)
                }
            }
            NSLog("[Slate] Migrated %d tasks from legacy default.store to %@", taskCount, targetPath)
        } catch {
            NSLog("[Slate] Failed to copy legacy default.store: %@", String(describing: error))
        }
    }
    
    private static func recoverIncompatibleStore(at url: URL) {
        let fm = FileManager.default
        let storePath = url.path
        let walPath = storePath + "-wal"
        let shmPath = storePath + "-shm"
        let timestamp = Int(Date().timeIntervalSince1970)
        let backupPath = storePath + ".incompatible.\(timestamp).bak"
        
        try? fm.moveItem(atPath: storePath, toPath: backupPath)
        if fm.fileExists(atPath: walPath) {
            try? fm.moveItem(atPath: walPath, toPath: backupPath + "-wal")
        }
        if fm.fileExists(atPath: shmPath) {
            try? fm.moveItem(atPath: shmPath, toPath: backupPath + "-shm")
        }
        NSLog("[Slate] Backed up incompatible store (+WAL/SHM) to %@", backupPath)
    }
    
    public func seedStarterTasksIfNeeded() {
        let hasSeeded = UserDefaults.standard.bool(forKey: "hasSeededInitialTasks")
        guard !hasSeeded else { return }
        
        let descriptor = FetchDescriptor<TodoTask>()
        let count = (try? context.fetchCount(descriptor)) ?? 0
        if count > 0 {
            UserDefaults.standard.set(true, forKey: "hasSeededInitialTasks")
            return
        }
        
        let starterTasks: [(String, TaskListType, TaskStatus, String?, Date?)] = [
            // Today
            ("Review Q2 proposal", .today, .inProgress, nil, nil),
            ("Call dentist", .today, .incomplete, nil, nil),
            ("Send invoice to Acme Co.", .today, .incomplete, nil, Calendar.current.date(bySettingHour: 15, minute: 0, second: 0, of: Date())),
            ("Pick up groceries", .today, .incomplete, "Milk, sourdough bread, organic eggs, avocados, cold brew.", nil),
            ("Standup at 9", .today, .completed, nil, nil),
            ("Morning run", .today, .completed, nil, nil),
            
            // Next
            ("Finalize pitch deck", .next, .incomplete, "Send link to investors before Friday review call.", nil),
            ("Plan Barcelona trip", .next, .incomplete, nil, nil),
            ("Annual checkup", .next, .incomplete, nil, nil),
            ("Reply to Sarah", .next, .incomplete, nil, nil),
            
            // Someday
            ("Run a half marathon", .someday, .incomplete, nil, nil),
            ("Read “Atomic Habits”", .someday, .incomplete, "By James Clear. Recommended by Tim.", nil),
            ("Visit Japan in spring", .someday, .incomplete, "Cherry blossom season in Kyoto & Tokyo.", nil),
            ("Start a podcast", .someday, .incomplete, nil, nil)
        ]
        
        for (i, item) in starterTasks.enumerated() {
            let task = TodoTask(
                title: item.0,
                list: item.1,
                status: item.2,
                notes: item.3,
                reminderDate: item.4,
                orderIndex: i
            )
            context.insert(task)
        }
        saveContext()
        UserDefaults.standard.set(true, forKey: "hasSeededInitialTasks")
    }
    
    @discardableResult
    public func saveContext(caller: String = #function) -> Bool {
        do {
            try context.save()
            return true
        } catch {
            NSLog("[Slate] DataStore save failed in %@: %@", caller, String(describing: error))
            return false
        }
    }
    
    /// Cleans verbose Plaud/Notion source boilerplate from existing notes in place without touching
    /// `lastTouchedDate` so Notion sync state remains calm. Strictly idempotent.
    public func normalizeExistingSourceNotes() {
        let descriptor = FetchDescriptor<TodoTask>()
        guard let allTasks = try? context.fetch(descriptor) else { return }
        var changed = false
        for task in allTasks {
            guard let raw = task.notes, !raw.isEmpty else { continue }
            let formatted = SourceNoteFormatter.format(notes: raw, notionPageID: task.notionPageID)
            if formatted != raw {
                task.notes = formatted
                changed = true
            }
        }
        if changed {
            saveContext()
        }
    }

    public func reloadAll() {
        let moveCompleted = UserDefaults.standard.object(forKey: "moveCompletedToBottom") as? Bool ?? true
        
        do {
            let fetchedToday = try fetchTasksFromStore(for: .today, moveCompletedToBottom: moveCompleted)
            let fetchedNext = try fetchTasksFromStore(for: .next, moveCompletedToBottom: moveCompleted)
            let fetchedSomeday = try fetchTasksFromStore(for: .someday, moveCompletedToBottom: moveCompleted)
            
            let archiveDesc = FetchDescriptor<TodoTask>(
                predicate: #Predicate<TodoTask> { task in
                    (task.isArchived || task.rawStatus == 2) && task.deletedDate == nil
                },
                sortBy: [SortDescriptor(\.completionDate, order: .reverse)]
            )
            let fetchedArchived = try context.fetch(archiveDesc)
            
            let trashDesc = FetchDescriptor<TodoTask>(
                predicate: #Predicate<TodoTask> { task in
                    task.deletedDate != nil
                },
                sortBy: [SortDescriptor(\.deletedDate, order: .reverse)]
            )
            let fetchedTrash = try context.fetch(trashDesc)

            let now = Date()
            let allActive = fetchedToday + fetchedNext + fetchedSomeday
            let fetchedSnoozed = allActive
                .filter { task in
                    if let until = task.snoozedUntil, task.status != .completed {
                        return until > now
                    }
                    return false
                }
                .sorted { ($0.snoozedUntil ?? .distantFuture) < ($1.snoozedUntil ?? .distantFuture) }
            let visibleToday = fetchedToday.filter { !($0.snoozedUntil.map { $0 > now } ?? false) || $0.status == .completed }
            let visibleNext = fetchedNext.filter { !($0.snoozedUntil.map { $0 > now } ?? false) || $0.status == .completed }
            let visibleSomeday = fetchedSomeday.filter { !($0.snoozedUntil.map { $0 > now } ?? false) || $0.status == .completed }
            
            objectWillChange.send()
            self.todayTasks = visibleToday
            self.nextTasks = visibleNext
            self.somedayTasks = visibleSomeday
            self.snoozedTasks = fetchedSnoozed
            self.todayTotalCount = visibleToday.count
            self.todayRemainingCount = visibleToday.filter { $0.status != .completed }.count
            self.archivedTasks = fetchedArchived
            self.deletedTasks = fetchedTrash
            WidgetSnapshotService.writeSnapshotIfPersistent(todayTasks: visibleToday)
        } catch {
            // Preserve existing in-memory lists instead of silently wiping the UI to empty arrays.
            NSLog("[Slate] DataStore.reloadAll() fetch failed: %@", String(describing: error))
        }
    }

    // MARK: - Snooze, Waiting On & Tag Helpers

    public func snoozeTask(_ task: TodoTask, until date: Date) {
        task.snoozedUntil = date
        task.lastTouchedDate = Date()
        saveContext()
        reloadAll()
    }

    public func unsnoozeTask(_ task: TodoTask, moveToToday: Bool = true) {
        task.snoozedUntil = nil
        if moveToToday {
            task.list = .today
        }
        task.lastTouchedDate = Date()
        saveContext()
        reloadAll()
    }

    @discardableResult
    public func resurfaceSnoozedTasks(now: Date = Date()) -> Int {
        let descriptor = FetchDescriptor<TodoTask>(
            predicate: #Predicate<TodoTask> { task in
                !task.isArchived && task.deletedDate == nil && task.snoozedUntil != nil
            }
        )
        guard let candidates = try? context.fetch(descriptor) else { return 0 }
        var resurfaced = 0
        for task in candidates {
            if let until = task.snoozedUntil, until <= now {
                task.snoozedUntil = nil
                task.list = .today
                task.lastTouchedDate = now
                resurfaced += 1
            }
        }
        if resurfaced > 0 {
            saveContext()
            reloadAll()
        }
        return resurfaced
    }

    public func markWaitingOn(_ task: TodoTask, person: String, followUpDays: Int = 3) {
        let trimmed = person.trimmingCharacters(in: .whitespacesAndNewlines)
        task.waitingOn = trimmed.isEmpty ? "Reply" : trimmed
        if followUpDays > 0 {
            let cal = Calendar.current
            let base = cal.startOfDay(for: Date())
            if let target = cal.date(byAdding: .day, value: followUpDays, to: base),
               let nineAM = cal.date(bySettingHour: 9, minute: 0, second: 0, of: target) {
                task.snoozedUntil = nineAM
            }
        }
        task.lastTouchedDate = Date()
        saveContext()
        reloadAll()
    }

    public func clearWaitingOn(_ task: TodoTask) {
        task.waitingOn = nil
        task.lastTouchedDate = Date()
        saveContext()
        reloadAll()
    }

    public var allActiveTags: [String] {
        var set = Set<String>()
        for task in (todayTasks + nextTasks + somedayTasks + snoozedTasks) {
            for tag in task.tags {
                set.insert(tag)
            }
        }
        return set.sorted()
    }
    
    public var carryoverTodayTasks: [TodoTask] {
        let cal = Calendar.current
        return todayTasks.filter { task in
            task.status != .completed && !cal.isDateInToday(task.lastTouchedDate ?? task.creationDate)
        }
    }
    
    public func keepTasksInToday(_ tasksToKeep: [TodoTask]) {
        guard !tasksToKeep.isEmpty else { return }
        let now = Date()
        for task in tasksToKeep {
            task.lastTouchedDate = now
        }
        saveContext()
        reloadAll()
    }
    
    public var staleSomedayTasks: [TodoTask] {
        somedayTasks.filter { $0.isStaleSomeday }
    }
    
    public func touchTasks(_ tasksToTouch: [TodoTask]) {
        guard !tasksToTouch.isEmpty else { return }
        let now = Date()
        for task in tasksToTouch {
            task.lastTouchedDate = now
        }
        saveContext()
        reloadAll()
    }
    
    private func fetchTasksFromStore(for list: TaskListType, moveCompletedToBottom: Bool) throws -> [TodoTask] {
        let raw = list.rawValue
        let predicate = #Predicate<TodoTask> { task in
            task.rawList == raw && !task.isArchived && task.deletedDate == nil
        }
        var descriptor = FetchDescriptor<TodoTask>(predicate: predicate)
        descriptor.sortBy = [SortDescriptor(\.orderIndex, order: .forward)]
        
        var listTasks = try context.fetch(descriptor)
        
        if moveCompletedToBottom {
            listTasks.sort { a, b in
                if (a.status == .completed) == (b.status == .completed) {
                    return a.orderIndex < b.orderIndex
                }
                return a.status != .completed
            }
        }
        return listTasks
    }
    
    public func tasks(for list: TaskListType, includeArchived: Bool = false) -> [TodoTask] {
        if !includeArchived {
            switch list {
            case .today: return todayTasks
            case .next: return nextTasks
            case .someday: return somedayTasks
            }
        }
        let raw = list.rawValue
        let predicate = #Predicate<TodoTask> { task in
            task.rawList == raw && task.deletedDate == nil
        }
        var descriptor = FetchDescriptor<TodoTask>(predicate: predicate)
        descriptor.sortBy = [SortDescriptor(\.orderIndex, order: .forward)]
        return (try? context.fetch(descriptor)) ?? []
    }
    
    public func task(with id: UUID) -> TodoTask? {
        if let found = (todayTasks + nextTasks + somedayTasks).first(where: { $0.id == id }) {
            return found
        }
        let descriptor = FetchDescriptor<TodoTask>(predicate: #Predicate { $0.id == id })
        return try? context.fetch(descriptor).first
    }
    
    @discardableResult
    public func addTask(
        title: String,
        to list: TaskListType,
        notes: String? = nil,
        reminderDate: Date? = nil,
        isEvening: Bool = false,
        recurrenceRule: String? = nil,
        checklistJSON: String? = nil
    ) -> TodoTask? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        
        let existing = tasks(for: list)
        let order = (AppSettings.shared.addTaskPosition == "top")
            ? (existing.map(\.orderIndex).min() ?? 0) - 1
            : (existing.map(\.orderIndex).max() ?? 0) + 1
        
        let task = TodoTask(
            title: trimmed,
            list: list,
            status: .incomplete,
            notes: notes,
            reminderDate: reminderDate,
            orderIndex: order,
            recurrenceRule: recurrenceRule,
            isEvening: isEvening,
            checklistJSON: checklistJSON
        )
        context.insert(task)
        saveContext()
        
        if task.reminderDate != nil {
            ReminderService.shared.scheduleReminder(for: task)
        }
        
        SoundManager.shared.play(.button)
        reloadAll()
        NotionSyncService.shared.pushTaskIfEnabled(task)
        return task
    }
    
    public func toggleTaskStatus(_ task: TodoTask) {
        let prev = task.status
        let next = prev.nextStatus(allowInProgress: AppSettings.shared.allowInProgress)
        task.status = next
        task.lastTouchedDate = Date()
        if next == .completed {
            if AppSettings.shared.archiveImmediately {
                task.isArchived = true
            }
            handleTaskCompletionRecurrence(task)
        }
        saveContext()
        
        switch next {
        case .completed:
            ReminderService.shared.cancelReminder(for: task)
            SoundManager.shared.play(.completed)
            if task.list == .today {
                evaluateTodayClearedCelebration()
            }
        case .inProgress:
            SoundManager.shared.play(.inProgress)
        case .incomplete:
            if task.reminderDate != nil {
                ReminderService.shared.scheduleReminder(for: task)
            }
            SoundManager.shared.play(.button)
        }
        
        reloadAll()
        NotionSyncService.shared.pushTaskIfEnabled(task)
    }
    
    /// Left-click action: Closes (completes) the task directly, or reopens if already completed.
    public func closeOrReopenTask(_ task: TodoTask) {
        let target: TaskStatus = (task.status == .completed) ? .incomplete : .completed
        setStatus(target, for: [task])
    }
    
    /// Right-click action: Marks the task In Progress, or toggles back to Incomplete if already In Progress.
    public func toggleTaskInProgress(_ task: TodoTask) {
        let target: TaskStatus = (task.status == .inProgress) ? .incomplete : .inProgress
        setStatus(target, for: [task])
    }
    
    public func moveTask(_ task: TodoTask, to list: TaskListType) {
        guard task.list != list else { return }
        let existing = tasks(for: list)
        let order = (AppSettings.shared.addTaskPosition == "top")
            ? (existing.map(\.orderIndex).min() ?? 0) - 1
            : (existing.map(\.orderIndex).max() ?? 0) + 1
        task.list = list
        task.orderIndex = order
        task.lastTouchedDate = Date()
        saveContext()
        SoundManager.shared.play(.button)
        reloadAll()
        NotionSyncService.shared.pushTaskIfEnabled(task)
    }
    
    /// Reorders `draggedTask` directly before `targetTask` (moving across lists if needed).
    public func reorderTask(_ draggedTask: TodoTask, before targetTask: TodoTask) {
        guard draggedTask.id != targetTask.id else { return }
        let destinationList = targetTask.list
        draggedTask.list = destinationList
        
        var listItems = tasks(for: destinationList).filter { $0.id != draggedTask.id }
        if let targetIdx = listItems.firstIndex(where: { $0.id == targetTask.id }) {
            listItems.insert(draggedTask, at: targetIdx)
        } else {
            listItems.append(draggedTask)
        }
        
        for (idx, item) in listItems.enumerated() {
            item.orderIndex = idx
        }
        
        saveContext()
        SoundManager.shared.play(.button)
        reloadAll()
    }
    
    public func deleteTask(_ task: TodoTask) {
        ReminderService.shared.cancelReminder(for: task)
        UndoToastManager.shared.recordDeletion(of: task)
        task.deletedDate = Date()
        task.lastTouchedDate = Date()
        saveContext()
        SoundManager.shared.play(.deleted)
        reloadAll()
        NotionSyncService.shared.pushTaskIfEnabled(task)
    }
    
    public func deleteTasks(_ tasksToDelete: [TodoTask]) {
        guard !tasksToDelete.isEmpty else { return }
        ReminderService.shared.cancelReminders(for: tasksToDelete)
        UndoToastManager.shared.recordDeletion(of: tasksToDelete)
        let now = Date()
        for task in tasksToDelete {
            task.deletedDate = now
            task.lastTouchedDate = now
        }
        saveContext()
        SoundManager.shared.play(tasksToDelete.count > 1 ? .allDeleted : .deleted)
        reloadAll()
        for task in tasksToDelete {
            NotionSyncService.shared.pushTaskIfEnabled(task)
        }
    }
    
    public func restoreTaskFromTrash(_ task: TodoTask) {
        task.deletedDate = nil
        task.lastTouchedDate = Date()
        if task.reminderDate != nil {
            ReminderService.shared.scheduleReminder(for: task)
        }
        saveContext()
        SoundManager.shared.play(.notification)
        UndoToastManager.shared.showInfo("Restored “\(task.title)” to \(task.list.title)")
        reloadAll()
        NotionSyncService.shared.pushTaskIfEnabled(task)
    }
    
    public func permanentlyDeleteTask(_ task: TodoTask) {
        ReminderService.shared.cancelReminder(for: task)
        context.delete(task)
        saveContext()
        SoundManager.shared.play(.deleted)
        reloadAll()
    }
    
    public func emptyTrash() {
        guard !deletedTasks.isEmpty else { return }
        let count = deletedTasks.count
        ReminderService.shared.cancelReminders(for: deletedTasks)
        for task in deletedTasks {
            context.delete(task)
        }
        saveContext()
        SoundManager.shared.play(.allDeleted)
        UndoToastManager.shared.showInfo("Emptied trash (\(count) to-dos permanently deleted)")
        reloadAll()
    }
    
    public func moveTasks(_ tasksToMove: [TodoTask], to list: TaskListType) {
        let valid = tasksToMove.filter { $0.list != list }
        guard !valid.isEmpty else { return }
        let existing = tasks(for: list)
        var nextOrder = (AppSettings.shared.addTaskPosition == "top")
            ? (existing.map(\.orderIndex).min() ?? 0) - valid.count
            : (existing.map(\.orderIndex).max() ?? 0) + 1
        
        let now = Date()
        for task in valid {
            task.list = list
            task.orderIndex = nextOrder
            task.lastTouchedDate = now
            nextOrder += 1
        }
        saveContext()
        SoundManager.shared.play(.button)
        reloadAll()
        for task in valid {
            NotionSyncService.shared.pushTaskIfEnabled(task)
        }
    }
    
    public func setStatus(_ status: TaskStatus, for targetTasks: [TodoTask]) {
        guard !targetTasks.isEmpty else { return }
        if status == .completed {
            ReminderService.shared.cancelReminders(for: targetTasks)
        }
        let now = Date()
        for task in targetTasks {
            let wasCompleted = task.status == .completed
            task.status = status
            task.lastTouchedDate = now
            if status == .completed {
                if !wasCompleted {
                    handleTaskCompletionRecurrence(task)
                }
                if AppSettings.shared.archiveImmediately {
                    task.isArchived = true
                }
            } else if status == .incomplete, task.reminderDate != nil {
                ReminderService.shared.scheduleReminder(for: task)
            }
        }
        saveContext()
        switch status {
        case .completed:
            SoundManager.shared.play(.completed)
            if targetTasks.contains(where: { $0.list == .today }) {
                evaluateTodayClearedCelebration()
            }
        case .inProgress:
            SoundManager.shared.play(.inProgress)
        case .incomplete:
            SoundManager.shared.play(.button)
        }
        reloadAll()
        for task in targetTasks {
            NotionSyncService.shared.pushTaskIfEnabled(task)
        }
    }
    
    public func handleTaskCompletionRecurrence(_ task: TodoTask) {
        guard let rule = task.recurrenceRule, !rule.isEmpty else { return }
        
        let nextDate = RecurrenceService.nextDueDate(for: rule, from: Date())
        let nextList: TaskListType = Calendar.current.isDateInToday(nextDate) ? .today : .next
        let nextReminder: Date? = task.reminderDate != nil ? nextDate : nil
        
        let existing = tasks(for: nextList)
        let order = (AppSettings.shared.addTaskPosition == "top")
            ? (existing.map(\.orderIndex).min() ?? 0) - 1
            : (existing.map(\.orderIndex).max() ?? 0) + 1
        
        let nextTask = TodoTask(
            title: task.title,
            list: nextList,
            status: .incomplete,
            notes: task.notes,
            reminderDate: nextReminder,
            orderIndex: order,
            recurrenceRule: rule,
            isEvening: task.isEvening
        )
        context.insert(nextTask)
        if nextReminder != nil {
            ReminderService.shared.scheduleReminder(for: nextTask)
        }
        
        let ruleDisplay = RecurrenceService.displayString(for: rule)
        UndoToastManager.shared.showInfo("Next \(ruleDisplay) to-do scheduled in \(nextList.title)", targetList: nextList)
    }
    
    public func evaluateTodayClearedCelebration() {
        let todayListTasks = tasks(for: .today)
        let cleared = AppSettings.shared.recordStreakIfTodayCleared(todayTasks: todayListTasks)
        if cleared {
            let streak = AppSettings.shared.completionStreakCount
            SoundManager.shared.play(.celebration)
            UndoToastManager.shared.showInfo("🎉 Today cleared! 🔥 \(streak)-day streak")
        }
    }
    
    public func clearCompleted(in list: TaskListType) {
        let completed = tasks(for: list).filter { $0.status == .completed }
        guard !completed.isEmpty else { return }
        for t in completed {
            t.isArchived = true
        }
        saveContext()
        SoundManager.shared.play(.allDeleted)
        reloadAll()
        for t in completed {
            NotionSyncService.shared.pushTaskIfEnabled(t)
        }
    }
}
