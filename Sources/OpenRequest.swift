import Foundation

enum OpenRequest: Equatable {
    case open(URL), reveal(URL), previous

    static func parseAll(_ urls: [URL]) -> [OpenRequest] {
        urls.compactMap(parse)
    }

    static func parse(_ url: URL) -> OpenRequest? {
        if url.isFileURL { return .open(url) }
        guard url.scheme?.lowercased() == "finderdesk", let host = url.host?.lowercased() else { return nil }
        if host == "previous" { return .previous }
        guard let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "path" })?.value, path.hasPrefix("/"), !path.contains("\0") else { return nil }
        let file = URL(fileURLWithPath: path)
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
        return parts.url!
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
