import AppKit

let favoriteNodePasteboardType = NSPasteboard.PasteboardType("local.finderdesk.favorite-node")

final class WorkspaceController: NSWindowController, NSWindowDelegate {
    let state: DeskState
    let favorites: FavoriteStore
    let autoRaise: AutoRaisePolicy
    var alwaysOnTop: Bool = false
    let sessionTable = BrowserTable()
    let favoriteOutline = NSOutlineView()
    let pathTable = BrowserTable()
    let fileTable = BrowserTable()
    weak var focusedTable: BrowserTable?
    let scope = NSSegmentedControl(labels: ["전체", "Finder만"], trackingMode: .selectOne, target: nil, action: nil)
    let sortOrder = NSPopUpButton(frame: .zero, pullsDown: false)
    let accessButton = NSButton(title: "Finder 연결", target: nil, action: nil)
    let status = caption("Finder 연결 확인 중…", size: 11)
    let folderTitle = caption("폴더를 여세요", size: 22, weight: .semibold)
    let pathLabel = caption("", size: 12)
    let searchField = NSSearchField()
    let fileStatus = caption("", size: 11)
    var visibleSessions = [FolderSession]()
    var trail = [URL]()
    var allFiles = [FileRow]()
    var files = [FileRow]()
    var fileSortKey: FileSortKey
    var fileSortAscending: Bool
    var showHiddenFiles: Bool
    var rendering = false
    var previewWindow: FilePreviewPanel?
    private var displayed: FolderSession?
    private var loadToken = UUID()
    private var pendingReveal: URL?
    private let watch = FolderWatch()
    private let finderQueue = DispatchQueue(label: "local.finderdesk.finder", qos: .userInitiated)
    private var polling = false
    private var pendingRaiseOnFront = false
    private var initialFinderRead = false
    private var launchRequests = [OpenRequest]()
    private var timer: Timer?
    private var frontFinder: SessionID?
    private var permission: OSStatus?
    private var savedRanks: [String: Int]
    private var savedSnapshots: [SavedSessionSnapshot] = []
    private let dateFormat: DateFormatter = {
        let date = DateFormatter()
        date.dateStyle = .short
        date.timeStyle = .none
        return date
    }()
    var active: FolderSession? {
        guard let current = state.current else { return nil }
        return scope.selectedSegment == 1 && current.id.finderKey == nil ? nil : current
    }

