import AppKit
import StayPlayCore

/// One browser tab, as seen through AppleScript.
struct BrowserTab: Equatable {
    var windowID: String
    /// Chromium tab id (stable). Nil for Safari, which has no tab ids.
    var tabID: String?
    /// 1-based index within its window (used for Safari).
    var index: Int
    var url: String
    var title: String

    var siteName: String { VideoSiteMatcher.siteName(for: url) }

    func isSameTab(as other: BrowserTab) -> Bool {
        if let a = tabID, let b = other.tabID { return a == b && windowID == other.windowID }
        return windowID == other.windowID && url == other.url
    }
}

/// Controls `<video>`/`<audio>` elements in browser tabs by running JavaScript through
/// AppleScript: `execute javascript` (Chrome, Arc, Edge, Brave) or `do JavaScript` (Safari).
///
/// Requires "Allow JavaScript from Apple Events" in the browser; when it's off, commands fail
/// with `ControllerError.javaScriptDisabled` and StayPlay shows how to turn it on.
final class BrowserVideoController: PlayerController {
    enum Family { case chromium, safari }

    private enum TabMedia: String {
        case playing, paused, none, unknown
    }

    let info: PlayerInfo
    let family: Family
    private let runner: AppleScriptRunner
    private let matcherProvider: () -> VideoSiteMatcher

    // Accessed only from StayPlay's serial work queue.
    private var lastTab: BrowserTab?
    private(set) var javaScriptBlocked = false

    /// Maximum tabs probed with JavaScript per query (keeps key handling fast).
    private let probeLimit = 8

    init(info: PlayerInfo, runner: AppleScriptRunner = .shared, matcherProvider: @escaping () -> VideoSiteMatcher) {
        self.info = info
        self.family = PlayerCatalog.chromiumBrowserIDs.contains(info.bundleID) ? .chromium : .safari
        self.runner = runner
        self.matcherProvider = matcherProvider
    }

    // MARK: - PlayerController

    func currentSource() -> MediaSource {
        guard isRunning else {
            return .notRunning(bundleID: info.bundleID, name: info.name, kind: info.kind)
        }
        let candidates: [BrowserTab]
        switch mediaTabs() {
        case .success(let tabs):
            candidates = tabs
        case .failure(let error):
            // Can't list tabs (usually Automation is off): visible only through audio activity.
            return MediaSource(bundleID: info.bundleID, name: info.name, kind: info.kind,
                               isRunning: true, state: .unknown, hasVideo: false, detail: error.message,
                               isBlocked: true)
        }
        guard !candidates.isEmpty else {
            return MediaSource(bundleID: info.bundleID, name: info.name, kind: info.kind,
                               isRunning: true, state: .stopped, hasVideo: false, detail: "No media tabs")
        }

        var state: PlaybackState = .unknown
        var detailTab = candidates[0]
        var sawMedia = false
        for tab in candidates.prefix(probeLimit) {
            let media = probe(tab)
            if media == .playing {
                state = .playing
                detailTab = tab
                break
            }
            if media == .paused && !sawMedia {
                sawMedia = true
                state = .paused
                detailTab = tab
            }
        }
        if state == .unknown && !javaScriptBlocked && !sawMedia {
            state = .stopped
        }
        let detail = javaScriptBlocked
            ? "\(detailTab.siteName) — JavaScript from Apple Events is off"
            : "\(detailTab.siteName) — \(detailTab.title)"
        return MediaSource(bundleID: info.bundleID, name: info.name, kind: info.kind,
                           isRunning: true, state: state, hasVideo: true, detail: detail,
                           isBlocked: javaScriptBlocked && state == .unknown)
    }

