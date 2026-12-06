import Foundation

enum SessionID: Hashable {
    case finder(pid: Int32, window: Int32)
    case desk(UUID)

    var finderKey: String? {
        guard case let .finder(pid, window) = self else { return nil }
        return "\(pid)/\(window)"
    }
}

struct FinderWindow: Equatable {
    let number: Int32
    let title: String
    let folder: URL?
}

struct FolderSession: Equatable {
    let id: SessionID
    var name: String
    var folder: URL?
    let opened: Int
    var isFinderLive: Bool = false
}

struct SavedSessionSnapshot: Codable, Equatable {
    let path: String
    let name: String
    let opened: Int
}

func cleanURL(_ url: URL) -> URL {
    URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: false)
}

func folderName(_ url: URL) -> String {
    url.path == "/" ? "/" : url.lastPathComponent
}

func ancestors(of url: URL) -> [URL] {
    var here = cleanURL(url)
    var trail = [here]
    while here.path != "/" {
        let parent = cleanURL(here.deletingLastPathComponent())
        guard parent.path != here.path else { break }
        trail.append(parent)
        here = parent
    }
    return trail.reversed()
}

final class DeskState {
    private var sessions = [SessionID: FolderSession]()
    private var visits = [SessionID]()
    private var lastViewed = [SessionID: Int]()
    private var backStacks = [SessionID: [URL]]()
    private var forwardStacks = [SessionID: [URL]]()
    private var pinned = Set<String>()
    private var dismissedFinderKeys = Set<String>()
    private var sequence: Int
    private var initialRanks: [String: Int]
    private var firstFinderSnapshot = true
    private(set) var selected: SessionID?

    init(finderRanks: [String: Int] = [:], pinnedPaths: [String] = [], savedSessions: [SavedSessionSnapshot] = []) {
        initialRanks = finderRanks
        pinned = Set(pinnedPaths.map { cleanURL(URL(fileURLWithPath: $0)).path })
        var maxSeq = finderRanks.values.max() ?? 0
        var seenPaths = Set<String>()
        for snap in savedSessions {
            let url = cleanURL(URL(fileURLWithPath: snap.path))
            guard !seenPaths.contains(url.path) else { continue }
            seenPaths.insert(url.path)
            let id = SessionID.desk(UUID())
            let rank = max(1, snap.opened)
            sessions[id] = FolderSession(id: id, name: snap.name.isEmpty ? folderName(url) : snap.name,
                                         folder: url, opened: rank, isFinderLive: false)
            if rank > maxSeq { maxSeq = rank }
        }
        sequence = maxSeq
        repairSelection()
    }

    var savedSessions: [SavedSessionSnapshot] {
        sorted.compactMap { session in
            guard let folder = session.folder else { return nil }
            return SavedSessionSnapshot(path: folder.path, name: session.name, opened: session.opened)
        }
    }

    private func pinKey(for session: FolderSession) -> String {
        if let folder = session.folder { return cleanURL(folder).path }
        return session.id.finderKey ?? "desk/\(session.opened)"
    }

    func isPinned(_ id: SessionID) -> Bool {
        guard let session = sessions[id] else { return false }
        return pinned.contains(pinKey(for: session))
    }

    func togglePin(_ id: SessionID) {
        guard let session = sessions[id] else { return }
        let key = pinKey(for: session)
        if pinned.contains(key) { pinned.remove(key) }
        else { pinned.insert(key) }
    }

    var pinnedPaths: [String] {
        pinned.filter { $0.hasPrefix("/") }.sorted()
    }

    var sorted: [FolderSession] {
        sessions.values.sorted { a, b in
            let pa = pinned.contains(pinKey(for: a))
            let pb = pinned.contains(pinKey(for: b))
            if pa != pb { return pa }
            return a.opened > b.opened
        }
    }
    var byLastView: [FolderSession] {
        sessions.values.sorted { a, b in
            let pa = pinned.contains(pinKey(for: a))
            let pb = pinned.contains(pinKey(for: b))
            if pa != pb { return pa }
            return (lastViewed[a.id] ?? a.opened) > (lastViewed[b.id] ?? b.opened)
        }
    }
    var current: FolderSession? { selected.flatMap { sessions[$0] } }
    var previous: SessionID? { visits.first { $0 != selected && sessions[$0] != nil } }
    var finderRanks: [String: Int] {
        Dictionary(uniqueKeysWithValues: sessions.values.compactMap { session in
            session.id.finderKey.map { ($0, session.opened) }
        })
    }

    func nextRank() -> Int {
        sequence += 1
        return sequence
    }

    private func migrateMetadata(from oldID: SessionID, to newID: SessionID) {
        if let viewed = lastViewed.removeValue(forKey: oldID) { lastViewed[newID] = viewed }
        if let back = backStacks.removeValue(forKey: oldID) { backStacks[newID] = back }
        if let fwd = forwardStacks.removeValue(forKey: oldID) { forwardStacks[newID] = fwd }
        visits = visits.map { $0 == oldID ? newID : $0 }
        if selected == oldID { selected = newID }
    }

