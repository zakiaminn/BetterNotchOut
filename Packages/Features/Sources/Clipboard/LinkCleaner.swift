// Foundation provides URLComponents.
import Foundation

/// Removes tracking parameters from links (CLIP-05).
enum LinkCleaner {
    /// Query parameters that only track, matched exactly (lowercased).
    static let trackingParameters: Set<String> = [
        // Ad-click identifiers.
        "fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid", "ttclid", "li_fat_id",
        // Mail-campaign identifiers.
        "mc_cid", "mc_eid", "mkt_tok", "_hsenc", "_hsmi", "vero_id", "vero_conv", "oly_anon_id", "oly_enc_id",
        // Social share identifiers.
        "igshid", "igsh", "ref_src", "ref_url", "s_cid", "spm", "wickedid", "rb_clickid", "__s",
        // Analytics cross-domain identifiers.
        "_ga", "_gl", "_ke", "trk", "trkcampaign", "sc_campaign", "sc_channel", "sc_content", "sc_medium",
        "sc_outcome", "sc_geo", "sc_country",
    ]

    /// Parameter prefixes that only track.
    static let trackingPrefixes: [String] = ["utm_", "pk_", "mtm_", "hsa_", "ga_"]

    /// Parameters that only track on particular sites, by host suffix.
    static let siteParameters: [String: Set<String>] = [
        // YouTube's share identifier.
        "youtube.com": ["si", "feature", "pp"],
        // youtu.be short links.
        "youtu.be": ["si", "feature"],
        // Spotify's share identifier.
        "spotify.com": ["si", "context"],
        // Amazon's referral tags.
        "amazon.com": ["ref", "ref_", "pf_rd_r", "pf_rd_p", "pd_rd_r", "pd_rd_w", "pd_rd_wg", "content-id", "crid"],
        // X/Twitter share flags.
        "x.com": ["s", "t"],
        // Twitter's old domain.
        "twitter.com": ["s", "t"],
        // Instagram's share identifier.
        "instagram.com": ["igsh", "img_index"],
        // LinkedIn tracking.
        "linkedin.com": ["trackingid", "refid", "lipi", "midtoken", "midsig", "trk", "trkemail", "eid"],
    ]

    /// The link without tracking parameters, or nil when there was nothing to remove.
    /// - Parameter text: A link (whitespace around it is ignored).
    static func clean(_ text: String) -> String? {
        // Trim.
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Only real links.
        guard ClipClassifier.isLink(trimmed), var components = URLComponents(string: trimmed) else { return nil }
        // Nothing to clean without a query.
        guard let items = components.queryItems, !items.isEmpty else { return nil }
        // The host, lowercased, for site rules.
        let host = components.host?.lowercased() ?? ""
        // Site-specific names that apply here.
        let siteNames = siteParameters.filter { host == $0.key || host.hasSuffix("." + $0.key) }
            .reduce(into: Set<String>()) { $0.formUnion($1.value) }
        // Keep everything that isn't tracking.
        let kept = items.filter { item in
            // Compare case-insensitively.
            let name = item.name.lowercased()
            // Exact names.
            if trackingParameters.contains(name) { return false }
            // Prefixes.
            if trackingPrefixes.contains(where: { name.hasPrefix($0) }) { return false }
            // Site names.
            if siteNames.contains(name) { return false }
            // Keep.
            return true
        }
        // Nothing removed.
        guard kept.count < items.count else { return nil }
        // No query left: drop the "?" entirely.
        components.queryItems = kept.isEmpty ? nil : kept
        // Rebuild.
        return components.string
    }
}
