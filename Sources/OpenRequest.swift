import Foundation

enum OpenRequest: Equatable {
    case open(URL), reveal(URL), previous

    private static func isBlockedSystemPath(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.path
        return p == "/dev" || p.hasPrefix("/dev/")
    }

    static func parseAll(_ urls: [URL]) -> [OpenRequest] {
        urls.compactMap(parse)
    }

    static func parse(_ url: URL) -> OpenRequest? {
        if url.isFileURL {
            guard !url.path.contains("\0"), !isBlockedSystemPath(url) else { return nil }
            return .open(url.standardizedFileURL)
        }
        guard url.scheme?.lowercased() == "finderdesk", let host = url.host?.lowercased() else { return nil }
        if host == "previous" { return .previous }
        guard let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "path" })?.value,
            path.hasPrefix("/"),
            !path.contains("\0"),
            !path.contains("\n"),
            !path.contains("\r") else { return nil }
        let file = URL(fileURLWithPath: path).standardizedFileURL
        guard !isBlockedSystemPath(file) else { return nil }
        switch host {
        case "open": return .open(file)
        case "reveal": return .reveal(file)
        default: return nil
        }
    }

    var link: URL {
        var parts = URLComponents()
        parts.scheme = "finderdesk"
        switch self {
        case .previous:
            parts.host = "previous"
        case let .open(url):
            parts.host = "open"
            parts.queryItems = [URLQueryItem(name: "path", value: url.path)]
        case let .reveal(url):
            parts.host = "reveal"
            parts.queryItems = [URLQueryItem(name: "path", value: url.path)]
        }
        if let built = parts.url { return built }
        var fallback = URLComponents()
        fallback.scheme = "finderdesk"
        fallback.host = "previous"
        return fallback.url!
    }

    // A document sent to the app is selected in its folder. Only a user's
    // explicit double-click inside the browser launches a document.
    func destination() throws -> (folder: URL, selection: URL?)? {
        let url: URL
        let reveal: Bool
        switch self {
        case .previous: return nil
        case let .open(file): (url, reveal) = (file.standardizedFileURL, false)
        case let .reveal(file): (url, reveal) = (file.standardizedFileURL, true)
        }
        guard !Self.isBlockedSystemPath(url) else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError,
                          userInfo: [NSLocalizedDescriptionKey: "허용되지 않는 시스템 경로입니다. \(url.path)"])
        }
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory)
                || (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil else {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError,
                          userInfo: [NSLocalizedDescriptionKey: "경로를 찾을 수 없습니다. \(url.path)"])
        }
        if url.path == "/" || (directory.boolValue && !reveal) { return (url, nil) }
        return (url.deletingLastPathComponent(), url)
    }
}