    // Finder enumerates existing windows front to back. For a first snapshot this
    // is the best initial order available. Later snapshots only rank new windows.
    func sync(_ windows: [FinderWindow], pid: Int32) {
        let activeKeys = Set(windows.map { "\(pid)/\($0.number)" })
        dismissedFinderKeys = dismissedFinderKeys.intersection(activeKeys)

        if firstFinderSnapshot {
            var rank = initialRanks.values.max() ?? 0
            let unknown = windows.reversed().filter { initialRanks["\(pid)/\($0.number)"] == nil }
            // A cold CLI request can arrive before the first Finder reply. All
            // initially observed Finder windows were already open at that point.
            for session in Array(sessions.values) where session.id.finderKey == nil {
                sessions[session.id] = FolderSession(id: session.id, name: session.name,
                    folder: session.folder, opened: session.opened + unknown.count, isFinderLive: false)
                if let viewed = lastViewed[session.id] { lastViewed[session.id] = viewed + unknown.count }
            }
            for window in unknown {
                rank += 1
                initialRanks["\(pid)/\(window.number)"] = rank
            }
            sequence += unknown.count
            firstFinderSnapshot = false
        }
        var live = Set<SessionID>()
        for window in windows.reversed() {
            let key = "\(pid)/\(window.number)"
            if dismissedFinderKeys.contains(key) { continue }
            let id = SessionID.finder(pid: pid, window: window.number)
            let folder = window.folder.map(cleanURL)
            var rank = sessions[id]?.opened ?? id.finderKey.flatMap { initialRanks[$0] }
            if sessions[id] == nil, let path = folder?.path,
               let reusable = sessions.values.first(where: { !$0.isFinderLive && $0.folder?.path == path }) {
                rank = reusable.opened
                sessions.removeValue(forKey: reusable.id)
                migrateMetadata(from: reusable.id, to: id)
            }
            let finalRank = rank ?? nextRank()
            sessions[id] = FolderSession(id: id, name: window.title, folder: folder, opened: finalRank, isFinderLive: true)
            live.insert(id)
        }
        initialRanks.removeAll()
        let livePaths = Set(live.compactMap { sessions[$0]?.folder?.path })
        for id in Array(sessions.keys) where id.finderKey != nil && !live.contains(id) {
            guard let old = sessions.removeValue(forKey: id) else { continue }
            // Keep folder-backed closed Finder windows in the list as retained sessions
            // unless another live Finder window already represents the exact same folder.
            if let folder = old.folder, !livePaths.contains(folder.path) {
                let retainedID = SessionID.desk(UUID())
                sessions[retainedID] = FolderSession(id: retainedID, name: old.name,
                                                     folder: folder, opened: old.opened, isFinderLive: false)
                migrateMetadata(from: id, to: retainedID)
            }
        }
        repairSelection()
    }

    private func repairSelection() {
        visits.removeAll { sessions[$0] == nil }
        lastViewed = lastViewed.filter { sessions[$0.key] != nil }
        backStacks = backStacks.filter { sessions[$0.key] != nil }
        forwardStacks = forwardStacks.filter { sessions[$0.key] != nil }
        if let selected, sessions[selected] != nil { return }
        selected = nil
        if let fallback = visits.first ?? sorted.first?.id { select(fallback) }
    }

    func clearUnavailableFinder() {
        for id in Array(sessions.keys) where id.finderKey != nil { sessions.removeValue(forKey: id) }
        repairSelection()
    }

    func select(_ id: SessionID) {
        guard sessions[id] != nil, selected != id else { return }
        selected = id
        recordVisit(id)
    }

    func observeExternalFocus(_ id: SessionID) {
        guard sessions[id] != nil, selected != id else { return }
        recordVisit(id)
    }

    private func recordVisit(_ id: SessionID) {
        lastViewed[id] = nextRank()
        visits.removeAll { $0 == id }
        visits.insert(id, at: 0)
    }

    @discardableResult
    func open(_ rawURL: URL) -> SessionID {
        let url = cleanURL(rawURL)
        if let existing = sorted.first(where: { $0.folder?.path == url.path }) {
            select(existing.id)
            return existing.id
        }
        let id = SessionID.desk(UUID())
        sessions[id] = FolderSession(id: id, name: folderName(url), folder: url, opened: nextRank())
        select(id)
        return id
    }

    func canGoBack(_ id: SessionID) -> Bool { !(backStacks[id]?.isEmpty ?? true) }
    func canGoForward(_ id: SessionID) -> Bool { !(forwardStacks[id]?.isEmpty ?? true) }

    func navigate(_ id: SessionID, to rawURL: URL, recordHistory: Bool = true) {
        let url = cleanURL(rawURL)
        if recordHistory, let currentFolder = sessions[id]?.folder, currentFolder.path != url.path {
            backStacks[id, default: []].append(currentFolder)
            forwardStacks[id] = []
        }
        sessions[id]?.folder = url
        sessions[id]?.name = folderName(url)
    }

    @discardableResult
    func goBack(_ id: SessionID) -> URL? {
        guard var stack = backStacks[id], let previous = stack.popLast() else { return nil }
        backStacks[id] = stack
        if let currentFolder = sessions[id]?.folder {
            forwardStacks[id, default: []].append(currentFolder)
        }
        sessions[id]?.folder = previous
        sessions[id]?.name = folderName(previous)
        return previous
    }

    @discardableResult
    func goForward(_ id: SessionID) -> URL? {
        guard var stack = forwardStacks[id], let next = stack.popLast() else { return nil }
        forwardStacks[id] = stack
        if let currentFolder = sessions[id]?.folder {
            backStacks[id, default: []].append(currentFolder)
        }
        sessions[id]?.folder = next
        sessions[id]?.name = folderName(next)
        return next
    }

    func closeLocal(_ id: SessionID) {
        guard case .desk = id else { return }
        sessions.removeValue(forKey: id)
        repairSelection()
    }

    func removeSession(_ id: SessionID) {
        if let key = id.finderKey { dismissedFinderKeys.insert(key) }
        sessions.removeValue(forKey: id)
        repairSelection()
    }

    func clearClosedSessions() {
        for (id, session) in Array(sessions) {
            if !session.isFinderLive && !isPinned(id) {
                sessions.removeValue(forKey: id)
            }
        }
        repairSelection()
    }
}
