import Foundation

/// Pure parser for macOS `com.apple.quarantine` extended attribute payloads.
/// Format: `<flags_hex>;<unix_timestamp_hex>;<agent_name>;<event_uuid>`
/// Example: `0083;65c0a81f;Google Chrome;8A5E1B24-0934-41E7-B8C0-1A2B3C4D5E6F`
public enum QuarantineParser {
    public static func parse(_ raw: String) -> QuarantineInfo? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        guard !trimmed.isEmpty else { return nil }

        let parts = trimmed.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2 else { return nil }

        let flags = parts[0].trimmingCharacters(in: .whitespaces)
        guard !flags.isEmpty else { return nil }

        var timestamp: Date?
        let tsHex = parts[1].trimmingCharacters(in: .whitespaces)
        if !tsHex.isEmpty, let seconds = UInt64(tsHex, radix: 16), seconds > 0 {
            let candidate = Date(timeIntervalSince1970: TimeInterval(seconds))
            // Sanity check: between year 2000 and 2100 so corrupted hex never fabricates absurd dates
            if seconds >= 946_684_800 && seconds <= 4_102_444_800 {
                timestamp = candidate
            }
        }

        var agentName: String?
        if parts.count >= 3 {
            let decoded = unescapeQuarantineField(parts[2].trimmingCharacters(in: .whitespaces))
            if !decoded.isEmpty {
                agentName = normalizeAgentName(decoded)
            }
        }

        var eventUUID: String?
        if parts.count >= 4 {
            let uuidCandidate = parts[3].trimmingCharacters(in: .whitespaces)
            if !uuidCandidate.isEmpty {
                eventUUID = uuidCandidate
            }
        }

        return QuarantineInfo(
            flags: flags,
            timestamp: timestamp,
            agentName: agentName,
            eventUUID: eventUUID,
            rawValue: trimmed
        )
    }

    public static func parse(data: Data) -> QuarantineInfo? {
        guard let str = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return nil
        }
        return parse(str)
    }

    /// Quarantine strings escape spaces/semicolons occasionally as `\x20` or `\040` or `%20`.
    private static func unescapeQuarantineField(_ value: String) -> String {
        var s = value
        if s.contains("\\x20") {
            s = s.replacingOccurrences(of: "\\x20", with: " ")
        }
        if s.contains("\\040") {
            s = s.replacingOccurrences(of: "\\040", with: " ")
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Normalizes known macOS agent names and bundle IDs for clean grouping while keeping unknown agents intact.
    private static func normalizeAgentName(_ raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = cleaned.lowercased()
        switch lower {
        case "com.apple.safari", "com.apple.safari.sandboxbroker": return "Safari"
        case "com.google.chrome": return "Google Chrome"
        case "company.thebrowser.browser": return "Arc"
        case "org.mozilla.firefox": return "Firefox"
        case "com.brave.browser": return "Brave"
        case "com.microsoft.edgemac": return "Microsoft Edge"
        case "com.apple.mail": return "Mail"
        case "com.tinyspeck.slackmacgap": return "Slack"
        case "com.hnc.discord": return "Discord"
        case "com.apple.mobilesms": return "Messages"
        case "com.apple.airdrop": return "AirDrop"
        case "com.operasoftware.opera": return "Opera"
        case "com.vivaldi.vivaldi": return "Vivaldi"
        case "net.whatsapp.whatsapp": return "WhatsApp"
        case "ru.keepcoder.telegram": return "Telegram"
        case "com.microsoft.outlook": return "Outlook"
        default: break
        }

        if lower.hasPrefix("com.apple.shortcuts") {
            return "Shortcuts"
        }
        if lower.hasPrefix("com.apple.webkit") {
            return "WebKit"
        }

        // Convert raw reverse-DNS bundle identifiers (e.g. "com.vendor.AppName") into readable display names
        if cleaned.contains("."), !cleaned.contains(" ") {
            let parts = cleaned.split(separator: ".").map(String.init)
            if parts.count >= 3, ["com", "org", "net", "io", "app", "co", "dev"].contains(parts[0].lowercased()) {
                let last = parts.last ?? cleaned
                if !last.isEmpty {
                    return last.prefix(1).uppercased() + last.dropFirst()
                }
            }
        }

        return cleaned
    }
}
