import Foundation
import SwiftData
import Combine

// MARK: - Notion API Models & Schema Mapper

public struct NotionRemoteTask: Equatable, Sendable {
    public let pageID: String
    public let lastEditedTime: Date
    public let title: String
    public let priority: String?
    public let statusName: String
    public let owner: String?
    public let dueDate: Date?
    public let notes: String?
    public let isArchivedInNotion: Bool
    
    public init(
        pageID: String,
        lastEditedTime: Date,
        title: String,
        priority: String? = nil,
        statusName: String = "Not started",
        owner: String? = nil,
        dueDate: Date? = nil,
        notes: String? = nil,
        isArchivedInNotion: Bool = false
    ) {
        self.pageID = pageID
        self.lastEditedTime = lastEditedTime
        self.title = title
        self.priority = priority
        self.statusName = statusName
        self.owner = owner
        self.dueDate = dueDate
        self.notes = notes
        self.isArchivedInNotion = isArchivedInNotion
    }
}

public enum NotionTaskMapper {
    public static let defaultDatabaseID = "3809e117-3e5c-81db-9b2f-cca0b74ba269"
    public static let keychainKey = "notion_api_token"
    
    private static let isoWithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    
    private static let isoStandard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    
    private static let dateOnlyFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = .current
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()
    
    public static func parseISODate(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if let d = isoWithFractional.date(from: raw) { return d }
        if let d = isoStandard.date(from: raw) { return d }
        if let d = dateOnlyFormatter.date(from: String(raw.prefix(10))) { return d }
        return nil
    }
    
    public static func formatDateForNotion(_ date: Date) -> String {
        let cal = Calendar.current
        let comps = cal.dateComponents([.hour, .minute, .second], from: date)
        if (comps.hour ?? 0) == 0 && (comps.minute ?? 0) == 0 && (comps.second ?? 0) == 0 {
            return dateOnlyFormatter.string(from: date)
        }
        return isoStandard.string(from: date)
    }
    
    /// Maps a Notion Tasks database page JSON object to `NotionRemoteTask`.
    public static func parsePage(_ json: [String: Any]) -> NotionRemoteTask? {
        guard let pageID = json["id"] as? String,
              let props = json["properties"] as? [String: Any] else {
            return nil
        }
        
        let isPageArchived = (json["archived"] as? Bool ?? false) || (json["in_trash"] as? Bool ?? false)
        let lastEdited = parseISODate(json["last_edited_time"] as? String) ?? Date()
        
        // Title property ("Task")
        let title = extractPlainText(from: props["Task"], type: "title")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        
        // Priority select ("P1 - Today", "P2 - This Week", "P3 - Soon", "P4 - Someday")
        let priority = ((props["Priority"] as? [String: Any])?["select"] as? [String: Any])?["name"] as? String
        
        // Status property ("Not started", "Waiting", "Archived", "Overdue", "In progress", "Done")
        let statusName = ((props["Status"] as? [String: Any])?["status"] as? [String: Any])?["name"] as? String ?? "Not started"
        
        // Owner select ("Cale", "Darwin", "NotionOps", "Huxley")
        let owner = ((props["Owner"] as? [String: Any])?["select"] as? [String: Any])?["name"] as? String
        
        // Due date
        let dueStart = ((props["Due"] as? [String: Any])?["date"] as? [String: Any])?["start"] as? String
        let dueDate = parseISODate(dueStart)
        
        // Notes rich_text (strip verbose source boilerplate into compact hyperlinked Source line)
        let notesText = extractPlainText(from: props["Notes"], type: "rich_text")
        let finalNotes = SourceNoteFormatter.format(notes: notesText, notionPageID: pageID)
        
        return NotionRemoteTask(
            pageID: pageID,
            lastEditedTime: lastEdited,
            title: title,
            priority: priority,
            statusName: statusName,
            owner: owner,
            dueDate: dueDate,
            notes: finalNotes,
            isArchivedInNotion: isPageArchived || statusName.lowercased() == "archived"
        )
    }
    