    func perform(_ command: PlayerCommand) -> ControllerResult {
        guard isRunning else { return .failure(.notRunning(app: info.name)) }

        let candidates: [BrowserTab]
        switch mediaTabs() {
        case .success(let tabs): candidates = tabs
        case .failure(let error): return .failure(error)
        }
        guard !candidates.isEmpty else { return .failure(.noMediaFound(app: info.name)) }

        // Choose the tab: the one playing, else the one we controlled last, else one with media.
        var chosen: BrowserTab?
        var firstWithMedia: BrowserTab?
        for tab in candidates.prefix(probeLimit) {
            switch probe(tab) {
            case .playing:
                chosen = tab
            case .paused:
                if firstWithMedia == nil { firstWithMedia = tab }
            case .unknown:
                if javaScriptBlocked { return .failure(.javaScriptDisabled(app: info.name)) }
            case .none:
                break
            }
            if chosen != nil { break }
        }
        if chosen == nil, let last = lastTab, candidates.contains(where: { $0.isSameTab(as: last) }) {
            chosen = candidates.first { $0.isSameTab(as: last) }
        }
        guard let tab = chosen ?? firstWithMedia ?? candidates.first else {
            return .failure(.noMediaFound(app: info.name))
        }

        switch runJavaScript(Self.script(for: command), in: tab) {
        case .success(let result):
            if result == "none" { return .failure(.noMediaFound(app: info.name)) }
            lastTab = tab
            return .success("\(command.displayName) in \(tab.siteName) → \(result)")
        case .failure(let error):
            return .failure(error)
        }
    }

    // MARK: - Tabs

    /// All tabs whose URL belongs to a known media site, front window first.
    func mediaTabs() -> Result<[BrowserTab], ControllerError> {
        let matcher = matcherProvider()
        return allTabs().map { tabs in tabs.filter { matcher.isMediaSite($0.url) } }
    }

    func allTabs() -> Result<[BrowserTab], ControllerError> {
        // Never trigger a system prompt from a background refresh.
        guard AutomationPermissions.shared.isAuthorized(info.bundleID) else {
            return .failure(.automationDenied(app: info.name))
        }
        switch runner.run(tabListScript) {
        case .success(let descriptor):
            return .success(parseTabs(descriptor))
        case .failure(let error):
            return .failure(ControllerError.from(error, app: info.name))
        }
    }

    private var tabListScript: String {
        switch family {
        case .chromium:
            return AppleScriptRunner.tell(info.bundleID, """
            set res to {}
            repeat with w in windows
            try
            set end of res to {(id of w) as text, id of every tab of w, URL of every tab of w, title of every tab of w}
            end try
            end repeat
            return res
            """)
        case .safari:
            return AppleScriptRunner.tell(info.bundleID, """
            set res to {}
            repeat with w in windows
            try
            set end of res to {(id of w) as text, URL of every tab of w, name of every tab of w}
            end try
            end repeat
            return res
            """)
        }
    }

    private func parseTabs(_ descriptor: NSAppleEventDescriptor) -> [BrowserTab] {
        var tabs: [BrowserTab] = []
        let windowCount = descriptor.numberOfItems
        guard windowCount > 0 else { return [] }
        for w in 1...windowCount {
            guard let window = descriptor.atIndex(w), window.numberOfItems >= 3,
                  let windowID = window.atIndex(1)?.stringValue else { continue }
            let ids: [String?]
            let urls: [String?]
            let titles: [String?]
            switch family {
            case .chromium:
                guard window.numberOfItems >= 4 else { continue }
                ids = Self.strings(window.atIndex(2))
                urls = Self.strings(window.atIndex(3))
                titles = Self.strings(window.atIndex(4))
            case .safari:
                ids = []
                urls = Self.strings(window.atIndex(2))
                titles = Self.strings(window.atIndex(3))
            }
            for (i, url) in urls.enumerated() {
                guard let url = url, !url.isEmpty else { continue }
                let tabID = i < ids.count ? ids[i] : nil
                let title = i < titles.count ? (titles[i] ?? "") : ""
                tabs.append(BrowserTab(windowID: windowID, tabID: tabID, index: i + 1, url: url, title: title))
            }
        }
        return tabs
    }

    private static func strings(_ list: NSAppleEventDescriptor?) -> [String?] {
        guard let list = list, list.numberOfItems > 0 else { return [] }
        return (1...list.numberOfItems).map { list.atIndex($0)?.stringValue }
    }

    // MARK: - JavaScript

