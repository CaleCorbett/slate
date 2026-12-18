import Foundation
import AppKit

public struct CapturedContext: Equatable {
    public let appName: String
    public let bundleID: String
    public let title: String
    public let urlString: String
    
    public init(appName: String, bundleID: String, title: String, urlString: String) {
        self.appName = appName
        self.bundleID = bundleID
        self.title = title
        self.urlString = urlString
    }
}

public final class FrontmostAppCaptureService {
    public static let shared = FrontmostAppCaptureService()
    
    public var lastCapturedContext: CapturedContext? = nil
    
    private init() {}
    
    @discardableResult
    public func captureFrontmostContext() -> CapturedContext? {
        let ownBundleID = Bundle.main.bundleIdentifier ?? "com.cale.Slate"
        
        // Find frontmost app other than Slate itself
        guard let frontApp = NSWorkspace.shared.runningApplications.first(where: {
            $0.isActive && $0.bundleIdentifier != ownBundleID
        }) ?? NSWorkspace.shared.frontmostApplication,
        frontApp.bundleIdentifier != ownBundleID,
        let bundleID = frontApp.bundleIdentifier else {
            return nil
        }
        
        let appName = frontApp.localizedName ?? "Browser"
        var scriptSource: String? = nil
        
        var isMailCapture = false
        switch bundleID.lowercased() {
        case "com.apple.safari":
            scriptSource = """
            tell application "Safari"
                if (count of windows) > 0 and (count of tabs of front window) > 0 then
                    set currentTab to current tab of front window
                    return {name of currentTab, URL of currentTab}
                end if
            end tell
            """
            
        case "com.google.chrome", "com.brave.browser", "company.thebrowser.browser", "com.microsoft.edgemac":
            let chromiumTargets: [String: String] = [
                "com.google.chrome": "Google Chrome",
                "com.brave.browser": "Brave Browser",
                "company.thebrowser.browser": "Arc",
                "com.microsoft.edgemac": "Microsoft Edge"
            ]
            guard let appTarget = chromiumTargets[bundleID.lowercased()] else { return nil }
            scriptSource = """
            tell application "\(appTarget)"
                if (count of windows) > 0 then
                    set currentTab to active tab of front window
                    return {title of currentTab, URL of currentTab}
                end if
            end tell
            """
            
        case "com.apple.mail":
            isMailCapture = true
            scriptSource = """
            tell application "Mail"
                set sel to selection
                if (count of sel) > 0 then
                    set msg to item 1 of sel
                    return {subject of msg, message id of msg}
                end if
            end tell
            """
            
        default:
            return nil
        }
        
        guard let source = scriptSource else { return nil }
        
        var errorDict: NSDictionary? = nil
        if let script = NSAppleScript(source: source) {
            let descriptor = script.executeAndReturnError(&errorDict)
            guard descriptor.numberOfItems >= 2,
                  let rawTitle = descriptor.atIndex(1)?.stringValue,
                  let rawTarget = descriptor.atIndex(2)?.stringValue else {
                return nil
            }
            let title = String(rawTitle.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
            let trimmedTarget = rawTarget.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalURL: String
            if isMailCapture {
                guard !trimmedTarget.isEmpty,
                      trimmedTarget.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
                      let encoded = trimmedTarget.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
                    return nil
                }
                finalURL = String("message://\(encoded)".prefix(2048))
            } else {
                guard let parsed = URL(string: trimmedTarget),
                      let scheme = parsed.scheme?.lowercased(),
                      (scheme == "http" || scheme == "https"),
                      !(parsed.host ?? "").isEmpty else {
                    return nil
                }
                finalURL = String(trimmedTarget.prefix(2048))
            }
            let captured = CapturedContext(appName: appName, bundleID: bundleID, title: title, urlString: finalURL)
            self.lastCapturedContext = captured
            return captured
        }
        
        return nil
    }
}