    /// Maps Notion Priority + Due Date to Slate's 3 lists.
    public static func mapList(priority: String?, dueDate: Date?) -> TaskListType {
        if let p = priority?.lowercased() {
            if p.contains("p1") || p.contains("today") { return .today }
            if p.contains("p4") || p.contains("someday") { return .someday }
            if p.contains("p2") || p.contains("p3") || p.contains("week") || p.contains("soon") { return .next }
        }
        if let due = dueDate {
            let cal = Calendar.current
            if cal.isDateInToday(due) || due < cal.startOfDay(for: Date()) {
                return .today
            }
            return .next
        }
        return .next
    }
    
    /// Maps Slate list back to Notion Priority select option.
    public static func mapPriority(for list: TaskListType) -> String {
        switch list {
        case .today: return "P1 - Today"
        case .next: return "P2 - This Week"
        case .someday: return "P4 - Someday"
        }
    }
    
    /// Maps Notion Status option to Slate TaskStatus + isArchived flag.
    public static func mapStatus(_ statusName: String) -> (status: TaskStatus, isArchived: Bool) {
        switch statusName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "done", "completed":
            return (.completed, false)
        case "in progress", "in_progress":
            return (.inProgress, false)
        case "archived":
            return (.completed, true)
        default: // "not started", "waiting", "overdue"
            return (.incomplete, false)
        }
    }
    
    /// Maps Slate status + isArchived back to Notion Status option.
    public static func mapStatusName(status: TaskStatus, isArchived: Bool) -> String {
        if isArchived { return "Archived" }
        switch status {
        case .incomplete: return "Not started"
        case .inProgress: return "In progress"
        case .completed: return "Done"
        }
    }
    
    /// Builds the Notion `properties` payload for create/update requests.
    public static func buildPropertiesPayload(
        title: String,
        list: TaskListType,
        status: TaskStatus,
        isArchived: Bool,
        notes: String?,
        reminderDate: Date?,
        includeOwner: Bool
    ) -> [String: Any] {
        var props: [String: Any] = [
            "Task": [
                "title": [
                    ["type": "text", "text": ["content": String(title.prefix(2000))]]
                ]
            ],
            "Priority": [
                "select": ["name": mapPriority(for: list)]
            ],
            "Status": [
                "status": ["name": mapStatusName(status: status, isArchived: isArchived)]
            ]
        ]
        
        if let notes = notes, !notes.isEmpty {
            props["Notes"] = [
                "rich_text": [
                    ["type": "text", "text": ["content": String(notes.prefix(2000))]]
                ]
            ]
        } else {
            props["Notes"] = ["rich_text": []]
        }
        
        if let due = reminderDate {
            props["Due"] = [
                "date": ["start": formatDateForNotion(due)]
            ]
        } else {
            props["Due"] = ["date": NSNull()]
        }
        
        if includeOwner {
            props["Owner"] = [
                "select": ["name": "Cale"]
            ]
        }
        return props
    }
    
    public static func matchesOwnerFilter(_ owner: String?, filter: String) -> Bool {
        switch filter {
        case "All":
            return true
        case "CaleOrUnassigned":
            guard let o = owner?.trimmingCharacters(in: .whitespacesAndNewlines), !o.isEmpty else {
                return true
            }
            return o.caseInsensitiveCompare("Cale") == .orderedSame
        default: // "Cale"
            return owner?.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("Cale") == .orderedSame
        }
    }
    
    private static func extractPlainText(from prop: Any?, type: String) -> String {
        guard let dict = prop as? [String: Any],
              let items = dict[type] as? [[String: Any]] else {
            return ""
        }
        return items.compactMap { $0["plain_text"] as? String }.joined()
    }
}

public enum NotionSyncError: LocalizedError {
    case missingToken
    case missingDatabaseID
    case httpError(Int, String)
    case invalidResponse
    
    public var errorDescription: String? {
        switch self {
        case .missingToken:
            return "No Notion integration token saved. Paste your token in Settings → Data → Notion Sync."
        case .missingDatabaseID:
            return "No Notion database ID configured."
        case .httpError(let code, let detail):
            return "Notion API error (\(code)): \(detail)"
        case .invalidResponse:
            return "Unexpected response from Notion API."
        }
    }
}

