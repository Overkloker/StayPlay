import Foundation

/// Decides whether a browser tab URL belongs to a known video or audio site.
public struct VideoSiteMatcher: Equatable {
    public static let builtInDomains: [String] = [
        "youtube.com", "youtu.be", "youtube-nocookie.com",
        "vimeo.com", "twitch.tv", "kick.com", "dailymotion.com", "rumble.com",
        "netflix.com", "primevideo.com", "disneyplus.com", "hulu.com", "max.com", "hbomax.com",
        "tv.apple.com", "music.apple.com", "open.spotify.com", "soundcloud.com",
        "bandcamp.com", "deezer.com", "tidal.com", "mixcloud.com",
        "megogo.net", "sweet.tv", "plex.tv"
    ]

    public let domains: [String]

    public init(extraDomains: [String] = []) {
        let extras = extraDomains
            .map { Self.normalize($0) }
            .filter { !$0.isEmpty }
        var seen = Set<String>()
        domains = (Self.builtInDomains + extras).filter { seen.insert($0).inserted }
    }

    /// The host of `urlString` in lowercase, without a leading "www.".
    public static func host(of urlString: String) -> String? {
        guard let host = URL(string: urlString)?.host?.lowercased(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    public func isMediaSite(_ urlString: String) -> Bool {
        guard let host = Self.host(of: urlString) else { return false }
        return domains.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// A friendly site name for trace lines and the menu, e.g. "YouTube".
    public static func siteName(for urlString: String) -> String {
        guard let host = host(of: urlString) else { return "Tab" }
        if host == "music.youtube.com" { return "YouTube Music" }
        if host.hasSuffix("youtube.com") || host == "youtu.be" { return "YouTube" }
        if host.hasSuffix("twitch.tv") { return "Twitch" }
        if host.hasSuffix("netflix.com") { return "Netflix" }
        if host.hasSuffix("vimeo.com") { return "Vimeo" }
        if host == "open.spotify.com" { return "Spotify Web" }
        if host.hasSuffix("soundcloud.com") { return "SoundCloud" }
        return host
    }

    static func normalize(_ domain: String) -> String {
        var d = domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let range = d.range(of: "://") { d = String(d[range.upperBound...]) }
        if let slash = d.firstIndex(of: "/") { d = String(d[..<slash]) }
        if d.hasPrefix("www.") { d = String(d.dropFirst(4)) }
        if d.hasPrefix(".") { d = String(d.dropFirst()) }
        return d
    }
}