    private func probe(_ tab: BrowserTab) -> TabMedia {
        switch runJavaScript(Self.probeJS, in: tab) {
        case .success(let value):
            return TabMedia(rawValue: value) ?? .unknown
        case .failure:
            return .unknown
        }
    }

    private func runJavaScript(_ js: String, in tab: BrowserTab) -> Result<String, ControllerError> {
        let jsLiteral = AppleScriptRunner.quoted(js)
        let windowRef = "window id \(AppleScriptRunner.idLiteral(tab.windowID))"
        let body: String
        switch family {
        case .chromium:
            let tabRef: String
            if let tabID = tab.tabID {
                tabRef = "tab id \(AppleScriptRunner.idLiteral(tabID)) of \(windowRef)"
            } else {
                tabRef = "tab \(tab.index) of \(windowRef)"
            }
            body = "tell \(tabRef) to set jsResult to (execute javascript \(jsLiteral))\nreturn jsResult"
        case .safari:
            body = "set jsResult to (do JavaScript \(jsLiteral) in tab \(tab.index) of \(windowRef))\nreturn jsResult"
        }
        let source = AppleScriptRunner.tell(info.bundleID, timeout: 2, body)
        switch runner.runString(source, cacheCompiled: false) {
        case .success(let value):
            javaScriptBlocked = false
            return .success(value)
        case .failure(let error):
            let mapped = ControllerError.from(error, app: info.name)
            if case .javaScriptDisabled = mapped { javaScriptBlocked = true }
            return .failure(mapped)
        }
    }

    /// Returns 'playing', 'paused' or 'none'.
    static let probeJS = """
    (function(){var m=Array.prototype.slice.call(document.querySelectorAll('video,audio'));\
    if(!m.length)return 'none';\
    for(var i=0;i<m.length;i++){var e=m[i];if(!e.paused&&!e.ended&&e.readyState>2)return 'playing';}\
    return 'paused';})()
    """

    static func script(for command: PlayerCommand) -> String {
        switch command {
        case .playPause: return toggleJS
        case .play: return playJS
        case .pause: return pauseJS
        case .next: return nextJS
        case .previous: return previousJS
        }
    }

    private static let toggleJS = """
    (function(){var m=Array.prototype.slice.call(document.querySelectorAll('video,audio'));\
    if(!m.length)return 'none';\
    var playing=m.filter(function(e){return !e.paused&&!e.ended;});\
    if(playing.length){playing.forEach(function(e){e.pause();});return 'paused';}\
    var t=m.filter(function(e){return e.readyState>0;})[0]||m[0];\
    var r=t.play();if(r&&r.catch){r.catch(function(){});}return 'playing';})()
    """

    private static let playJS = """
    (function(){var m=Array.prototype.slice.call(document.querySelectorAll('video,audio'));\
    if(!m.length)return 'none';\
    var t=m.filter(function(e){return e.readyState>0;})[0]||m[0];\
    var r=t.play();if(r&&r.catch){r.catch(function(){});}return 'playing';})()
    """

    private static let pauseJS = """
    (function(){var m=Array.prototype.slice.call(document.querySelectorAll('video,audio'));\
    if(!m.length)return 'none';m.forEach(function(e){if(!e.paused)e.pause();});return 'paused';})()
    """

    private static let nextJS = """
    (function(){var b=document.querySelector('.ytp-next-button');\
    if(b&&b.offsetParent!==null&&b.getAttribute('aria-disabled')!=='true'){b.click();return 'next';}\
    var v=document.querySelector('video,audio');if(!v)return 'none';\
    var d=isFinite(v.duration)?v.duration:v.currentTime+10;\
    v.currentTime=Math.min(d,v.currentTime+10);return 'seek+10';})()
    """

    private static let previousJS = """
    (function(){var v=document.querySelector('video,audio');\
    var b=document.querySelector('.ytp-prev-button');\
    if(v&&v.currentTime>3&&b){v.currentTime=0;return 'restart';}\
    if(b&&b.offsetParent!==null){b.click();return 'previous';}\
    if(!v)return 'none';v.currentTime=Math.max(0,v.currentTime-10);return 'seek-10';})()
    """
}
