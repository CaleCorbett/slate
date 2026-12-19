import SwiftUI
import AppKit
import UniformTypeIdentifiers

public struct SettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var backupService = BackupService.shared
    @ObservedObject private var notionSync = NotionSyncService.shared
    @State private var showImportSheet = false
    @State private var pendingRestoreRecord: BackupRecord? = nil
    @State private var pendingRestoreExternalURL: URL? = nil
    @State private var activeBackupDiff: BackupDiff? = nil
    @State private var backupStatusMessage: String? = nil
    @State private var backupErrorMessage: String? = nil
    @State private var notionTokenInput: String = ""
    @State private var hasNotionToken: Bool = false
    @State private var isTestingNotion: Bool = false
    @State private var notionTestMessage: String? = nil
    
    public init() {}
    
    public var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }
            
            quickAddTab
                .tabItem {
                    Label("Quick-Add", systemImage: "plus.circle")
                }
            
            aiTab
                .tabItem {
                    Label("AI & Agents", systemImage: "sparkles")
                }
            
            importTab
                .tabItem {
                    Label("Data", systemImage: "externaldrive")
                }
            
            aboutTab
                .tabItem {
                    Label("About", systemImage: "info.circle")
                }
        }
        .frame(width: 650, height: 530)
        .padding(12)
    }
    
    // MARK: - AI & Agents Tab
    private var aiTab: some View {
        AISettingsTabView()
    }
    
    // MARK: - General Tab
    private var generalTab: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $settings.appearanceMode) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                .pickerStyle(.segmented)
                
                Picker("App Icon", selection: $settings.selectedAppIcon) {
                    Text("Slate Dark (Default)").tag("Slate Dark")
                    Text("Slate Light").tag("Slate Light")
                    Text("Slate Minimal").tag("Slate Minimal")
                }
            }
            
            Section("Sound Feedback") {
                Toggle("Play Sound Effects", isOn: $settings.soundEffectsEnabled)
                Text("Tactile sound effects on task completion, progress, and deletion. Shortcut: ⇧⌘M.")
                    .font(.caption)
                    .foregroundColor(SlateColors.secondary)
                
                HStack(spacing: 12) {
                    Text("Preview:")
                        .font(.caption)
                        .foregroundColor(SlateColors.secondary)
                    Button("Done") {
                        SoundManager.shared.play(.completed)
                    }
                    Button("Progress") {
                        SoundManager.shared.play(.inProgress)
                    }
                    Button("Deleted") {
                        SoundManager.shared.play(.deleted)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            
            Section("Menu Bar Extra") {
                Toggle("Show Slate in Menu Bar", isOn: $settings.showInMenuBar)
                Text("Keep Today's to-dos accessible right from your Mac's menu bar.")
                    .font(.caption)
                    .foregroundColor(SlateColors.secondary)
                
                Picker("Menu Bar Icon Shows", selection: $settings.menuBarBadge) {
                    Text("Remaining to-dos today").tag("remaining")
                    Text("Total to-dos today").tag("total")
                    Text("Icon only (No count)").tag("none")
                }
                .pickerStyle(.radioGroup)
            }
            
            Section("Startup & System") {
                Toggle("Launch Slate at Login", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { settings.launchAtLogin = $0 }
                ))
                Text("Start Slate automatically when you boot or log into your Mac.")
                    .font(.caption)
                    .foregroundColor(SlateColors.secondary)
            }
            
            Section("Status Steps & Placement") {
                Toggle("Enable 'In Progress' State", isOn: $settings.allowInProgress)
                Text("When enabled, checking a to-do cycles: To Do → In Progress (half pie) → Done.")
                    .font(.caption)
                    .foregroundColor(SlateColors.secondary)
                
                Picker("New To-Dos Added At", selection: $settings.addTaskPosition) {
                    Text("Bottom of List").tag("bottom")
                    Text("Top of List").tag("top")
                }
                .pickerStyle(.radioGroup)
                
                Toggle("Move Completed To-Dos to Bottom", isOn: $settings.moveCompletedToBottom)
                
                Toggle("Auto-Move Reminders to Today", isOn: $settings.autoMoveRemindersToToday)
                Text("Any to-do on Next or Someday with a reminder due today slides onto Today automatically.")
                    .font(.caption)
                    .foregroundColor(SlateColors.secondary)
                
                Toggle("Archive Completed Immediately", isOn: $settings.archiveImmediately)
            }
            
            Section("Focus & Daily Limits") {
                HStack {
                    Text("Today Completion Streak")
                    Spacer()
                    if settings.activeStreak > 0 {
                        Text("🔥 \(settings.activeStreak) days")
                            .font(.geist(.mono, size: 12))
                            .foregroundColor(.orange)
                    } else {
                        Text("0 days")
                            .font(.geist(.mono, size: 12))
                            .foregroundColor(SlateColors.secondary)
                    }
                }
                
                Picker("Today Cap Soft Warning", selection: $settings.todayCapLimit) {
                    Text("Off").tag(0)
                    Text("3 to-dos (Ivy Lee / Essential)").tag(3)
                    Text("5 to-dos (Recommended)").tag(5)
                    Text("7 to-dos").tag(7)
                    Text("10 to-dos").tag(10)
                }
                Text("Displays a subtle warning badge when Today's incomplete tasks exceed your daily threshold.")
                    .font(.caption)
                    .foregroundColor(SlateColors.secondary)
                
                Toggle("Daily Fresh Start Ritual", isOn: $settings.freshStartRitualEnabled)
                Text("Prompts you on the first launch of each day to triage yesterday's unfinished to-dos.")
                    .font(.caption)
                    .foregroundColor(SlateColors.secondary)
                
                Picker("Default Focus Session", selection: $settings.focusDurationMinutes) {
                    Text("15 minutes (Sprint)").tag(15)
                    Text("25 minutes (Pomodoro)").tag(25)
                    Text("45 minutes (Deep Work)").tag(45)
                    Text("60 minutes (Power Hour)").tag(60)
                }
                Text("Length of timed focus sessions launched from to-do rows or the ⌘K command palette.")
                    .font(.caption)
                    .foregroundColor(SlateColors.secondary)
                
                Toggle("Show Today's Calendar Peek", isOn: $settings.showCalendarPeekInToday)
                Text("Displays a non-intrusive strip of today's calendar events above your tasks.")
                    .font(.caption)
                    .foregroundColor(SlateColors.secondary)
            }
        }
        .formStyle(.grouped)
    }
    
    // MARK: - Quick Add Tab
    private var quickAddTab: some View {
        Form {
            Section("Global Capture") {
                HStack {
                    Text("Global Shortcut")
                    Spacer()
                    Text("⌃⌥Space")
                        .font(.system(.body, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(SlateColors.hair)
                        .cornerRadius(6)
                }
                Text("Press anywhere across macOS to summon the Quick-Add HUD.")
                    .font(.caption)
                    .foregroundColor(SlateColors.secondary)
            }
            
            Section("Smart Quick-Add") {
                Toggle("Enable Smart Quick-Add", isOn: $settings.smartQuickAddEnabled)
                Text("Automatically detects dates, times, and lists. E.g. 'dentist Friday 3pm' sets a reminder for Friday 3:00 PM and puts it on Next.")
                    .font(.caption)
                    .foregroundColor(SlateColors.secondary)
            }
        }
        .formStyle(.grouped)
    }
    
    // MARK: - Import Tab
    private var importTab: some View {
        Form {
            Section("Migration & External To-Dos") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Import from Apple Reminders or Things 3")
                        .font(.geist(.medium, size: 13))
                        .foregroundColor(SlateColors.primary)
                    Text("Bring existing incomplete tasks, reminders, and checklists into Slate's Today, Next, or Someday lists.")
                        .font(.caption)
                        .foregroundColor(SlateColors.secondary)
                }
                .padding(.vertical, 4)
                
                Button {
                    showImportSheet = true
                } label: {
                    Label("Open Import Assistant…", systemImage: "arrow.down.doc")
                }
                .buttonStyle(.borderedProminent)
            }
            
            Section("Notion Task Database Sync") {
                Toggle("Enable Two-Way Notion Sync", isOn: Binding(
                    get: { settings.notionSyncEnabled },
                    set: { enabled in
                        settings.notionSyncEnabled = enabled
                        if enabled {
                            notionSync.startPeriodicSync()
                        } else {
                            notionSync.stopPeriodicSync()
                        }
                    }
                ))
                
                TextField("Database ID", text: $settings.notionDatabaseID)
                    .textFieldStyle(.roundedBorder)
                    .font(.geist(.mono, size: 11.5))
                
                HStack {
                    SecureField(hasNotionToken ? "••••••••••••••••••••••••" : "Paste Notion Integration Token (ntn_...)", text: $notionTokenInput)
                        .textFieldStyle(.roundedBorder)
                    
                    Button("Save") {
                        if notionSync.saveToken(notionTokenInput) {
                            notionTokenInput = ""
                            hasNotionToken = true
                            notionTestMessage = "Token saved to macOS Keychain."
                            if settings.notionSyncEnabled {
                                notionSync.startPeriodicSync()
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(notionTokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    
                    if hasNotionToken {
                        Button("Clear") {
                            notionSync.clearToken()
                            hasNotionToken = false
                            settings.notionSyncEnabled = false
                            notionSync.stopPeriodicSync()
                            notionTestMessage = "Token removed from Keychain."
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                
                Picker("Owner Filter", selection: $settings.notionOwnerFilter) {
                    Text("Cale only").tag("Cale")
                    Text("Cale & Unassigned").tag("CaleOrUnassigned")
                    Text("All Owners").tag("All")
                }
                
                Picker("Sync Interval", selection: Binding(
                    get: { settings.notionSyncIntervalMinutes },
                    set: { val in
                        settings.notionSyncIntervalMinutes = val
                        if settings.notionSyncEnabled {
                            notionSync.startPeriodicSync()
                        }
                    }
                )) {
                    Text("Every 1 minute").tag(1)
                    Text("Every 5 minutes").tag(5)
                    Text("Every 15 minutes").tag(15)
                    Text("Every 30 minutes").tag(30)
                }
                
                HStack(spacing: 10) {
                    Button {
                        isTestingNotion = true
                        notionTestMessage = nil
                        Task {
                            do {
                                let name = try await notionSync.testConnection()
                                await MainActor.run {
                                    notionTestMessage = "Connected to “\(name)”."
                                    isTestingNotion = false
                                }
                            } catch {
                                await MainActor.run {
                                    notionTestMessage = error.localizedDescription
                                    isTestingNotion = false
                                }
                            }
                        }
                    } label: {
                        Label(isTestingNotion ? "Testing…" : "Test Connection", systemImage: "checkmark.shield")
                    }
                    .buttonStyle(.bordered)
                    .disabled(isTestingNotion || !hasNotionToken)
                    
                    Button {
                        Task {
                            await notionSync.syncNow()
                        }
                    } label: {
                        Label(notionSync.isSyncing ? "Syncing…" : "Sync Now", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(notionSync.isSyncing || !hasNotionToken)
                }
                
                if let last = notionSync.lastSyncDate {
                    Text("Last synced: \(last.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundColor(SlateColors.secondary)
                }
                if let msg = notionTestMessage ?? notionSync.lastStatusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundColor(SlateColors.secondary)
                }
                if let err = notionSync.lastErrorMessage {
                    Text(err)
                        .font(.caption)
                        .foregroundColor(.red)
                }
                
                Text("Create an internal integration at notion.so/profile/integrations, paste its secret here, and share your Tasks database with it.")
                    .font(.caption2)
                    .foregroundColor(SlateColors.secondary)
            }
            
            Section("Automatic Backups & Restore") {
                Toggle("Enable Automatic Backups", isOn: $settings.autoBackupEnabled)
                
                Picker("Backup Frequency", selection: $settings.autoBackupIntervalHours) {
                    Text("Every hour").tag(1)
                    Text("Every 6 hours").tag(6)
                    Text("Every 12 hours").tag(12)
                    Text("Daily").tag(24)
                }
                .disabled(!settings.autoBackupEnabled)
                
                Picker("Keep Last", selection: $settings.autoBackupRetentionCount) {
                    Text("10 backups").tag(10)
                    Text("30 backups").tag(30)
                    Text("60 backups").tag(60)
                    Text("90 backups").tag(90)
                }
                .disabled(!settings.autoBackupEnabled)
                
                HStack(spacing: 10) {
                    Button {
                        backupErrorMessage = nil
                        do {
                            try backupService.createBackup(allowEmpty: true)
                            backupStatusMessage = "Backup saved just now."
                        } catch {
                            backupErrorMessage = error.localizedDescription
                        }
                    } label: {
                        Label("Back Up Now", systemImage: "clock.arrow.circlepath")
                    }
                    .buttonStyle(.borderedProminent)
                    
                    Button {
                        openRestoreFilePicker()
                    } label: {
                        Label("Restore from File…", systemImage: "arrow.counterclockwise.circle")
                    }
                    .buttonStyle(.bordered)
                    
                    Button {
                        backupService.revealBackupsFolderInFinder()
                    } label: {
                        Label("Show Folder", systemImage: "folder")
                    }
                    .buttonStyle(.bordered)
                }
                
                if let lastDate = backupService.lastBackupDate {
                    Text("Last backup: \(lastDate.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundColor(SlateColors.secondary)
                } else {
                    Text("No automatic backups saved yet.")
                        .font(.caption)
                        .foregroundColor(SlateColors.secondary)
                }
                
                if let msg = backupStatusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundColor(.green)
                }
                if let err = backupErrorMessage {
                    Text(err)
                        .font(.caption)
                        .foregroundColor(.red)
                }
                
                if !backupService.backups.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Recent Snapshots (\(backupService.backups.count))")
                            .font(.caption)
                            .foregroundColor(SlateColors.secondary)
                        
                        ScrollView {
                            LazyVStack(spacing: 6) {
                                ForEach(backupService.backups) { record in
                                    HStack(spacing: 8) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(record.createdAt.formatted(date: .abbreviated, time: .shortened))
                                                    .font(.geist(.medium, size: 12))
                                                    .foregroundColor(SlateColors.primary)
                                                if record.isPreRestoreSafety {
                                                    Text("Pre-restore")
                                                        .font(.geist(.mono, size: 9.5))
                                                        .foregroundColor(.orange)
                                                        .padding(.horizontal, 5)
                                                        .padding(.vertical, 1)
                                                        .background(Color.orange.opacity(0.14))
                                                        .clipShape(Capsule())
                                                }
                                            }
                                            Text("\(record.activeCount) active • \(record.archivedCount) archived • \(record.formattedSize)")
                                                .font(.geist(.mono, size: 10.5))
                                                .foregroundColor(SlateColors.secondary)
                                        }
                                        Spacer()
                                        Button("Compare…") {
                                            do {
                                                let diff = try backupService.computeDiff(from: record.url)
                                                activeBackupDiff = diff
                                            } catch {
                                                backupErrorMessage = error.localizedDescription
                                            }
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        Button("Restore…") {
                                            pendingRestoreRecord = record
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(SlateColors.hair.opacity(0.45))
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                }
                            }
                        }
                        .frame(maxHeight: 150)
                    }
                    .padding(.top, 4)
                }
            }
            
            Section("Backup & Export") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Export All To-Dos")
                        .font(.geist(.medium, size: 13))
                        .foregroundColor(SlateColors.primary)
                    Text("Save a complete copy of your to-dos, notes, checklists, and focus history for safekeeping or notes apps.")
                        .font(.caption)
                        .foregroundColor(SlateColors.secondary)
                }
                .padding(.vertical, 4)
                
                HStack(spacing: 12) {
                    Button {
                        ExportService.shared.exportMarkdownToFile()
                    } label: {
                        Label("Export Markdown…", systemImage: "text.alignleft")
                    }
                    .buttonStyle(.bordered)
                    
                    Button {
                        ExportService.shared.exportJSONToFile()
                    } label: {
                        Label("Export JSON Backup…", systemImage: "doc.badge.arrow.up")
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showImportSheet) {
            ImportTasksSheet()
        }
        .sheet(item: Binding(
            get: { activeBackupDiff.map { IdentifiedBackupDiff(diff: $0) } },
            set: { activeBackupDiff = $0?.diff }
        )) { wrapper in
            BackupDiffSheet(diff: wrapper.diff)
        }
        .onAppear {
            backupService.refreshBackupsList()
            hasNotionToken = notionSync.hasStoredToken
        }
        .confirmationDialog(
            "Restore Action Items from Backup?",
            isPresented: Binding(
                get: { pendingRestoreRecord != nil || pendingRestoreExternalURL != nil },
                set: { isPresented in
                    if !isPresented {
                        pendingRestoreRecord = nil
                        pendingRestoreExternalURL = nil
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            Button("Restore Missing Items (Safe Merge)") {
                performRestore(mode: .mergeMissing)
            }
            Button("Replace All Items", role: .destructive) {
                performRestore(mode: .replaceAll)
            }
            Button("Cancel", role: .cancel) {
                pendingRestoreRecord = nil
                pendingRestoreExternalURL = nil
            }
        } message: {
            if let record = pendingRestoreRecord {
                Text("Snapshot from \(record.createdAt.formatted(date: .abbreviated, time: .shortened)) (\(record.taskCount) total items). A safety backup of your current items will be created automatically before restoring.")
            } else if let url = pendingRestoreExternalURL {
                Text("File: \(url.lastPathComponent). A safety backup of your current items will be created automatically before restoring.")
            } else {
                Text("A safety backup of your current items will be created automatically before restoring.")
            }
        }
    }
    
    private func openRestoreFilePicker() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Select a Slate JSON backup file to restore"
        if panel.runModal() == .OK, let url = panel.url {
            pendingRestoreExternalURL = url
        }
    }
    
    private func performRestore(mode: BackupRestoreMode) {
        let targetURL = pendingRestoreRecord?.url ?? pendingRestoreExternalURL
        pendingRestoreRecord = nil
        pendingRestoreExternalURL = nil
        guard let url = targetURL else { return }
        
        backupErrorMessage = nil
        do {
            let result = try backupService.restore(from: url, mode: mode)
            if mode == .mergeMissing {
                backupStatusMessage = "Restored \(result.restoredCount) missing item(s) (\(result.skippedCount) already present)."
            } else {
                backupStatusMessage = "Restored \(result.restoredCount) item(s) (previous state backed up)."
            }
        } catch {
            backupErrorMessage = error.localizedDescription
        }
    }
    
    // MARK: - About Tab
    private var aboutTab: some View {
        VStack(spacing: 12) {
            Spacer()
            
            Image(nsImage: NSImage(named: "AppIcon") ?? NSImage(named: NSImage.applicationIconName) ?? (Bundle.main.path(forResource: "AppIcon", ofType: "icns").flatMap { NSImage(contentsOfFile: $0) }) ?? NSImage())
                .resizable()
                .frame(width: 64, height: 64)
            
            Text("Slate")
                .font(.geist(.bold, size: 22))
                .foregroundColor(SlateColors.primary)
            
            Text("Version 1.0.0")
                .font(.geist(.regular, size: 12))
                .foregroundColor(SlateColors.secondary)
            
            Text("Clean slate. Quiet focus.")
                .font(.geist(.medium, size: 14))
                .foregroundColor(SlateColors.primary)
            
            Text("Three lists. Zero clutter. Stop drowning in endless lists and know what to do today.")
                .font(.geist(.regular, size: 12))
                .foregroundColor(SlateColors.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            
            Spacer()
            
            Text("100% Native macOS App")
                .font(.caption2)
                .foregroundColor(SlateColors.secondary.opacity(0.7))
            
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