public struct NotionSyncSummary: Equatable, Sendable {
    public let pulledNew: Int
    public let updatedFromNotion: Int
    public let pushedNew: Int
    public let updatedInNotion: Int
}

public struct NotionSyncConflict: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let pageID: String
    public let localTitle: String
    public let localList: TaskListType
    public let localStatus: TaskStatus
    public let remote: NotionRemoteTask
}

// MARK: - Two-Way Notion Sync Service

@MainActor
public final class NotionSyncService: ObservableObject {
    public static let shared = NotionSyncService()
    
    @Published public private(set) var isSyncing: Bool = false
    @Published public private(set) var lastSyncDate: Date? = nil
    @Published public private(set) var lastStatusMessage: String? = nil
    @Published public private(set) var lastErrorMessage: String? = nil
    @Published public private(set) var pendingConflicts: [NotionSyncConflict] = []
    
    private static let apiBase = "https://api.notion.com/v1"
    private static let notionVersion = "2022-06-28"
    
    private var timer: Timer?
    private var isApplyingRemoteChanges = false
    
    private init() {}
    
    // MARK: - Token Storage (macOS Keychain)
    
    public var hasStoredToken: Bool {
        guard let token = KeychainService.shared.load(key: NotionTaskMapper.keychainKey) else { return false }
        return !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    
    @discardableResult
    public func saveToken(_ token: String) -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return KeychainService.shared.save(key: NotionTaskMapper.keychainKey, value: trimmed)
    }
    
    @discardableResult
    public func clearToken() -> Bool {
        return KeychainService.shared.delete(key: NotionTaskMapper.keychainKey)
    }
    
