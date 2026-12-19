import Foundation

/// Structured URL origin extracted from Spotlight `kMDItemWhereFroms`.
public struct ParsedURLOrigin: Equatable, Sendable {
    public let sourceURL: String?
    public let referrerURL: String?
    public let whereFroms: [String]
    public let sourceDomain: String?
    public let downloadDomain: String?

    public init(
        sourceURL: String?,
        referrerURL: String?,
        whereFroms: [String],
        sourceDomain: String?,
        downloadDomain: String?
    ) {
        self.sourceURL = sourceURL
        self.referrerURL = referrerURL
        self.whereFroms = whereFroms
        self.sourceDomain = sourceDomain
        self.downloadDomain = downloadDomain
    }
}

/// Pure parser and normalizer for `kMDItemWhereFroms` URL arrays.
public enum URLOriginParser {
    /// Parses the standard macOS `kMDItemWhereFroms` array:
    /// - Element 0 is typically the direct download URL (e.g. CDN / S3 / release asset URL)
    /// - Element 1 (if non-empty) is typically the referring webpage URL where the user initiated the download
    public static func parse(whereFroms rawItems: [String]) -> ParsedURLOrigin {
        let cleaned = rawItems
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !cleaned.isEmpty else {
            return ParsedURLOrigin(
                sourceURL: nil,
                referrerURL: nil,
                whereFroms: [],
                sourceDomain: nil,
                downloadDomain: nil
            )
        }

        let direct = cleaned.first
        let referrer: String? = cleaned.count > 1 ? cleaned[1] : nil

        let downloadDomain = direct.flatMap { normalizedDomain(from: $0) }
        let referrerDomain = referrer.flatMap { normalizedDomain(from: $0) }

        // Prefer the referring webpage's domain as the primary user-recognizable source domain
        // when it exists (e.g., github.com instead of objects.githubusercontent.com).
        let primaryDomain = referrerDomain ?? downloadDomain

        return ParsedURLOrigin(
            sourceURL: direct,
            referrerURL: referrer,
            whereFroms: cleaned,
            sourceDomain: primaryDomain,
            downloadDomain: downloadDomain
        )
    }

    /// Extracts a clean lowercase hostname without leading `www.`.
    public static func normalizedDomain(from urlString: String) -> String? {
        guard let url = URL(string: urlString), let host = url.host, !host.isEmpty else {
            return nil
        }
        let lower = host.lowercased()
        if lower.hasPrefix("www.") && lower.count > 4 {
            return String(lower.dropFirst(4))
        }
        return lower
    }
}
