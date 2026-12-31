import Darwin
import Foundation

struct SavedFavoriteItem: Codable, Equatable {
    var name: String
    var path: String?
    var children: [SavedFavoriteItem]?
}

final class FavoriteNode: NSObject {
    let id = UUID()
    let isGroup: Bool
    var url: URL
    var name: String
    let isRoot: Bool
    var groupChildren: [FavoriteNode]
    private let ancestorRealPaths: Set<String>
    private var cachedChildren: [FavoriteNode]?
    private var cachedHasSubfolders: Bool?

    private static let packageExts: Set<String> = [
        "app", "bundle", "pkg", "mpkg", "framework", "xcodeproj", "xcworkspace",
        "playground", "rtfd", "pages", "key", "numbers", "scptd", "appex",
        "plugin", "kext", "photoslibrary", "fcpbundle", "localized"
    ]

    private static func realPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    init(url: URL, isRoot: Bool = false, ancestorRealPaths: Set<String> = []) {
        let cleaned = cleanURL(url)
        self.isGroup = false
        self.url = cleaned
        self.name = folderName(cleaned)
        self.isRoot = isRoot
        self.groupChildren = []
        var visited = ancestorRealPaths
        visited.insert(Self.realPath(cleaned))
        self.ancestorRealPaths = visited
    }

    init(groupName: String, children: [FavoriteNode] = [], isRoot: Bool = true) {
        self.isGroup = true
        self.url = URL(fileURLWithPath: "/")
        self.name = groupName
        self.isRoot = isRoot
        self.groupChildren = children
        self.ancestorRealPaths = []
    }

    private func createsSymlinkCycle(entryPath: String) -> Bool {
        let resolved = Self.realPath(URL(fileURLWithPath: entryPath, isDirectory: true))
        if ancestorRealPaths.contains(resolved) { return true }
        let selfReal = Self.realPath(url)
        if resolved == "/" || selfReal == resolved || selfReal.hasPrefix(resolved + "/") {
            return true
        }
        return false
    }

    var children: [FavoriteNode] {
        if isGroup { return groupChildren }
        return cachedChildren ?? loadChildren()
    }

