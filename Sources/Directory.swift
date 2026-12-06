import AppKit
import Darwin
import UniformTypeIdentifiers

enum FileSortKey: String {
    case name
    case modified
    case size
}

struct FileRow {
    let url: URL
    let name: String
    let directory: Bool
    let modified: Date?
    let bytes: Int?
    let type: UTType?
    let canThumbnail: Bool

    var kind: String {
        if directory { return "폴더" }
        let ext = url.pathExtension.uppercased()
        if ext == "MD" || ext == "MARKDOWN" { return "MD 마크다운" }
        if type?.conforms(to: .json) == true || ext == "JSON" { return "JSON 데이터" }
        if type?.conforms(to: .applicationBundle) == true || type?.conforms(to: .application) == true { return "응용 프로그램" }
        let family: String?
        if type?.conforms(to: .image) == true { family = "이미지" }
        else if type?.conforms(to: .movie) == true { family = "동영상" }
        else if type?.conforms(to: .audio) == true { family = "오디오" }
        else if type?.conforms(to: .pdf) == true { family = "문서" }
        else if type?.conforms(to: .archive) == true || ["ZIP", "TAR", "GZ", "TGZ", "7Z", "RAR", "XZ"].contains(ext) { family = "압축 파일" }
        else if type?.conforms(to: .sourceCode) == true { family = "소스 코드" }
        else if type?.conforms(to: .text) == true { family = "텍스트" }
        else { family = nil }
        if let family { return ext.isEmpty ? family : "\(ext) \(family)" }
        return type?.localizedDescription ?? (ext.isEmpty ? "파일" : "\(ext) 파일")
    }

    static func summary(total: [FileRow], selected: [FileRow]) -> String {
        if !selected.isEmpty {
            let selBytes = selected.reduce(Int64(0)) { $0 + Int64($1.bytes ?? 0) }
            let sizePart = selBytes > 0 ? " · " + ByteCountFormatter.string(fromByteCount: selBytes, countStyle: .file) : ""
            return "\(selected.count.formatted())개 선택됨\(sizePart) / 전체 \(total.count.formatted())개"
        }
        if total.isEmpty { return "빈 폴더" }
        let dirs = total.reduce(0) { $0 + ($1.directory ? 1 : 0) }
        let files = total.count - dirs
        let bytes = total.reduce(Int64(0)) { $0 + Int64($1.directory ? 0 : ($1.bytes ?? 0)) }
        let sizeText = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        if dirs > 0 && files > 0 {
            return "\(total.count.formatted())개 항목 (폴더 \(dirs.formatted()), 파일 \(files.formatted()) · \(sizeText))"
        }
        if dirs == total.count {
            return "\(total.count.formatted())개 폴더"
        }
        return "\(total.count.formatted())개 항목 · \(sizeText)"
    }

    private static let packageExtensions: Set<String> = [
        "app", "bundle", "pkg", "mpkg", "framework", "xcodeproj", "xcworkspace",
        "playground", "rtfd", "pages", "key", "numbers", "scptd", "appex",
        "plugin", "kext", "photoslibrary", "fcpbundle", "localized"
    ]