    init() {
        let ranks = (UserDefaults.standard.dictionary(forKey: "FinderOpenOrder") as? [String: Int]) ?? [:]
        let pins = UserDefaults.standard.stringArray(forKey: "PinnedFolderPaths") ?? []
        let loadedSnapshots: [SavedSessionSnapshot]
        if let data = UserDefaults.standard.data(forKey: "SavedSessionSnapshots"),
           let decoded = try? JSONDecoder().decode([SavedSessionSnapshot].self, from: data) {
            loadedSnapshots = decoded
        } else {
            loadedSnapshots = []
        }
        savedRanks = ranks
        savedSnapshots = loadedSnapshots
        state = DeskState(finderRanks: ranks, pinnedPaths: pins, savedSessions: loadedSnapshots)
        if let treeData = UserDefaults.standard.data(forKey: "FavoriteTreeItems"),
           let decodedTree = try? JSONDecoder().decode([SavedFavoriteItem].self, from: treeData) {
            favorites = FavoriteStore(items: decodedTree)
        } else {
            let favPaths = UserDefaults.standard.stringArray(forKey: "FavoriteFolderPaths") ?? FavoriteStore.defaultPaths()
            favorites = FavoriteStore(paths: favPaths)
        }
        let autoRaiseEnabled = UserDefaults.standard.object(forKey: "AutoRaiseOnFinder") as? Bool ?? true
        autoRaise = AutoRaisePolicy(isEnabled: autoRaiseEnabled)
        alwaysOnTop = UserDefaults.standard.bool(forKey: "AlwaysOnTop")
        fileSortKey = UserDefaults.standard.string(forKey: "FileSortKey").flatMap(FileSortKey.init) ?? .name
        fileSortAscending = UserDefaults.standard.object(forKey: "FileSortAscending") as? Bool ?? true
        showHiddenFiles = UserDefaults.standard.bool(forKey: "ShowHiddenFiles")
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 1060, height: 635),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init(window: window)
        if UserDefaults.standard.string(forKey: "NSWindow Frame FinderDesk.MainFrame") == nil { window.center() }
        buildLayout()
        render()
    }
    required init?(coder: NSCoder) { fatalError() }

    func startSync() {
        if alwaysOnTop { window?.level = .floating }
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleAppActivation(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        poll()
        timer = .scheduledTimer(withTimeInterval: 1.7, repeats: true) { [weak self] _ in self?.poll() }
        timer?.tolerance = 0.35
    }

    deinit {
        timer?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc func handleAppActivation(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        guard autoRaise.shouldRaiseOnAppActivation(bundleID: app?.bundleIdentifier) else { return }
        poll(raiseOnFront: true)
    }

    func bringToFrontAboveFinder() {
        showWindow(nil)
        window?.deminiaturize(nil)
        let keepFloating = alwaysOnTop
        if !keepFloating { window?.level = .floating }
        window?.orderFrontRegardless()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if !keepFloating {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self, !self.alwaysOnTop else { return }
                self.window?.level = .normal
            }
        }
    }

    func show() {
        showWindow(nil)
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private var finderPID: Int32? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier
    }

    func poll(ask: Bool = false, raiseOnFront: Bool = false) {
        if raiseOnFront { pendingRaiseOnFront = true }
        guard !polling else { return }
        guard let pid = finderPID else {
            state.sync([], pid: 0)
            setStatus("Finder가 실행 중이지 않습니다.", access: nil)
            render()
            finishInitialFinderRead()
            return
        }
        polling = true
        finderQueue.async { [weak self] in
            let access = FinderBridge.permission(pid: pid, ask: ask)
            let result: Result<[FinderWindow], Error>? = access == noErr
                ? Result { try FinderBridge.snapshot(pid: pid) } : nil
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let wantsRaise = self.pendingRaiseOnFront
                self.pendingRaiseOnFront = false
                self.polling = false
                self.permission = access
                guard self.finderPID == pid else { self.poll(); return }
                if let result {
                    switch result {
                    case let .success(rows):
                        self.state.sync(rows, pid: pid)
                        let ranks = self.state.finderRanks
                        if ranks != self.savedRanks {
                            UserDefaults.standard.set(ranks, forKey: "FinderOpenOrder")
                            self.savedRanks = ranks
                        }
                        let finderActive = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder"
                        let front = rows.first.map { SessionID.finder(pid: pid, window: $0.number) }
                        let hasNewWindow = self.autoRaise.detectNewWindow(currentWindowIDs: rows.map(\.number))
                        if finderActive, let front, front != self.frontFinder, self.previewWindow?.isVisible != true {
                            self.state.observeExternalFocus(front)
                        }
                        if finderActive { self.frontFinder = front }
                        let shouldRaise = (wantsRaise || (hasNewWindow && self.autoRaise.isEnabled && !self.autoRaise.isSuppressed()))
                            && !rows.isEmpty
                        if shouldRaise, let front {
                            self.state.select(front)
                            self.render()
                            self.bringToFrontAboveFinder()
                        }
                        self.setStatus("Finder 창 \(rows.count)개", access: nil)
                    case let .failure(error):
                        self.setStatus(error.localizedDescription, access: nil)
                    }
                } else {
                    self.state.clearUnavailableFinder()
                    let denied = access == -1743
                    self.setStatus("실제 Finder 창을 보려면 자동화 접근을 허용하세요.", access: denied ? "자동화 설정 열기" : "Finder 연결")
                }
                self.render()
                self.finishInitialFinderRead()
            }
        }
    }

    private func setStatus(_ text: String, access: String?) {
        if status.stringValue != text { status.stringValue = text }
        if let access { accessButton.title = access }
        accessButton.isHidden = access == nil
    }

    // Launch Services may deliver open URLs before applicationDidFinishLaunching.
    // Resolve the first real-window snapshot before deciding to create a local row.
    func receive(_ request: OpenRequest) {
        if initialFinderRead { handle(request) }
        else { launchRequests.append(request) }
    }

    private func finishInitialFinderRead() {
        guard !initialFinderRead else { return }
        initialFinderRead = true
        let requests = launchRequests
        launchRequests.removeAll()
        requests.forEach(handle)
    }

    @objc func connectFinder(_ sender: Any?) {
        if permission == -1743 {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                NSWorkspace.shared.open(url)
            }
        } else if polling {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.connectFinder(nil) }
        } else {
            setStatus("macOS의 Finder 접근 요청을 확인하세요.", access: nil)
            poll(ask: true)
        }
    }

    @objc func changeScope(_ sender: Any?) {
        if scope.selectedSegment == 1, state.current?.id.finderKey == nil,
           let first = state.sorted.first(where: { $0.id.finderKey != nil }) { state.select(first.id) }
        render()
    }

    @objc func changeSort(_ sender: Any?) {
        UserDefaults.standard.set(sortOrder.indexOfSelectedItem == 1, forKey: "SortByLastView")
        render()
    }

    func render() {
        rendering = true
        let ordered = sortOrder.indexOfSelectedItem == 1 ? state.byLastView : state.sorted
        let candidates = ordered.filter { scope.selectedSegment == 0 || $0.id.finderKey != nil }
        if candidates != visibleSessions {
            visibleSessions = candidates
            sessionTable.reloadData()
            persistSessions()
        }
        if let row = visibleSessions.firstIndex(where: { $0.id == active?.id }) {
            if sessionTable.selectedRow != row {
                sessionTable.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                sessionTable.scrollRowToVisible(row)
            }
        } else { sessionTable.deselectAll(nil) }
        let next = active
        if next != displayed {
            displayed = next
            pendingReveal = nil
            folderTitle.stringValue = next?.name ?? "폴더를 여세요"
            pathLabel.stringValue = next?.folder?.path ?? ""
            pathLabel.toolTip = next?.folder?.path
            trail = next?.folder.map(ancestors) ?? []
            pathTable.reloadData()
            if !trail.isEmpty {
                pathTable.selectRowIndexes(IndexSet(integer: trail.count - 1), byExtendingSelection: false)
                pathTable.scrollRowToVisible(trail.count - 1)
            }
            Thumbnails.shared.cancelAll()
            allFiles = []
            files = []
            if !searchField.stringValue.isEmpty { searchField.stringValue = "" }
            fileTable.reloadData()
            fileTable.deselectAll(nil)
            window?.title = next.map { "\($0.name) — FinderDesk" } ?? "FinderDesk"
            watch.replace(next?.folder) { [weak self] in self?.loadFiles() }
            loadFiles()
        } else if next == nil {
            fileStatus.stringValue = scope.selectedSegment == 1 ? "표시할 Finder 창이 없습니다." : "⌘O로 폴더를 열 수 있습니다."
        }
        rendering = false
        updateTools()
    }

    func loadFiles(select target: URL? = nil) {
        let token = UUID()
        loadToken = token
        guard let folder = active?.folder else {
            fileStatus.stringValue = active == nil ? "표시할 폴더가 없습니다." : "Finder 가상 위치입니다. 원래 창은 왼쪽 목록에서 두 번 클릭해 여세요."
            return
        }
        if let target { pendingReveal = target }
        let wanted = pendingReveal
        let retained = Set(fileTable.selectedRowIndexes.compactMap { files.indices.contains($0) ? files[$0].url.path : nil })
        let includeHidden = showHiddenFiles
        if files.isEmpty { fileStatus.stringValue = "폴더를 읽는 중…" }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try FileRow.read(folder, reveal: wanted, showHidden: includeHidden) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.loadToken == token else { return }
                switch result {
                case let .success(rows):
                    self.allFiles = rows
                    self.applyFilePresentation(wanted: wanted, retained: retained)
                    self.pendingReveal = nil
                case let .failure(error):
                    self.allFiles = []
                    self.files = []
                    self.fileTable.reloadData()
                    self.fileStatus.stringValue = error.localizedDescription
                }
            }
        }
    }

    @objc func searchChanged(_ sender: Any?) {
        applyFilePresentation()
    }

    @objc func focusSearch(_ sender: Any?) {
        window?.makeFirstResponder(searchField)
        searchField.selectText(nil)
    }

    @objc func toggleHiddenFiles(_ sender: Any?) {
        showHiddenFiles.toggle()
        UserDefaults.standard.set(showHiddenFiles, forKey: "ShowHiddenFiles")
        loadFiles()
    }

    @objc func toggleDefaultViewer(_ sender: Any?) {
        let next = !DefaultViewer.status().isFinderDeskDefault
        if DefaultViewer.setEnabled(next) {
            let st = DefaultViewer.status()
            setStatus(st.isFinderDeskDefault ? "기본 파일 뷰어: FinderDesk 적용됨" : "기본 파일 뷰어: 시스템 Finder 복원됨", access: nil)
            if let item = sender as? NSMenuItem {
                item.state = st.isFinderDeskDefault ? .on : .off
            }
        }
    }

    @objc func toggleAutoRaise(_ sender: Any?) {
        autoRaise.isEnabled.toggle()
        UserDefaults.standard.set(autoRaise.isEnabled, forKey: "AutoRaiseOnFinder")
        if let item = sender as? NSMenuItem {
            item.state = autoRaise.isEnabled ? .on : .off
        }
        setStatus(autoRaise.isEnabled ? "Finder 열릴 때 자동 전면 표시 켜짐" : "Finder 열릴 때 자동 전면 표시 꺼짐", access: nil)
    }

    @objc func toggleAlwaysOnTop(_ sender: Any?) {
        alwaysOnTop.toggle()
        UserDefaults.standard.set(alwaysOnTop, forKey: "AlwaysOnTop")
        window?.level = alwaysOnTop ? .floating : .normal
        if let item = sender as? NSMenuItem {
            item.state = alwaysOnTop ? .on : .off
        }
        updateTools()
        setStatus(alwaysOnTop ? "항상 위에 표시 켜짐" : "항상 위에 표시 꺼짐", access: nil)
    }

    func applyFilePresentation(wanted: URL? = nil, retained: Set<String>? = nil) {
        let keepPaths = retained ?? Set(fileTable.selectedRowIndexes.compactMap { files.indices.contains($0) ? files[$0].url.path : nil })
        let filtered = FileRow.filter(allFiles, query: searchField.stringValue)
        let rows = FileRow.sort(filtered, by: fileSortKey, ascending: fileSortAscending)
        files = rows
        rendering = true
        fileTable.reloadData()
        let selected = IndexSet(rows.indices.filter { i in
            wanted.map { rows[i].url.path == $0.path } ?? keepPaths.contains(rows[i].url.path)
        })
        fileTable.selectRowIndexes(selected, byExtendingSelection: false)
        rendering = false
        updatePreviewSelection()
        if wanted != nil, let row = selected.first { fileTable.scrollRowToVisible(row) }
        updateFileStatus()
    }

    func updateFileStatus() {
        let selectedRows = fileTable.selectedRowIndexes.compactMap { files.indices.contains($0) ? files[$0] : nil }
        let baseSummary = FileRow.summary(total: files, selected: selectedRows)
        if !searchField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty {
            fileStatus.stringValue = "검색 \(files.count.formatted())/\(allFiles.count.formatted()) · \(baseSummary)"
        } else {
            fileStatus.stringValue = baseSummary
        }
    }

    func handle(_ request: OpenRequest) {
        if request == .previous { previousFolder(nil); return }
        do {
            guard let destination = try request.destination() else { return }
            let id = state.open(destination.folder)
            if id.finderKey == nil { scope.selectedSegment = 0 }
            render()
            if let selected = destination.selection {
                loadFiles(select: selected)
                window?.makeFirstResponder(fileTable)
            } else {
                fileTable.deselectAll(nil)
                if pendingReveal != nil {
                    pendingReveal = nil
                    loadFiles()
                }
                window?.makeFirstResponder(sessionTable)
            }
        } catch { displayError(error) }
    }

    @objc func previousFolder(_ sender: Any?) {
        guard let previous = state.previous else { return }
        if previous.finderKey == nil { scope.selectedSegment = 0 }
        state.select(previous)
        render()
        window?.makeFirstResponder(sessionTable)
    }

    func navigate(to folder: URL, recordHistory: Bool = true) {
        guard let selected = active, selected.folder?.path != folder.path else { return }
        switch selected.id {
        case .desk:
            state.navigate(selected.id, to: folder, recordHistory: recordHistory)
            render()
        case let .finder(pid, windowID):
            guard finderPID == pid else { poll(); return }
            finderQueue.async { [weak self] in
                let result = Result { try FinderBridge.navigate(pid: pid, window: windowID, to: folder) }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    switch result {
                    case .success: self.state.navigate(selected.id, to: folder, recordHistory: recordHistory); self.render(); self.poll()
                    case let .failure(error): self.displayError(error); self.poll()
                    }
                }
            }
        }
    }

    @objc func goBackFolder(_ sender: Any?) {
        guard let selected = active, let target = state.goBack(selected.id) else { return }
        if case let .finder(pid, windowID) = selected.id, finderPID == pid {
            finderQueue.async { [weak self] in
                let result = Result { try FinderBridge.navigate(pid: pid, window: windowID, to: target) }
                DispatchQueue.main.async { [weak self] in
                    if case let .failure(error) = result { self?.displayError(error) }
                    self?.render()
                    self?.poll()
                }
            }
        } else {
            render()
        }
    }

    @objc func goForwardFolder(_ sender: Any?) {
        guard let selected = active, let target = state.goForward(selected.id) else { return }
        if case let .finder(pid, windowID) = selected.id, finderPID == pid {
            finderQueue.async { [weak self] in
                let result = Result { try FinderBridge.navigate(pid: pid, window: windowID, to: target) }
                DispatchQueue.main.async { [weak self] in
                    if case let .failure(error) = result { self?.displayError(error) }
                    self?.render()
                    self?.poll()
                }
            }
        } else {
            render()
        }
    }

    @objc func parentFolder(_ sender: Any?) {
        guard let here = active?.folder, here.path != "/" else { return }
        navigate(to: here.deletingLastPathComponent())
    }
    func enterPath() {
        let index = pathTable.selectedRow
        if trail.indices.contains(index) { navigate(to: trail[index]) }
    }
    @objc func chooseFolder(_ sender: Any?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "열기"
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK { panel.urls.forEach { self?.handle(.open($0)) } }
        }
    }
    @objc func refresh(_ sender: Any?) { poll(); loadFiles() }

    @objc func closeFolder(_ sender: Any?) {
        guard let selected = active else { return }
        switch selected.id {
        case .desk: state.closeLocal(selected.id); render()
        case let .finder(pid, windowID):
            guard finderPID == pid else { poll(); return }
            finderQueue.async { [weak self] in
                let result = Result { try FinderBridge.close(pid: pid, window: windowID) }
                DispatchQueue.main.async { [weak self] in
                    if case let .failure(error) = result { self?.displayError(error) }
                    self?.poll()
                }
            }
        }
    }

    @objc func raiseFinder(_ sender: Any?) {
        guard let current = active else { return }
        autoRaise.suppress(for: 3.5)
        switch current.id {
        case .desk:
            if let folder = current.folder { NSWorkspace.shared.open(folder) }
        case let .finder(pid, number):
            guard finderPID == pid else { poll(); return }
            finderQueue.async { [weak self] in
                let result = Result { try FinderBridge.raise(pid: pid, window: number) }
                DispatchQueue.main.async { [weak self] in
                    switch result {
                    case .success: NSRunningApplication(processIdentifier: pid)?.activate(options: [])
                    case let .failure(error): self?.displayError(error)
                    }
                }
            }
        }
    }
    func selectedOrClickedFiles() -> [FileRow] {
        let clicked = fileTable.clickedRow
        if clicked >= 0, files.indices.contains(clicked), !fileTable.selectedRowIndexes.contains(clicked) {
            return [files[clicked]]
        }
        return fileTable.selectedRowIndexes.compactMap { files.indices.contains($0) ? files[$0] : nil }
    }

    func persistSessions() {
        let snaps = state.savedSessions
        guard snaps != savedSnapshots else { return }
        savedSnapshots = snaps
        if let data = try? JSONEncoder().encode(snaps) {
            UserDefaults.standard.set(data, forKey: "SavedSessionSnapshots")
        }
    }

    func buildSessionContextMenu() -> NSMenu {
        let menu = NSMenu(title: "열린 창 작업")
        func add(_ title: String, _ action: Selector) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
        }
        add("상단 고정 / 해제", #selector(toggleClickedSessionPin(_:)))
        add("즐겨찾기에 추가", #selector(addClickedSessionToFavorites(_:)))
        add("Finder에서 보기", #selector(raiseFinder(_:)))
        menu.addItem(.separator())
        add("목록에서 제거", #selector(removeSessionFromList(_:)))
        add("닫힌 항목 일괄 정리", #selector(clearClosedSessionsAction(_:)))
        menu.addItem(.separator())
        add("실제 Finder 창 닫기", #selector(closeFolder(_:)))
        return menu
    }

    @objc func removeSessionFromList(_ sender: Any?) {
        let row = sessionTable.clickedRow >= 0 ? sessionTable.clickedRow : sessionTable.selectedRow
        guard visibleSessions.indices.contains(row) else { return }
        state.removeSession(visibleSessions[row].id)
        persistSessions()
        render()
    }

    @objc func clearClosedSessionsAction(_ sender: Any?) {
        state.clearClosedSessions()
        persistSessions()
        render()
    }

    @objc func toggleClickedSessionPin(_ sender: Any?) {
        let row = sessionTable.clickedRow >= 0 ? sessionTable.clickedRow : sessionTable.selectedRow
        guard visibleSessions.indices.contains(row) else { return }
        state.togglePin(visibleSessions[row].id)
        UserDefaults.standard.set(state.pinnedPaths, forKey: "PinnedFolderPaths")
        render()
    }

    func buildFavoriteContextMenu() -> NSMenu {
        let menu = NSMenu(title: "즐겨찾기 작업")
        menu.delegate = self
        return menu
    }

    func persistFavorites(expand nodeToExpand: FavoriteNode? = nil) {
        if let data = try? JSONEncoder().encode(favorites.exportedItems) {
            UserDefaults.standard.set(data, forKey: "FavoriteTreeItems")
        }
        UserDefaults.standard.set(favorites.exportedPaths, forKey: "FavoriteFolderPaths")
        favoriteOutline.reloadData()
        if let nodeToExpand {
            favoriteOutline.expandItem(nodeToExpand)
        }
    }

    private func clickedOrSelectedFavoriteNode() -> FavoriteNode? {
        let row = favoriteOutline.clickedRow >= 0 ? favoriteOutline.clickedRow : favoriteOutline.selectedRow
        guard row >= 0 else { return nil }
        return favoriteOutline.item(atRow: row) as? FavoriteNode
    }

    private func promptText(title: String, message: String, defaultValue: String = "", okTitle: String = "확인", onConfirm: @escaping (String) -> Void) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: okTitle)
        alert.addButton(withTitle: "취소")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = defaultValue
        field.placeholderString = "예: 프로젝트, 디자인, 문서"
        alert.accessoryView = field
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn {
                let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { onConfirm(text) }
            }
        }
        window.makeFirstResponder(field)
    }

    @objc func showAddFavoriteMenu(_ sender: NSView) {
        let menu = NSMenu(title: "즐겨찾기 추가")
        let newGroup = menu.addItem(withTitle: "새 그룹 만들기…", action: #selector(createFavoriteGroupAction(_:)), keyEquivalent: "")
        newGroup.target = self
        menu.addItem(.separator())

        if let folder = active?.folder {
            let addRoot = menu.addItem(withTitle: "현재 폴더 추가 (\(folderName(folder)))", action: #selector(addCurrentToFavorites(_:)), keyEquivalent: "")
            addRoot.target = self
            let groups = favorites.allGroups()
            if !groups.isEmpty {
                let subParent = menu.addItem(withTitle: "현재 폴더를 그룹에 추가", action: nil, keyEquivalent: "")
                let sub = NSMenu()
                for g in groups {
                    let item = sub.addItem(withTitle: g.name, action: #selector(addCurrentToSpecificGroup(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = g
                }
                subParent.submenu = sub
            }
        }
        let pick = menu.addItem(withTitle: "폴더 선택해서 추가…", action: #selector(chooseFavoriteFolders(_:)), keyEquivalent: "")
        pick.target = self
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 2), in: sender)
    }

    @objc func createFavoriteGroupAction(_ sender: Any?) {
        let parent = (sender as? NSMenuItem)?.representedObject as? FavoriteNode
        let title = parent == nil ? "새 즐겨찾기 그룹" : "'\(parent!.name)' 하위 그룹 만들기"
        promptText(title: title, message: "즐겨찾기를 묶을 그룹 이름을 입력하세요.", okTitle: "만들기") { [weak self] name in
            guard let self, let created = self.favorites.createGroup(named: name, parent: parent) else { return }
            self.persistFavorites(expand: parent ?? created)
            self.setStatus("즐겨찾기 그룹 생성됨: \(name)", access: nil)
        }
    }

    @objc func renameFavoriteGroupAction(_ sender: Any?) {
        guard let group = (sender as? NSMenuItem)?.representedObject as? FavoriteNode ?? clickedOrSelectedFavoriteNode(),
              group.isGroup else { return }
        promptText(title: "그룹 이름 바꾸기", message: "새 그룹 이름을 입력하세요.", defaultValue: group.name, okTitle: "변경") { [weak self] name in
            guard let self else { return }
            self.favorites.renameGroup(group, to: name)
            self.persistFavorites()
        }
    }

    @objc func addCurrentToSpecificGroup(_ sender: NSMenuItem) {
        guard let folder = active?.folder, let group = sender.representedObject as? FavoriteNode else { return }
        if favorites.add(folder, to: group) {
            persistFavorites(expand: group)
            setStatus("'\(group.name)' 그룹에 추가됨: \(folderName(folder))", access: nil)
        } else {
            setStatus("이미 '\(group.name)' 그룹에 있는 폴더입니다.", access: nil)
        }
    }

    @objc func chooseFavoriteFolders(_ sender: Any?) {
        guard let window else { return }
        let targetGroup = (sender as? NSMenuItem)?.representedObject as? FavoriteNode
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = targetGroup.map { "'\($0.name)'에 추가" } ?? "즐겨찾기 추가"
        if let current = active?.folder { panel.directoryURL = current }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self else { return }
            var added = 0
            for url in panel.urls where self.favorites.add(url, to: targetGroup) { added += 1 }
            if added > 0 {
                self.persistFavorites(expand: targetGroup)
                let dest = targetGroup.map { "'\($0.name)' 그룹" } ?? "즐겨찾기"
                self.setStatus("\(dest)에 \(added)개 폴더 추가됨", access: nil)
            }
        }
    }

    @objc func moveFavoriteNodeToGroup(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? (FavoriteNode, FavoriteNode?) else { return }
        let (node, targetGroup) = payload
        if favorites.moveNode(node, toGroup: targetGroup) {
            persistFavorites(expand: targetGroup)
        }
    }

    @objc func addCurrentToFavorites(_ sender: Any?) {
        guard let folder = active?.folder else {
            chooseFavoriteFolders(sender)
            return
        }
        if favorites.add(folder) {
            persistFavorites()
            setStatus("즐겨찾기 추가됨: \(folderName(folder))", access: nil)
        } else {
            setStatus("이미 즐겨찾기에 있는 폴더입니다: \(folderName(folder))", access: nil)
        }
    }

    @objc func addClickedSessionToFavorites(_ sender: Any?) {
        let row = sessionTable.clickedRow >= 0 ? sessionTable.clickedRow : sessionTable.selectedRow
        guard visibleSessions.indices.contains(row), let folder = visibleSessions[row].folder else { return }
        if favorites.add(folder) { persistFavorites() }
    }

    @objc func addSelectedFolderToFavorites(_ sender: Any?) {
        let dirs = selectedOrClickedFiles().filter(\.directory).map(\.url)
        var changed = false
        for url in dirs where favorites.add(url) { changed = true }
        if !changed, let folder = active?.folder, favorites.add(folder) { changed = true }
        if changed { persistFavorites() }
    }

    @objc func openSelectedFavorite(_ sender: Any?) {
        guard let node = clickedOrSelectedFavoriteNode(), !node.isGroup else { return }
        handle(.open(node.url))
    }

    @objc func refreshFavorites(_ sender: Any?) {
        favorites.refreshAll()
        favoriteOutline.reloadData()
    }

    @objc func removeSelectedFavorite(_ sender: Any?) {
        guard let node = clickedOrSelectedFavoriteNode() else { return }
        if favorites.removeNode(node) { persistFavorites() }
    }

    func buildFileContextMenu() -> NSMenu {
        let menu = NSMenu(title: "파일 작업")
        func add(_ title: String, _ action: Selector) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
        }
        add("열기", #selector(openContextSelection(_:)))
        add("빠른 보기", #selector(previewContextSelection(_:)))
        add("Finder에서 보기", #selector(revealSelectionInFinder(_:)))
        add("즐겨찾기에 추가", #selector(addSelectedFolderToFavorites(_:)))
        menu.addItem(.separator())
        add("경로 복사", #selector(copyContextPaths(_:)))
        add("파일명 복사", #selector(copyFileNames(_:)))
        menu.addItem(.separator())
        add("휴지통으로 이동", #selector(moveSelectionToTrash(_:)))
        return menu
    }

    @objc func openContextSelection(_ sender: Any?) {
        let items = selectedOrClickedFiles()
        guard let first = items.first else { return }
        if items.count == 1 && first.directory { navigate(to: first.url) }
        else { items.forEach { NSWorkspace.shared.open($0.url) } }
    }

    @objc func previewContextSelection(_ sender: Any?) {
        let clicked = fileTable.clickedRow
        if clicked >= 0, files.indices.contains(clicked), !fileTable.selectedRowIndexes.contains(clicked) {
            fileTable.selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false)
        }
        togglePreview(sender)
    }

    @objc func revealSelectionInFinder(_ sender: Any?) {
        autoRaise.suppress(for: 3.5)
        let urls = selectedOrClickedFiles().map(\.url)
        if !urls.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(urls) }
        else if let folder = active?.folder { NSWorkspace.shared.open(folder) }
    }

    @objc func copyContextPaths(_ sender: Any?) {
        let paths = selectedOrClickedFiles().map(\.url.path)
        guard !paths.isEmpty else { copyPaths(sender); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(paths.joined(separator: "\n"), forType: .string)
    }

    @objc func copyFileNames(_ sender: Any?) {
        let names = selectedOrClickedFiles().map(\.name)
        let values = !names.isEmpty ? names : (active.map { [$0.name] } ?? [])
        guard !values.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(values.joined(separator: "\n"), forType: .string)
    }

    @objc func selectSessionAtNumber(_ sender: NSMenuItem) {
        let idx = sender.tag - 1
        guard visibleSessions.indices.contains(idx) else { return }
        state.select(visibleSessions[idx].id)
        render()
        window?.makeFirstResponder(sessionTable)
    }

    @objc func moveSelectionToTrash(_ sender: Any?) {
        let urls = selectedOrClickedFiles().map(\.url)
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.recycle(urls) { [weak self] _, error in
            DispatchQueue.main.async {
                if let error { self?.displayError(error) }
                self?.loadFiles()
            }
        }
    }

    @objc func openSelection(_ sender: Any?) {
        let index = fileTable.selectedRow
        guard files.indices.contains(index) else { return }
        let file = files[index]
        if file.directory { navigate(to: file.url) }
        else { NSWorkspace.shared.open(file.url) }
    }

    func pathsToCopy() -> [String] {
        if focusedTable === fileTable {
            let items = fileTable.selectedRowIndexes.compactMap { files.indices.contains($0) ? files[$0].url.path : nil }
            if !items.isEmpty { return items }
        }
        if focusedTable === pathTable, trail.indices.contains(pathTable.selectedRow) { return [trail[pathTable.selectedRow].path] }
        return active?.folder.map { [$0.path] } ?? []
    }
    @objc func copyPaths(_ sender: Any?) {
        if NSApp.keyWindow !== window || window?.firstResponder is NSTextView {
            NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: sender)
            return
        }
        let paths = pathsToCopy()
        guard !paths.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(paths.joined(separator: "\n"), forType: .string)
    }

    func displayError(_ error: Error) {
        guard let window else { return }
        let alert = NSAlert(error: error)
        alert.beginSheetModal(for: window)
    }

    func formattedDate(_ value: Date?) -> String {
        guard let value else { return "—" }
        let time = value.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(value) { return "오늘 " + time }
        if Calendar.current.isDateInYesterday(value) { return "어제 " + time }
        return dateFormat.string(from: value)
    }
}

extension WorkspaceController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in table: NSTableView) -> Int {
        table === sessionTable ? visibleSessions.count : (table === pathTable ? trail.count : files.count)
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !rendering, let table = notification.object as? NSTableView else { return }
        if table === sessionTable, visibleSessions.indices.contains(table.selectedRow) {
            state.select(visibleSessions[table.selectedRow].id)
            render()
        } else if table === pathTable { enterPath() }
        else if table === fileTable { updatePreviewSelection(); updateFileStatus() }
    }

    func tableView(_ table: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let id = column?.identifier ?? .init("")
        if table === sessionTable || table === pathTable || id.rawValue == "name" {
            let cell = table.makeView(withIdentifier: id, owner: nil) as? FolderCell
                ?? FolderCell(detailed: table !== pathTable, preview: table === fileTable)
            cell.identifier = id
            if table === sessionTable {
                guard visibleSessions.indices.contains(row) else { return nil }
                let s = visibleSessions[row]
                let system = s.isFinderLive
                let pinned = state.isPinned(s.id)
                cell.title.stringValue = s.name
                let originLabel = system ? "Finder · 열림" : "보관됨"
                cell.subtitle.stringValue = (pinned ? "고정됨 · " : "") + originLabel + (s.folder.map { " · " + folderName($0.deletingLastPathComponent()) } ?? "")
                cell.glyph.image = NSImage(systemSymbolName: pinned ? "pin.fill" : (system ? "macwindow" : "folder.fill"), accessibilityDescription: nil)
                cell.glyph.contentTintColor = pinned ? .systemOrange : (system ? .systemGreen : .secondaryLabelColor)
                cell.toolTip = s.folder?.path ?? s.name
            } else if table === pathTable {
                guard trail.indices.contains(row) else { return nil }
                let url = trail[row]
                cell.setIndent(CGFloat(min(row, 5)) * 5)
                cell.title.stringValue = folderName(url)
                let icon = url.path == "/" ? "internaldrive" : (url.path == NSHomeDirectory() ? "house" : "folder")
                cell.glyph.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
                cell.glyph.contentTintColor = .secondaryLabelColor
                cell.toolTip = url.path
            } else {
                guard files.indices.contains(row) else { return nil }
                let file = files[row]
                cell.title.stringValue = file.name
                cell.subtitle.stringValue = file.kind
                cell.stopThumbnail()
                cell.glyph.image = NSWorkspace.shared.icon(forFile: file.url.path)
                cell.glyph.contentTintColor = nil
                cell.glyph.setAccessibilityLabel("파일 형식 아이콘")
                if file.canThumbnail {
                    cell.thumbnailTicket = Thumbnails.shared.load(file, scale: window?.backingScaleFactor ?? 2) { [weak cell] image in
                        cell?.glyph.image = image
                        cell?.glyph.setAccessibilityLabel("내용 썸네일")
                    }
                }
                cell.toolTip = file.url.path
            }
            cell.setAccessibilityLabel(cell.title.stringValue)
            return cell
        }
        guard files.indices.contains(row) else { return nil }
        let cell = table.makeView(withIdentifier: id, owner: nil) as? NSTextField ?? caption("", size: 12)
        cell.identifier = id
        cell.textColor = .secondaryLabelColor
        let file = files[row]
        if id.rawValue == "date" { cell.stringValue = formattedDate(file.modified) }
        else {
            cell.alignment = .right
            cell.stringValue = file.directory ? "—" : file.bytes.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "—"
        }
        return cell
    }

    func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
        if tableView === fileTable { (rowView.view(atColumn: 0) as? FolderCell)?.stopThumbnail() }
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard tableView === fileTable, let first = tableView.sortDescriptors.first, let key = first.key else { return }
        switch key {
        case "date": fileSortKey = .modified
        case "size": fileSortKey = .size
        default: fileSortKey = .name
        }
        fileSortAscending = first.ascending
        UserDefaults.standard.set(fileSortKey.rawValue, forKey: "FileSortKey")
        UserDefaults.standard.set(fileSortAscending, forKey: "FileSortAscending")
        applyFilePresentation()
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        if tableView === fileTable, files.indices.contains(row) {
            return files[row].url as NSURL
        }
        if tableView === sessionTable, visibleSessions.indices.contains(row), let folder = visibleSessions[row].folder {
            return folder as NSURL
        }
        return nil
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard info.draggingSource as? NSTableView !== tableView else { return [] }
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.isEmpty ? [] : .copy
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        for url in urls { handle(.open(url)) }
        return true
    }
}

extension WorkspaceController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === favoriteOutline.menu else { return }
        menu.removeAllItems()
        let node = clickedOrSelectedFavoriteNode()
        if let node, node.isGroup {
            if let folder = active?.folder {
                let addHere = menu.addItem(withTitle: "현재 폴더 추가 (\(folderName(folder)))", action: #selector(addCurrentToSpecificGroup(_:)), keyEquivalent: "")
                addHere.target = self
                addHere.representedObject = node
            }
            let pickHere = menu.addItem(withTitle: "폴더 선택해서 추가…", action: #selector(chooseFavoriteFolders(_:)), keyEquivalent: "")
            pickHere.target = self
            pickHere.representedObject = node
            let subGroup = menu.addItem(withTitle: "하위 그룹 만들기…", action: #selector(createFavoriteGroupAction(_:)), keyEquivalent: "")
            subGroup.target = self
            subGroup.representedObject = node
            menu.addItem(.separator())
            let rename = menu.addItem(withTitle: "그룹 이름 바꾸기…", action: #selector(renameFavoriteGroupAction(_:)), keyEquivalent: "")
            rename.target = self
            rename.representedObject = node
            let del = menu.addItem(withTitle: "그룹 삭제", action: #selector(removeSelectedFavorite(_:)), keyEquivalent: "")
            del.target = self
        } else if let node {
            let openItem = menu.addItem(withTitle: "폴더 열기", action: #selector(openSelectedFavorite(_:)), keyEquivalent: "")
            openItem.target = self
            if node.isRoot {
                let groups = favorites.allGroups()
                let moveParent = menu.addItem(withTitle: "그룹으로 이동", action: nil, keyEquivalent: "")
                let sub = NSMenu()
                let toTop = sub.addItem(withTitle: "최상위 목록", action: #selector(moveFavoriteNodeToGroup(_:)), keyEquivalent: "")
                toTop.target = self
                toTop.representedObject = (node, nil as FavoriteNode?)
                if !groups.isEmpty { sub.addItem(.separator()) }
                for g in groups {
                    let gItem = sub.addItem(withTitle: g.name, action: #selector(moveFavoriteNodeToGroup(_:)), keyEquivalent: "")
                    gItem.target = self
                    gItem.representedObject = (node, g as FavoriteNode?)
                }
                moveParent.submenu = sub
            }
            let refreshItem = menu.addItem(withTitle: "하위 폴더 새로 고침", action: #selector(refreshFavorites(_:)), keyEquivalent: "")
            refreshItem.target = self
            if node.isRoot {
                menu.addItem(.separator())
                let del = menu.addItem(withTitle: "즐겨찾기에서 제거", action: #selector(removeSelectedFavorite(_:)), keyEquivalent: "")
                del.target = self
            }
        } else {
            let newGroup = menu.addItem(withTitle: "새 그룹 만들기…", action: #selector(createFavoriteGroupAction(_:)), keyEquivalent: "")
            newGroup.target = self
            let pick = menu.addItem(withTitle: "폴더 선택해서 추가…", action: #selector(chooseFavoriteFolders(_:)), keyEquivalent: "")
            pick.target = self
        }
    }
}

extension WorkspaceController: NSOutlineViewDataSource, NSOutlineViewDelegate {
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? FavoriteNode else { return favorites.roots.count }
        return node.children.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? FavoriteNode else { return favorites.roots[index] }
        return node.children[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? FavoriteNode else { return false }
        return node.isGroup || node.hasSubfolders
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? FavoriteNode else { return nil }
        let id = NSUserInterfaceItemIdentifier("FavoriteCell")
        let cell = outlineView.makeView(withIdentifier: id, owner: nil) as? FolderCell ?? FolderCell(detailed: false)
        cell.identifier = id
        cell.setIndent(0)
        if node.isGroup {
            cell.title.stringValue = node.groupChildren.isEmpty ? node.name : "\(node.name) (\(node.groupChildren.count))"
            cell.glyph.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)
            cell.glyph.contentTintColor = .controlAccentColor
            cell.toolTip = "\(node.name) 그룹 (\(node.groupChildren.count)개 항목)"
        } else {
            cell.title.stringValue = node.name
            cell.glyph.image = NSImage(systemSymbolName: node.isRoot ? "star.fill" : "folder", accessibilityDescription: nil)
            cell.glyph.contentTintColor = node.isRoot ? .systemYellow : .secondaryLabelColor
            cell.toolTip = node.url.path
        }
        cell.setAccessibilityLabel(node.name)
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !rendering else { return }
        let row = favoriteOutline.selectedRow
        guard row >= 0, let node = favoriteOutline.item(atRow: row) as? FavoriteNode else { return }
        if node.isGroup {
            if favoriteOutline.isItemExpanded(node) { favoriteOutline.collapseItem(node) }
            else { favoriteOutline.expandItem(node) }
        } else {
            handle(.open(node.url))
        }
    }

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let node = item as? FavoriteNode, (node.isGroup || node.isRoot) else { return nil }
        let pbItem = NSPasteboardItem()
        pbItem.setString(node.id.uuidString, forType: favoriteNodePasteboardType)
        if !node.isGroup {
            pbItem.setString(node.url.absoluteString, forType: .fileURL)
        }
        return pbItem
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo,
                     proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        if let target = item as? FavoriteNode, !target.isGroup { return [] }
        if info.draggingPasteboard.string(forType: favoriteNodePasteboardType) != nil {
            return .move
        }
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.isEmpty ? [] : .copy
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        let targetGroup = (item as? FavoriteNode).flatMap { $0.isGroup ? $0 : nil }
        let insertIndex: Int? = index >= 0 ? index : nil
        if let idStr = info.draggingPasteboard.string(forType: favoriteNodePasteboardType),
           let uuid = UUID(uuidString: idStr),
           let dragged = favorites.node(by: uuid) {
            if favorites.moveNode(dragged, toGroup: targetGroup, at: insertIndex) {
                persistFavorites(expand: targetGroup)
                return true
            }
            return false
        }
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        var changed = false
        for url in urls {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) {
                let target = isDir.boolValue ? url : url.deletingLastPathComponent()
                if favorites.add(target, to: targetGroup) { changed = true }
            }
        }
        if changed { persistFavorites(expand: targetGroup) }
        return changed
    }
}