    var hasSubfolders: Bool {
        if isGroup { return !groupChildren.isEmpty }
        if let cached = cachedHasSubfolders { return cached }
        if let kids = cachedChildren { return !kids.isEmpty }
        guard let dir = opendir(url.path) else {
            cachedHasSubfolders = false
            return false
        }
        defer { closedir(dir) }
        let fd = dirfd(dir)
        let prefix = url.path == "/" ? "/" : url.path + "/"
        while let entry = readdir(dir) {
            let entryName = withUnsafePointer(to: entry.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            if entryName == "." || entryName == ".." || entryName.hasPrefix(".") { continue }
            var st = stat()
            guard fstatat(fd, entryName, &st, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
            if (st.st_mode & S_IFMT) == S_IFLNK {
                if createsSymlinkCycle(entryPath: prefix + entryName) { continue }
                var target = stat()
                guard fstatat(fd, entryName, &target, 0) == 0 else { continue }
                st = target
            }
            if (st.st_mode & S_IFMT) == S_IFDIR {
                let ext = (entryName as NSString).pathExtension.lowercased()
                if !Self.packageExts.contains(ext) {
                    cachedHasSubfolders = true
                    return true
                }
            }
        }
        cachedHasSubfolders = false
        return false
    }

    @discardableResult
    func loadChildren(showHidden: Bool = false) -> [FavoriteNode] {
        if isGroup { return groupChildren }
        guard let dir = opendir(url.path) else {
            cachedChildren = []
            cachedHasSubfolders = false
            return []
        }
        defer { closedir(dir) }
        let fd = dirfd(dir)
        let prefix = url.path == "/" ? "/" : url.path + "/"
        var items = [FavoriteNode]()
        while let entry = readdir(dir) {
            let entryName = withUnsafePointer(to: entry.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            if entryName == "." || entryName == ".." { continue }
            if !showHidden && entryName.hasPrefix(".") { continue }
            var st = stat()
            guard fstatat(fd, entryName, &st, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
            if (st.st_mode & S_IFMT) == S_IFLNK {
                if createsSymlinkCycle(entryPath: prefix + entryName) { continue }
                var target = stat()
                guard fstatat(fd, entryName, &target, 0) == 0 else { continue }
                st = target
            }
            if (st.st_mode & S_IFMT) == S_IFDIR {
                let ext = (entryName as NSString).pathExtension.lowercased()
                if !Self.packageExts.contains(ext) {
                    let childURL = URL(fileURLWithPath: prefix + entryName, isDirectory: true)
                    items.append(FavoriteNode(url: childURL, isRoot: false, ancestorRealPaths: ancestorRealPaths))
                }
            }
        }
        items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        cachedChildren = items
        cachedHasSubfolders = !items.isEmpty
        return items
    }

    func invalidate() {
        if isGroup {
            groupChildren.forEach { $0.invalidate() }
        } else {
            cachedChildren = nil
            cachedHasSubfolders = nil
        }
    }

    func containsDescendant(_ target: FavoriteNode) -> Bool {
        if self === target { return true }
        guard isGroup else { return false }
        return groupChildren.contains { $0.containsDescendant(target) }
    }

    func toSavedItem() -> SavedFavoriteItem {
        if isGroup {
            return SavedFavoriteItem(name: name, path: nil, children: groupChildren.map { $0.toSavedItem() })
        }
        return SavedFavoriteItem(name: name, path: url.path, children: nil)
    }

    static func fromSavedItem(_ item: SavedFavoriteItem, isRoot: Bool) -> FavoriteNode {
        if let path = item.path {
            return FavoriteNode(url: URL(fileURLWithPath: path, isDirectory: true), isRoot: true)
        }
        let kids = (item.children ?? []).map { fromSavedItem($0, isRoot: false) }
        return FavoriteNode(groupName: item.name, children: kids, isRoot: isRoot)
    }
}

final class FavoriteStore {
    private(set) var roots = [FavoriteNode]()

    init(paths: [String]) {
        var seen = Set<String>()
        for path in paths {
            let url = cleanURL(URL(fileURLWithPath: path, isDirectory: true))
            guard !seen.contains(url.path) else { continue }
            seen.insert(url.path)
            roots.append(FavoriteNode(url: url, isRoot: true))
        }
    }

    init(items: [SavedFavoriteItem]) {
        roots = items.map { FavoriteNode.fromSavedItem($0, isRoot: true) }
    }

    static func defaultPaths() -> [String] {
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let candidates = [
            home.appendingPathComponent("Desktop"),
            home.appendingPathComponent("Documents"),
            home.appendingPathComponent("Downloads"),
        ]
        return candidates
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .map { cleanURL($0).path }
    }

    var exportedItems: [SavedFavoriteItem] {
        roots.map { $0.toSavedItem() }
    }

    var exportedPaths: [String] {
        var result = [String]()
        func collect(_ nodes: [FavoriteNode]) {
            for node in nodes {
                if node.isGroup { collect(node.groupChildren) }
                else { result.append(node.url.path) }
            }
        }
        collect(roots)
        return result
    }

    func allGroups() -> [FavoriteNode] {
        var groups = [FavoriteNode]()
        func walk(_ nodes: [FavoriteNode]) {
            for node in nodes where node.isGroup {
                groups.append(node)
                walk(node.groupChildren)
            }
        }
        walk(roots)
        return groups
    }

    func node(by id: UUID) -> FavoriteNode? {
        func find(in nodes: [FavoriteNode]) -> FavoriteNode? {
            for node in nodes {
                if node.id == id { return node }
                if node.isGroup, let found = find(in: node.groupChildren) { return found }
            }
            return nil
        }
        return find(in: roots)
    }

    func contains(_ url: URL) -> Bool {
        let path = cleanURL(url).path
        func check(_ nodes: [FavoriteNode]) -> Bool {
            for node in nodes {
                if node.isGroup {
                    if check(node.groupChildren) { return true }
                } else if node.url.path == path {
                    return true
                }
            }
            return false
        }
        return check(roots)
    }

    @discardableResult
    func createGroup(named rawName: String, parent: FavoriteNode? = nil) -> FavoriteNode? {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let group = FavoriteNode(groupName: trimmed, children: [], isRoot: parent == nil)
        if let parent, parent.isGroup {
            parent.groupChildren.append(group)
        } else {
            roots.insert(group, at: 0)
        }
        return group
    }

    func renameGroup(_ group: FavoriteNode, to rawName: String) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard group.isGroup, !trimmed.isEmpty else { return }
        group.name = trimmed
    }

    @discardableResult
    func add(_ url: URL, to group: FavoriteNode? = nil) -> Bool {
        let cleaned = cleanURL(url)
        if let group, group.isGroup {
            guard !group.groupChildren.contains(where: { !$0.isGroup && $0.url.path == cleaned.path }) else { return false }
            group.groupChildren.append(FavoriteNode(url: cleaned, isRoot: true))
            return true
        }
        guard !roots.contains(where: { !$0.isGroup && $0.url.path == cleaned.path }) else { return false }
        roots.append(FavoriteNode(url: cleaned, isRoot: true))
        return true
    }

    @discardableResult
    func remove(_ url: URL) -> Bool {
        let path = cleanURL(url).path
        func prune(_ nodes: inout [FavoriteNode]) -> Bool {
            let before = nodes.count
            nodes.removeAll { !$0.isGroup && $0.url.path == path }
            var changed = nodes.count != before
            for node in nodes where node.isGroup {
                if prune(&node.groupChildren) { changed = true }
            }
            return changed
        }
        return prune(&roots)
    }

    @discardableResult
    func removeNode(_ target: FavoriteNode) -> Bool {
        func prune(_ nodes: inout [FavoriteNode]) -> Bool {
            if let idx = nodes.firstIndex(where: { $0 === target }) {
                nodes.remove(at: idx)
                return true
            }
            for node in nodes where node.isGroup {
                if prune(&node.groupChildren) { return true }
            }
            return false
        }
        return prune(&roots)
    }

    @discardableResult
    func moveNode(_ node: FavoriteNode, toGroup targetGroup: FavoriteNode?, at index: Int? = nil) -> Bool {
        if let targetGroup {
            guard targetGroup.isGroup, !node.containsDescendant(targetGroup) else { return false }
        }
        guard removeNode(node) else { return false }
        if let targetGroup {
            let insertAt = min(max(0, index ?? targetGroup.groupChildren.count), targetGroup.groupChildren.count)
            targetGroup.groupChildren.insert(node, at: insertAt)
        } else {
            let insertAt = min(max(0, index ?? roots.count), roots.count)
            roots.insert(node, at: insertAt)
        }
        return true
    }

    func refreshAll() {
        roots.forEach { $0.invalidate() }
    }
}