    private static func fileExtensionLowercased(_ name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "" }
        let after = name.index(after: dot)
        guard after < name.endIndex else { return "" }
        return name[after...].lowercased()
    }

    private static func fastNaturalCompare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        if lhs.utf8.allSatisfy({ $0 < 128 }) && rhs.utf8.allSatisfy({ $0 < 128 }) {
            let a = Array(lhs.utf8)
            let b = Array(rhs.utf8)
            var i = 0
            var j = 0
            while i < a.count && j < b.count {
                let ca = a[i]
                let cb = b[j]
                if ca >= 48 && ca <= 57 && cb >= 48 && cb <= 57 {
                    var iEnd = i
                    while iEnd < a.count && a[iEnd] >= 48 && a[iEnd] <= 57 { iEnd += 1 }
                    var jEnd = j
                    while jEnd < b.count && b[jEnd] >= 48 && b[jEnd] <= 57 { jEnd += 1 }
                    var iSig = i
                    while iSig < iEnd && a[iSig] == 48 { iSig += 1 }
                    var jSig = j
                    while jSig < jEnd && b[jSig] == 48 { jSig += 1 }
                    let lenA = iEnd - iSig
                    let lenB = jEnd - jSig
                    if lenA != lenB { return lenA < lenB ? .orderedAscending : .orderedDescending }
                    for k in 0..<lenA {
                        if a[iSig + k] != b[jSig + k] {
                            return a[iSig + k] < b[jSig + k] ? .orderedAscending : .orderedDescending
                        }
                    }
                    if (iEnd - i) != (jEnd - j) {
                        return (iEnd - i) < (jEnd - j) ? .orderedAscending : .orderedDescending
                    }
                    i = iEnd
                    j = jEnd
                } else {
                    let la = (ca >= 65 && ca <= 90) ? ca + 32 : ca
                    let lb = (cb >= 65 && cb <= 90) ? cb + 32 : cb
                    if la != lb { return la < lb ? .orderedAscending : .orderedDescending }
                    i += 1
                    j += 1
                }
            }
            if a.count != b.count { return a.count < b.count ? .orderedAscending : .orderedDescending }
            return .orderedSame
        }
        return lhs.localizedStandardCompare(rhs)
    }

    static func read(_ folder: URL, reveal: URL?, showHidden: Bool = false) throws -> [FileRow] {
        let folderPath = folder.path
        guard let dir = opendir(folderPath) else {
            let err = errno
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err),
                          userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(err))])
        }
        defer { closedir(dir) }

        let dirFD = dirfd(dir)
        let prefix = folderPath == "/" ? "/" : folderPath + "/"
        let isCloud = folderPath.contains("/Library/Mobile Documents/") || folderPath.contains("/Library/CloudStorage/")
        let revealName: String?
        if let reveal, cleanURL(reveal.deletingLastPathComponent()).path == cleanURL(folder).path {
            revealName = reveal.lastPathComponent
        } else {
            revealName = nil
        }

        var typeCache = [String: UTType]()
        typeCache.reserveCapacity(32)
        var rows = [FileRow]()
        rows.reserveCapacity(128)
        var sawReveal = false

        func makeRow(name: String, st rawStat: stat, ok: Bool) -> FileRow {
            let mode = rawStat.st_mode & S_IFMT
            let isDir = ok && mode == S_IFDIR
            let isReg = ok && mode == S_IFREG
            let ext = fileExtensionLowercased(name)
            let directory = isDir && !packageExtensions.contains(ext)
            let url = URL(fileURLWithPath: prefix + name, isDirectory: directory)
            let modified: Date? = ok
                ? Date(timeIntervalSince1970: Double(rawStat.st_mtimespec.tv_sec) + Double(rawStat.st_mtimespec.tv_nsec) * 1e-9)
                : nil
            let bytes: Int? = isReg ? Int(rawStat.st_size) : nil
            let utType: UTType?
            if directory {
                utType = .folder
            } else if ext.isEmpty {
                utType = nil
            } else if let cached = typeCache[ext] {
                utType = cached
            } else if let resolved = UTType(filenameExtension: ext) {
                typeCache[ext] = resolved
                utType = resolved
            } else {
                utType = nil
            }
            var canThumb = isReg
            if canThumb && isCloud {
                let vals = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
                if vals?.ubiquitousItemDownloadingStatus == .notDownloaded { canThumb = false }
            }
            return FileRow(url: url, name: name, directory: directory,
                           modified: modified, bytes: bytes, type: utType, canThumbnail: canThumb)
        }

        while let entry = readdir(dir) {
            let name = withUnsafePointer(to: entry.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            if name == "." || name == ".." { continue }
            let isTargetReveal = (revealName != nil && name == revealName)
            if !showHidden && name.hasPrefix(".") && !isTargetReveal { continue }
            if isTargetReveal { sawReveal = true }

            var st = stat()
            var ok = fstatat(dirFD, name, &st, AT_SYMLINK_NOFOLLOW) == 0
            if ok && (st.st_mode & S_IFMT) == S_IFLNK {
                var target = stat()
                if fstatat(dirFD, name, &target, 0) == 0 { st = target }
                else { ok = false }
            }
            rows.append(makeRow(name: name, st: st, ok: ok))
        }

        if let reveal, let targetName = revealName, !sawReveal {
            var st = stat()
            if lstat(reveal.path, &st) == 0 {
                var ok = true
                if (st.st_mode & S_IFMT) == S_IFLNK {
                    var target = stat()
                    if stat(reveal.path, &target) == 0 { st = target }
                    else { ok = false }
                }
                rows.append(makeRow(name: targetName, st: st, ok: ok))
            }
        }

        return FileRow.sort(rows, by: .name, ascending: true)
    }

    static func sort(_ rows: [FileRow], by key: FileSortKey, ascending: Bool, foldersFirst: Bool = true) -> [FileRow] {
        rows.sorted { a, b in
            if foldersFirst && a.directory != b.directory { return a.directory }
            let ordered: ComparisonResult
            switch key {
            case .name:
                ordered = fastNaturalCompare(a.name, b.name)
            case .modified:
                let da = a.modified ?? .distantPast
                let db = b.modified ?? .distantPast
                if da != db { ordered = da < db ? .orderedAscending : .orderedDescending }
                else { ordered = fastNaturalCompare(a.name, b.name) }
            case .size:
                let sa = a.bytes ?? -1
                let sb = b.bytes ?? -1
                if sa != sb { ordered = sa < sb ? .orderedAscending : .orderedDescending }
                else { ordered = fastNaturalCompare(a.name, b.name) }
            }
            return ascending ? (ordered == .orderedAscending) : (ordered == .orderedDescending)
        }
    }

    static func filter(_ rows: [FileRow], query: String) -> [FileRow] {
        let tokens = query
            .precomposedStringWithCanonicalMapping
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard !tokens.isEmpty else { return rows }
        return rows.filter { row in
            let haystack = (row.name + " " + row.kind)
                .precomposedStringWithCanonicalMapping
                .lowercased()
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }
}

final class FolderWatch {
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?

    func replace(_ folder: URL?, onChange: @escaping () -> Void) {
        source?.cancel()
        source = nil
        pending?.cancel()
        guard let folder else { return }
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let watch = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .attrib, .revoke], queue: .main)
        watch.setCancelHandler { close(fd) }
        watch.setEventHandler { [weak self] in
            self?.pending?.cancel()
            let item = DispatchWorkItem(block: onChange)
            self?.pending = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: item)
        }
        source = watch
        watch.resume()
    }

    deinit { pending?.cancel(); source?.cancel() }
}
