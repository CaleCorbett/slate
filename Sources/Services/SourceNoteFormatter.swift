import Foundation

/// Parsed clickable link extracted from task notes (supports Markdown `[label](url)` and raw URLs).
public struct NoteLinkItem: Equatable, Identifiable, Sendable {
    public var id: String { url.absoluteString }
    public let label: String
    public let url: URL
    public let isSourceLink: Bool
}

/// Strips verbose source boilerplate (Plaud recording IDs, Meeting Recordings row prefixes,
/// Notion metadata, etc.) from task notes and appends a compact, hyperlinked `Source:` line.
public enum SourceNoteFormatter {
    // Matches:
    //   From Plaud recording f_66e933c501f04c589b59e856e0dca536, transcript [67:04]. Meeting Recordings row: Untitled.
    //   From Plaud recording f_27a968ef..., transcript [46:27] and [49:34]. Meeting Recordings row: My Call.
    //   From Plaud recording f_e53aa242..., transcript 00:12:13 to 00:12:21. Meeting Recordings row: Untitled.
    private static let plaudPrefixRegex = try? NSRegularExpression(
        pattern: #"^\s*From\s+Plaud\s+recording\s+([A-Za-z0-9_-]+)(?:,\s*transcript\s+([^\.]+))?\.\s*(?:Meeting\s+Recordings\s+row:\s*([^\.]+)\.\s*)?"#,
        options: [.caseInsensitive]
    )

    // Matches any standalone "Meeting Recordings row: Untitled." prefix
    private static let meetingRowRegex = try? NSRegularExpression(
        pattern: #"^\s*Meeting\s+Recordings\s+row:\s*([^\.]+)\.\s*"#,
        options: [.caseInsensitive]
    )

    // Matches already-formatted trailing Source line so formatting is strictly idempotent
    private static let existingSourceLineRegex = try? NSRegularExpression(
        pattern: #"(?:\n+|\s*)Source:\s*\[([^\]]+)\]\((https?://[^\s\)]+)\)\s*$"#,
        options: [.caseInsensitive]
    )

    // Matches generic "From <SourceName> ... (https://...)" leading clause
    private static let genericFromURLRegex = try? NSRegularExpression(
        pattern: #"^\s*From\s+([^:\.\(]{2,40}?)\s*(?:\((https?://[^\s\)]+)\)|:\s*(https?://\S+))\.\s*"#,
        options: [.caseInsensitive]
    )

    // Matches Markdown links `[label](url)` anywhere in notes
    private static let markdownLinkRegex = try? NSRegularExpression(
        pattern: #"\[([^\]]+)\]\((https?://[^\s\)]+)\)"#,
        options: []
    )

    // Safe URL schemes allowed for clickable pills
    private static let allowedSchemes: Set<String> = ["https", "http", "mailto", "message"]

