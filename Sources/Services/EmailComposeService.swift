import Foundation
import AppKit

public enum EmailComposeService {
    private static let emailRegex = try? NSRegularExpression(
        pattern: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#,
        options: []
    )
    
    private static let emailIntentRegex = try? NSRegularExpression(
        pattern: #"\b(e-?mail|reply\s+to|respond\s+to|write\s+to|follow[\s-]?up\s+with|reach\s+out\s+to)\b"#,
        options: [.caseInsensitive]
    )
    
    private static let leadingVerbPatterns: [String] = [
        #"^\s*send\s+(?:an\s+)?e-?mail\s+(?:to\s+)?"#,
        #"^\s*e-?mail\s+(?:to\s+)?"#,
        #"^\s*reply\s+to\s+"#,
        #"^\s*respond\s+to\s+"#,
        #"^\s*write\s+to\s+"#,
        #"^\s*follow[\s-]?up\s+with\s+"#,
        #"^\s*reach\s+out\s+to\s+"#
    ]
    
    /// Returns true if the task appears to require sending an email (contains an email address or email-intent phrase).
    public static func isEmailTask(title: String, notes: String? = nil) -> Bool {
        if extractRecipient(from: title, notes: notes) != nil {
            return true
        }
        guard let regex = emailIntentRegex else { return false }
        let range = NSRange(location: 0, length: title.utf16.count)
        return regex.firstMatch(in: title, options: [], range: range) != nil
    }
    
    public static func isEmailTask(_ task: TodoTask) -> Bool {
        isEmailTask(title: task.title, notes: task.notes)
    }
    
    /// Extracts the first email address found in the task title or notes.
    public static func extractRecipient(from title: String, notes: String? = nil) -> String? {
        let combined = [title, notes ?? ""].joined(separator: "\n")
        guard let regex = emailRegex else { return nil }
        let range = NSRange(location: 0, length: combined.utf16.count)
        guard let match = regex.firstMatch(in: combined, options: [], range: range),
              let swiftRange = Range(match.range, in: combined) else {
            return nil
        }
        return String(combined[swiftRange])
    }
    
    /// Generates a clean suggested subject line from the task title.
    public static func suggestSubject(for title: String) -> String {
        var cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        for pattern in leadingVerbPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(location: 0, length: cleaned.utf16.count)
                let replaced = regex.stringByReplacingMatches(in: cleaned, options: [], range: range, withTemplate: "")
                if replaced != cleaned {
                    cleaned = replaced.trimmingCharacters(in: .whitespacesAndNewlines)
                    break
                }
            }
        }
        // Strip inline email address from subject if present
        if let emailRegex = emailRegex {
            let range = NSRange(location: 0, length: cleaned.utf16.count)
            cleaned = emailRegex.stringByReplacingMatches(in: cleaned, options: [], range: range, withTemplate: "")
        }
        cleaned = cleaned
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " -–—:,."))
        
        if cleaned.isEmpty {
            return title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return cleaned.prefix(1).uppercased() + cleaned.dropFirst()
    }
    
    /// Generates a starter email body from the task notes (if present).
    public static func suggestBody(for title: String, notes: String? = nil) -> String {
        if let trimmedNotes = notes?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmedNotes.isEmpty {
            return trimmedNotes
        }
        return ""
    }
    
    /// Constructs a properly percent-encoded `mailto:` URL compatible with Apple Mail, Spark, Outlook, and Gmail.
    public static func mailtoURL(recipient: String?, subject: String, body: String) -> URL? {
        var allowedQueryValue = CharacterSet.urlQueryAllowed
        allowedQueryValue.remove(charactersIn: "&+=?#")
        
        var encodedRecipient = ""
        if let r = recipient?.trimmingCharacters(in: .whitespacesAndNewlines), !r.isEmpty {
            var allowedPath = CharacterSet.urlPathAllowed
            allowedPath.remove(charactersIn: "?#")
            encodedRecipient = r.addingPercentEncoding(withAllowedCharacters: allowedPath) ?? ""
        }
        
        var queryParts: [String] = []
        if !subject.isEmpty, let encSub = subject.addingPercentEncoding(withAllowedCharacters: allowedQueryValue) {
            queryParts.append("subject=\(encSub)")
        }
        if !body.isEmpty, let encBody = body.addingPercentEncoding(withAllowedCharacters: allowedQueryValue) {
            queryParts.append("body=\(encBody)")
        }
        
        let queryString = queryParts.isEmpty ? "" : "?" + queryParts.joined(separator: "&")
        return URL(string: "mailto:\(encodedRecipient)\(queryString)")
    }
    
    /// Opens the user's default macOS email client with a pre-filled draft for the task.
    @MainActor
    @discardableResult
    public static func composeEmail(for task: TodoTask) -> Bool {
        let recipient = extractRecipient(from: task.title, notes: task.notes)
        let subject = suggestSubject(for: task.title)
        let body = suggestBody(for: task.title, notes: task.notes)
        
        guard let url = mailtoURL(recipient: recipient, subject: subject, body: body) else {
            return false
        }
        let opened = NSWorkspace.shared.open(url)
        if opened {
            SoundManager.shared.play(.button)
            if let recipient {
                UndoToastManager.shared.showInfo("Opened email draft to \(recipient)")
            } else {
                UndoToastManager.shared.showInfo("Opened email draft in Mail")
            }
        }
        return opened
    }
}