    private func requireTokenAndDB() throws -> (token: String, databaseID: String) {
        guard let token = KeychainService.shared.load(key: NotionTaskMapper.keychainKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else {
            throw NotionSyncError.missingToken
        }
        let dbID = AppSettings.shared.notionDatabaseID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dbID.isEmpty else {
            throw NotionSyncError.missingDatabaseID
        }
        return (token, dbID)
    }
    
    // MARK: - Lifecycle
    
    public func startPeriodicSync() {
        stopPeriodicSync()
        guard AppSettings.shared.notionSyncEnabled, hasStoredToken else { return }
        let interval = TimeInterval(max(1, AppSettings.shared.notionSyncIntervalMinutes) * 60)
        
        Task { [weak self] in
            await self?.syncNow()
        }
        
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard AppSettings.shared.notionSyncEnabled else { return }
                await self?.syncNow()
            }
        }
    }
    
    public func stopPeriodicSync() {
        timer?.invalidate()
        timer = nil
    }
    
    // MARK: - Connection Test
    
    public func testConnection() async throws -> String {
        let (token, dbID) = try requireTokenAndDB()
        let json = try await performRequest(method: "GET", path: "/databases/\(dbID)", token: token, body: nil)
        let titleArr = json["title"] as? [[String: Any]] ?? []
        let title = titleArr.compactMap { $0["plain_text"] as? String }.joined()
        return title.isEmpty ? "Tasks Database" : title
    }
    
    // MARK: - Two-Way Sync
    
    @discardableResult
    public func syncNow(store: DataStore? = nil) async -> NotionSyncSummary? {
        guard !isSyncing else { return nil }
        guard !isApplyingRemoteChanges else { return nil }
        
        let (token, dbID): (String, String)
        do {
            (token, dbID) = try requireTokenAndDB()
        } catch {
            lastErrorMessage = error.localizedDescription
            return nil
        }
        
        isSyncing = true
        lastErrorMessage = nil
        defer { isSyncing = false }
        
        let targetStore = store ?? DataStore.shared
        let ownerFilter = AppSettings.shared.notionOwnerFilter
        
        do {
            let remotePages = try await queryAllPages(databaseID: dbID, token: token, ownerFilter: ownerFilter)
            let localTasks = fetchAllTasks(from: targetStore)
            
            var localByPageID: [String: TodoTask] = [:]
            var localUnlinkedByTitle: [String: TodoTask] = [:]
            for t in localTasks {
                if let pid = t.notionPageID, !pid.isEmpty {
                    localByPageID[pid] = t
                } else if t.deletedDate == nil && !t.isArchived {
                    localUnlinkedByTitle[t.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] = t
                }
            }
            
            var pulledNew = 0
            var updatedFromNotion = 0
            var pushedNew = 0
            var updatedInNotion = 0
            
            isApplyingRemoteChanges = true
            defer { isApplyingRemoteChanges = false }
            
            // 1. Reconcile Notion -> Slate (and push newer Slate edits)
            for remote in remotePages {
                if let local = localByPageID[remote.pageID] {
                    let localMod = local.lastTouchedDate ?? local.creationDate
                    let notionKnownMod = local.notionLastEditedTime ?? .distantPast
                    let remoteChanged = remote.lastEditedTime > notionKnownMod.addingTimeInterval(2)
                    let localChanged = localMod > notionKnownMod.addingTimeInterval(2)
                    let remoteMappedStatus = NotionTaskMapper.mapStatus(remote.statusName)
                    let contentDiffers = (local.title != remote.title)
                        || (local.status != remoteMappedStatus.status)
                        || (local.list != NotionTaskMapper.mapList(priority: remote.priority, dueDate: remote.dueDate))
                    
                    if remoteChanged && localChanged && contentDiffers && local.notionLastEditedTime != nil && local.deletedDate == nil {
                        // True dual-side edit -> surface in Conflict Picker UI
                        if !pendingConflicts.contains(where: { $0.id == local.id }) {
                            pendingConflicts.append(NotionSyncConflict(
                                id: local.id,
                                pageID: remote.pageID,
                                localTitle: local.title,
                                localList: local.list,
                                localStatus: local.status,
                                remote: remote
                            ))
                        }
                    } else if remoteChanged && remote.lastEditedTime >= localMod {
                        // Notion is newer -> pull into Slate
                        applyRemote(remote, to: local)
                        updatedFromNotion += 1
                    } else if localMod > remote.lastEditedTime.addingTimeInterval(2) && local.deletedDate == nil {
                        // Slate is newer -> push to Notion
                        if let edited = try? await updateRemotePage(pageID: remote.pageID, for: local, token: token) {
                            local.notionLastEditedTime = edited
                            updatedInNotion += 1
                        }
                    }
                } else {
                    let normalized = remote.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if let match = localUnlinkedByTitle.removeValue(forKey: normalized) {
                        // Link existing task with identical title to avoid duplicates
                        match.notionPageID = remote.pageID
                        match.notionLastEditedTime = remote.lastEditedTime
                        updatedFromNotion += 1
                    } else {
                        let mappedStatus = NotionTaskMapper.mapStatus(remote.statusName)
                        // Only import open tasks as brand-new rows
                        guard !mappedStatus.isArchived && mappedStatus.status != .completed && !remote.isArchivedInNotion else {
                            continue
                        }
                        let mappedList = NotionTaskMapper.mapList(priority: remote.priority, dueDate: remote.dueDate)
                        let newTask = TodoTask(
                            title: remote.title,
                            list: mappedList,
                            status: mappedStatus.status,
                            notes: remote.notes,
                            reminderDate: remote.dueDate,
                            orderIndex: Int(Date().timeIntervalSince1970) + pulledNew,
                            isArchived: mappedStatus.isArchived,
                            lastTouchedDate: remote.lastEditedTime,
                            notionPageID: remote.pageID,
                            notionLastEditedTime: remote.lastEditedTime
                        )
                        targetStore.context.insert(newTask)
                        pulledNew += 1
                    }
                }
            }
            
            // 2. Push unlinked active Slate tasks -> Notion
            for local in localTasks where local.notionPageID == nil && local.deletedDate == nil && !local.isArchived {
                if let created = try? await createRemotePage(databaseID: dbID, for: local, token: token) {
                    local.notionPageID = created.pageID
                    local.notionLastEditedTime = created.lastEditedTime
                    pushedNew += 1
                }
            }
            
            targetStore.saveContext()
            targetStore.reloadAll()
            
            let summary = NotionSyncSummary(
                pulledNew: pulledNew,
                updatedFromNotion: updatedFromNotion,
                pushedNew: pushedNew,
                updatedInNotion: updatedInNotion
            )
            lastSyncDate = Date()
            lastStatusMessage = "Synced: +\(pulledNew) pulled, \(updatedFromNotion) updated, +\(pushedNew) pushed, \(updatedInNotion) sent"
            return summary
        } catch {
            lastErrorMessage = error.localizedDescription
            return nil
        }
    }
    
    // MARK: - Conflict Resolution

    public func resolveConflict(_ conflict: NotionSyncConflict, useNotion: Bool, store: DataStore? = nil) async {
        let targetStore = store ?? DataStore.shared
        defer { pendingConflicts.removeAll { $0.id == conflict.id } }
        guard let local = targetStore.task(with: conflict.id) else { return }

        if useNotion {
            isApplyingRemoteChanges = true
            defer { isApplyingRemoteChanges = false }
            applyRemote(conflict.remote, to: local)
            targetStore.saveContext()
            targetStore.reloadAll()
        } else {
            guard let (token, _) = try? requireTokenAndDB() else { return }
            if let edited = try? await updateRemotePage(pageID: conflict.pageID, for: local, token: token) {
                local.notionLastEditedTime = edited
                targetStore.saveContext()
            }
        }
    }

    // MARK: - Incremental Push Hooks (called from DataStore)
    
    public func pushTaskIfEnabled(_ task: TodoTask) {
        guard AppSettings.shared.notionSyncEnabled, !isApplyingRemoteChanges, hasStoredToken else { return }
        guard let (token, dbID) = try? requireTokenAndDB() else { return }
        
        let taskID = task.id
        let existingPageID = task.notionPageID
        let title = task.title
        let list = task.list
        let status = task.status
        let isArchived = task.isArchived || task.deletedDate != nil
        let notes = task.notes
        let reminderDate = task.reminderDate
        
        Task {
            do {
                if let pageID = existingPageID, !pageID.isEmpty {
                    let props = NotionTaskMapper.buildPropertiesPayload(
                        title: title,
                        list: list,
                        status: status,
                        isArchived: isArchived,
                        notes: notes,
                        reminderDate: reminderDate,
                        includeOwner: false
                    )
                    let resp = try await performRequest(method: "PATCH", path: "/pages/\(pageID)", token: token, body: ["properties": props])
                    let edited = NotionTaskMapper.parseISODate(resp["last_edited_time"] as? String) ?? Date()
                    await MainActor.run {
                        if let current = DataStore.shared.task(with: taskID) {
                            current.notionLastEditedTime = edited
                            DataStore.shared.saveContext()
                        }
                    }
                } else if !isArchived {
                    let props = NotionTaskMapper.buildPropertiesPayload(
                        title: title,
                        list: list,
                        status: status,
                        isArchived: false,
                        notes: notes,
                        reminderDate: reminderDate,
                        includeOwner: true
                    )
                    let payload: [String: Any] = [
                        "parent": ["database_id": dbID],
                        "properties": props
                    ]
                    let resp = try await performRequest(method: "POST", path: "/pages", token: token, body: payload)
                    if let newPageID = resp["id"] as? String {
                        let edited = NotionTaskMapper.parseISODate(resp["last_edited_time"] as? String) ?? Date()
                        await MainActor.run {
                            if let current = DataStore.shared.task(with: taskID) {
                                current.notionPageID = newPageID
                                current.notionLastEditedTime = edited
                                DataStore.shared.saveContext()
                            }
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    self.lastErrorMessage = error.localizedDescription
                }
            }
        }
    }
    
    // MARK: - Notion REST API Helpers
    
    private func queryAllPages(databaseID: String, token: String, ownerFilter: String) async throws -> [NotionRemoteTask] {
        var results: [NotionRemoteTask] = []
        var cursor: String? = nil
        var pagesFetched = 0
        
        repeat {
            var body: [String: Any] = ["page_size": 100]
            if let cursor {
                body["start_cursor"] = cursor
            }
            if ownerFilter == "Cale" {
                body["filter"] = [
                    "property": "Owner",
                    "select": ["equals": "Cale"]
                ]
            } else if ownerFilter == "CaleOrUnassigned" {
                body["filter"] = [
                    "or": [
                        ["property": "Owner", "select": ["equals": "Cale"]],
                        ["property": "Owner", "select": ["is_empty": true]]
                    ]
                ]
            }
            
            let resp = try await performRequest(method: "POST", path: "/databases/\(databaseID)/query", token: token, body: body)
            let rawResults = resp["results"] as? [[String: Any]] ?? []
            for raw in rawResults {
                if let parsed = NotionTaskMapper.parsePage(raw),
                   NotionTaskMapper.matchesOwnerFilter(parsed.owner, filter: ownerFilter) {
                    results.append(parsed)
                }
            }
            
            let hasMore = resp["has_more"] as? Bool ?? false
            cursor = hasMore ? (resp["next_cursor"] as? String) : nil
            pagesFetched += 1
        } while cursor != nil && pagesFetched < 20
        
        return results
    }
    
    private func createRemotePage(databaseID: String, for task: TodoTask, token: String) async throws -> (pageID: String, lastEditedTime: Date) {
        let props = NotionTaskMapper.buildPropertiesPayload(
            title: task.title,
            list: task.list,
            status: task.status,
            isArchived: task.isArchived,
            notes: task.notes,
            reminderDate: task.reminderDate,
            includeOwner: true
        )
        let resp = try await performRequest(
            method: "POST",
            path: "/pages",
            token: token,
            body: ["parent": ["database_id": databaseID], "properties": props]
        )
        guard let id = resp["id"] as? String else {
            throw NotionSyncError.invalidResponse
        }
        let edited = NotionTaskMapper.parseISODate(resp["last_edited_time"] as? String) ?? Date()
        return (id, edited)
    }
    
    private func updateRemotePage(pageID: String, for task: TodoTask, token: String) async throws -> Date {
        let props = NotionTaskMapper.buildPropertiesPayload(
            title: task.title,
            list: task.list,
            status: task.status,
            isArchived: task.isArchived || task.deletedDate != nil,
            notes: task.notes,
            reminderDate: task.reminderDate,
            includeOwner: false
        )
        let resp = try await performRequest(
            method: "PATCH",
            path: "/pages/\(pageID)",
            token: token,
            body: ["properties": props]
        )
        return NotionTaskMapper.parseISODate(resp["last_edited_time"] as? String) ?? Date()
    }
    
    private func performRequest(method: String, path: String, token: String, body: [String: Any]?) async throws -> [String: Any] {
        guard let url = URL(string: Self.apiBase + path) else {
            throw NotionSyncError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.notionVersion, forHTTPHeaderField: "Notion-Version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw NotionSyncError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["message"] as? String
                ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw NotionSyncError.httpError(http.statusCode, msg)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NotionSyncError.invalidResponse
        }
        return json
    }
    
    private func applyRemote(_ remote: NotionRemoteTask, to local: TodoTask) {
        local.title = remote.title
        local.list = NotionTaskMapper.mapList(priority: remote.priority, dueDate: remote.dueDate)
        let mappedStatus = NotionTaskMapper.mapStatus(remote.statusName)
        local.status = mappedStatus.status
        local.isArchived = mappedStatus.isArchived || remote.isArchivedInNotion
        local.notes = SourceNoteFormatter.format(notes: remote.notes, notionPageID: remote.pageID)
        local.reminderDate = remote.dueDate
        local.notionLastEditedTime = remote.lastEditedTime
        local.lastTouchedDate = remote.lastEditedTime
    }
    
    private func fetchAllTasks(from store: DataStore) -> [TodoTask] {
        let descriptor = FetchDescriptor<TodoTask>()
        return (try? store.context.fetch(descriptor)) ?? []
    }
}