    public static func format(notes: String?, notionPageID: String? = nil) -> String? {
        guard let rawNotes = notes?.trimmingCharacters(in: .whitespacesAndNewlines), !rawNotes.isEmpty else {
            // If there are no notes yet, don't invent clutter for bare Notion tasks.
            return nil
        }

        // Idempotency: preserve existing formatted Source link if already present
        if let existing = extractExistingSource(from: rawNotes) {
            return rawNotes == existing.original ? rawNotes : rawNotes
        }

        var body = rawNotes
        var sourceLabel: String? = nil
        var sourceURLString: String? = nil

        // 1. Plaud recording prefix
        if let match = firstMatch(plaudPrefixRegex, in: body) {
            let ns = body as NSString
            let recordingID = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            var parts: [String] = ["Plaud"]

            if match.numberOfRanges > 2 && match.range(at: 2).location != NSNotFound {
                let rawTs = ns.substring(with: match.range(at: 2))
                    .replacingOccurrences(of: "[", with: "")
                    .replacingOccurrences(of: "]", with: "")
                    .replacingOccurrences(of: " and ", with: ", ")
                    .replacingOccurrences(of: " to ", with: "–")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawTs.isEmpty {
                    parts.append(rawTs)
                }
            }

            if match.numberOfRanges > 3 && match.range(at: 3).location != NSNotFound {
                let rowTitle = ns.substring(with: match.range(at: 3)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !rowTitle.isEmpty && rowTitle.caseInsensitiveCompare("Untitled") != .orderedSame {
                    parts.append(rowTitle)
                }
            }

            sourceLabel = parts.joined(separator: " · ")
            sourceURLString = "https://web.plaud.ai/file/\(recordingID)"
            body = ns.substring(from: match.range.length).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let match = firstMatch(meetingRowRegex, in: body) {
            let ns = body as NSString
            let rowTitle = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !rowTitle.isEmpty && rowTitle.caseInsensitiveCompare("Untitled") != .orderedSame {
                sourceLabel = "Recording · \(rowTitle)"
            } else {
                sourceLabel = "Meeting Recording"
            }
            body = ns.substring(from: match.range.length).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let match = firstMatch(genericFromURLRegex, in: body) {
            let ns = body as NSString
            let name = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            let urlRange = (match.range(at: 2).location != NSNotFound) ? match.range(at: 2) : match.range(at: 3)
            if urlRange.location != NSNotFound {
                sourceLabel = name
                sourceURLString = ns.substring(with: urlRange).trimmingCharacters(in: .whitespacesAndNewlines)
                body = ns.substring(from: match.range.length).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // 2. Fallback to Notion page link if synced with Notion and no explicit Plaud/other URL was extracted
        if sourceURLString == nil, let pageID = notionPageID?.trimmingCharacters(in: .whitespacesAndNewlines), !pageID.isEmpty {
            let compactID = pageID.replacingOccurrences(of: "-", with: "")
            sourceURLString = "https://www.notion.so/\(compactID)"
            if sourceLabel == nil {
                sourceLabel = "Notion"
            }
        }

        // Strip trailing/leading stray quotes introduced by imports
        if body.hasPrefix("'") && !rawNotes.hasPrefix("'") {
            body = String(body.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // If we extracted a Plaud source or other boilerplate, append compact Markdown hyperlink
        if let label = sourceLabel, let urlStr = sourceURLString {
            // Only rewrite plain Notion notes if they actually had boilerplate removed or are missing the link
            if rawNotes != body || (sourceLabel != "Notion") {
                if body.isEmpty {
                    return "Source: [\(label)](\(urlStr))"
                }
                return "\(body)\n\nSource: [\(label)](\(urlStr))"
            }
        }

        // Nothing matched (leave ordinary user notes untouched)
        return rawNotes
    }

    /// Extracts clickable link pills from notes, preferring `[label](url)` Markdown labels over raw URLs.
    public static func extractNoteLinks(from text: String) -> [NoteLinkItem] {
        guard !text.isEmpty else { return [] }
        var items: [NoteLinkItem] = []
        var seenURLs = Set<String>()

        if let regex = markdownLinkRegex {
            let ns = text as NSString
            let range = NSRange(location: 0, length: ns.length)
            for match in regex.matches(in: text, range: range) where match.numberOfRanges > 2 {
                let label = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                let urlStr = ns.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
                if let url = URL(string: urlStr),
                   let scheme = url.scheme?.lowercased(),
                   allowedSchemes.contains(scheme),
                   seenURLs.insert(url.absoluteString).inserted {
                    let isSource = label.lowercased().hasPrefix("plaud")
                        || label.lowercased().hasPrefix("notion")
                        || label.lowercased().hasPrefix("recording")
                    items.append(NoteLinkItem(label: label, url: url, isSourceLink: isSource))
                }
            }
        }

        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let range = NSRange(location: 0, length: text.utf16.count)
            for match in detector.matches(in: text, options: [], range: range) {
                guard let url = match.url,
                      let scheme = url.scheme?.lowercased(),
                      allowedSchemes.contains(scheme) else { continue }
                let normalized = url.absoluteString
                // Strip trailing ')' if detector caught end of Markdown link
                let cleanStr = normalized.hasSuffix(")") ? String(normalized.dropLast()) : normalized
                guard let cleanURL = URL(string: cleanStr),
                      seenURLs.insert(cleanURL.absoluteString).inserted else { continue }
                let host = cleanURL.host ?? cleanURL.absoluteString
                let label = (scheme == "https") ? host : "\(scheme): \(host)"
                items.append(NoteLinkItem(label: label, url: cleanURL, isSourceLink: false))
            }
        }

        return items
    }

    private static func extractExistingSource(from text: String) -> (original: String, label: String, url: String)? {
        guard let regex = existingSourceLineRegex else { return nil }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        guard let match = regex.firstMatch(in: text, range: range), match.numberOfRanges > 2 else {
            return nil
        }
        return (
            original: text,
            label: ns.substring(with: match.range(at: 1)),
            url: ns.substring(with: match.range(at: 2))
        )
    }

    private static func firstMatch(_ regex: NSRegularExpression?, in text: String) -> NSTextCheckingResult? {
        guard let regex else { return nil }
        let ns = text as NSString
        return regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length))
    }
}
