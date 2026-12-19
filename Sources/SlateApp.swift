import SwiftUI
import SwiftData

@main
struct SlateApp: App {
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var store = DataStore.shared
    @ObservedObject private var focusTimer = FocusTimerService.shared
    @StateObject private var hotKey = GlobalHotKeyManager.shared
    
    init() {
        FontManager.shared.registerCustomFonts()
        ServicesProvider.shared.registerServices()
        AgentBridgeService.shared.start()
        if ProcessInfo.processInfo.environment["SLATE_IN_MEMORY_STORE"] != "1" {
            BackupService.shared.startPeriodicBackups()
            NotionSyncService.shared.startPeriodicSync()
        }
        DispatchQueue.main.async {
            if let icon = NSImage(named: "AppIcon") ?? (Bundle.main.path(forResource: "AppIcon", ofType: "icns").flatMap { NSImage(contentsOfFile: $0) }) {
                NSApplication.shared.applicationIconImage = icon
            }
        }
    }
    
    private var menuBarInsertedBinding: Binding<Bool> {
        Binding(
            get: { settings.showInMenuBar },
            set: { newValue in
                if settings.showInMenuBar != newValue {
                    settings.showInMenuBar = newValue
                }
            }
        )
    }
    
    var body: some Scene {
        // Main Application Window
        WindowGroup {
            MainView()
                .modelContainer(DataStore.shared.container)
                .frame(minWidth: 1100, minHeight: 640)
                .onOpenURL { url in
                    handleIncomingURL(url)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1280, height: 760)
        .commands {
            CommandMenu("Audio") {
                Toggle("Play Sound Effects", isOn: $settings.soundEffectsEnabled)
                    .keyboardShortcut("m", modifiers: [.command, .shift])
            }
        }
        
        // Settings Window (Cmd+,)
        Settings {
            SettingsView()
                .preferredColorScheme(settings.preferredColorScheme)
        }
        
        // macOS Menu Bar Extra
        MenuBarExtra(menuBarTitle, systemImage: menuBarSystemImage, isInserted: menuBarInsertedBinding) {
            MenuBarTodayView()
                .modelContainer(DataStore.shared.container)
        }
        .menuBarExtraStyle(.window)
    }
    
    private var menuBarTitle: String {
        if focusTimer.isRunning {
            return focusTimer.formattedRemainingTime
        }
        return "Slate"
    }
    
    private var menuBarSystemImage: String {
        if focusTimer.isRunning {
            return "timer"
        }
        
        let count: Int
        switch settings.menuBarBadge {
        case "total":
            count = store.todayTotalCount
        case "remaining":
            count = store.todayRemainingCount
        default:
            count = 0
        }
        
        if settings.menuBarBadge == "none" || count == 0 {
            return "checkmark.square"
        }
        if count <= 50 {
            return "\(count).circle"
        }
        return "checkmark.circle.fill"
    }
    
    private func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "slate" else { return }
        let host = url.host?.lowercased() ?? url.pathComponents.first?.lowercased()
        
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        let queryItems = components.queryItems ?? []
        
        switch host {
        case "add":
            let rawTitle = (queryItems.first(where: { $0.name == "title" })?.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawTitle.isEmpty else { return }
            let title = String(rawTitle.prefix(500))
            
            let listParam = queryItems.first(where: { $0.name == "list" })?.value?.lowercased() ?? "today"
            let list = TaskListType(rawValue: listParam) ?? .today
            let notes = queryItems.first(where: { $0.name == "notes" })?.value.map { String($0.prefix(10_000)) }
            let evening = queryItems.first(where: { $0.name == "evening" })?.value?.lowercased() == "true"
            let rawRecurrence = queryItems.first(where: { $0.name == "repeat" || $0.name == "recurrence" })?.value?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            let allowedRecurrences: Set<String> = [
                "daily", "every day", "weekdays", "every weekday", "weekly", "every week", "monthly", "every month",
                "every monday", "every tuesday", "every wednesday", "every thursday", "every friday", "every saturday", "every sunday"
            ]
            let recurrence = rawRecurrence.flatMap { allowedRecurrences.contains($0) ? $0 : nil }
            
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "Add Task from External Link?"
            var info = "List: \(list.title)\nTitle: \(title)"
            if let notes, !notes.isEmpty {
                let preview = String(notes.prefix(200))
                info += "\nNotes: \(preview)\(notes.count > 200 ? "…" : "")"
            }
            alert.informativeText = info
            alert.addButton(withTitle: "Add Task")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            
            store.addTask(title: title, to: list, notes: notes, isEvening: evening, recurrenceRule: recurrence)
            UndoToastManager.shared.showInfo("Added via URL: “\(title)”", targetList: list)
            
        case "show":
            let listParam = queryItems.first(where: { $0.name == "list" })?.value?.lowercased() ?? "today"
            if let list = TaskListType(rawValue: listParam) {
                UndoToastManager.shared.requestedFocusList = list
            }
            
        default:
            break
        }
    }
}
