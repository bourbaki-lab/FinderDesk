import AppKit

extension WorkspaceController: NSToolbarDelegate {
    func buildLayout() {
        guard let window else { return }
        window.minSize = NSSize(width: 745, height: 385)
        window.title = "FinderDesk"
        window.identifier = .init("FinderDesk.Main")
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.toolbarStyle = .unified
        window.setFrameAutosaveName("FinderDesk.MainFrame")

        let toolbar = NSToolbar(identifier: "FinderDesk.Tools")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar

        let leftScroll = scrollTable(sessionTable, columns: [("session", "", 220)], sourceList: true)
        let favScroll = scrollOutline(favoriteOutline)
        let pathScroll = scrollTable(pathTable, columns: [("path", "", 180)], sourceList: true)
        let fileScroll = scrollTable(fileTable, columns: [("name", "이름", 330), ("date", "수정일", 125), ("size", "크기", 76)], sourceList: false)
        fileScroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(fitFileColumns),
            name: NSView.frameDidChangeNotification, object: fileScroll.contentView)
        sessionTable.rowHeight = 43
        pathTable.rowHeight = 29
        fileTable.rowHeight = 42
        let sortColumnID = fileSortKey == .modified ? "date" : (fileSortKey == .size ? "size" : "name")
        fileTable.sortDescriptors = [NSSortDescriptor(key: sortColumnID, ascending: fileSortAscending)]
        sessionTable.setAccessibilityLabel("열린 창")
        favoriteOutline.setAccessibilityLabel("즐겨찾기 폴더 트리")
        favoriteOutline.dataSource = self
        favoriteOutline.delegate = self
        favoriteOutline.menu = buildFavoriteContextMenu()
        favoriteOutline.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        favoriteOutline.registerForDraggedTypes([.fileURL, favoriteNodePasteboardType])
        pathTable.setAccessibilityLabel("폴더 경로")
        fileTable.setAccessibilityLabel("폴더 내용")
        for table in [sessionTable, pathTable, fileTable] {
            table.delegate = self
            table.dataSource = self
            table.target = self
            table.onFocus = { [weak self, weak table] in self?.focusedTable = table }
        }
        sessionTable.doubleAction = #selector(raiseFinder)
        sessionTable.onDelete = { [weak self] in self?.removeSessionFromList(nil) }
        fileTable.doubleAction = #selector(openSelection)
        fileTable.setDraggingSourceOperationMask([.copy, .link], forLocal: false)
        sessionTable.setDraggingSourceOperationMask([.copy], forLocal: true)
        sessionTable.registerForDraggedTypes([.fileURL])
        fileTable.registerForDraggedTypes([.fileURL])
        sessionTable.menu = buildSessionContextMenu()
        fileTable.menu = buildFileContextMenu()
        fileTable.onReturn = { [weak self] in self?.openSelection(nil) }
        fileTable.onSpace = { [weak self] in self?.togglePreview(nil) }
        pathTable.onReturn = { [weak self] in self?.enterPath() }

        scope.segmentStyle = .rounded
        scope.controlSize = .small
        scope.selectedSegment = 0
        scope.target = self
        scope.action = #selector(changeScope)
        scope.setAccessibilityLabel("열린 창 필터")
        accessButton.bezelStyle = .rounded
        accessButton.controlSize = .small
        accessButton.target = self
        accessButton.action = #selector(connectFinder)
        accessButton.isHidden = true
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byWordWrapping
        status.maximumNumberOfLines = 3
        sortOrder.addItems(withTitles: ["최근 연 순", "최근 본 순"])
        sortOrder.selectItem(at: UserDefaults.standard.bool(forKey: "SortByLastView") ? 1 : 0)
        sortOrder.controlSize = .small
        sortOrder.isBordered = false
        sortOrder.font = .systemFont(ofSize: 11)
        sortOrder.setAccessibilityLabel("창 정렬")
        sortOrder.target = self
        sortOrder.action = #selector(changeSort)
        let header = NSStackView(views: [caption("열린 창", size: 16, weight: .semibold), NSView(), sortOrder])
        header.spacing = 2
        let addFavButton = NSButton(image: NSImage(systemSymbolName: "plus", accessibilityDescription: "즐겨찾기 폴더 추가") ?? NSImage(),
                                    target: self, action: #selector(showAddFavoriteMenu(_:)))
        addFavButton.bezelStyle = .accessoryBarAction
        addFavButton.isBordered = true
        addFavButton.controlSize = .small
        addFavButton.toolTip = "즐겨찾기에 폴더 추가"
        addFavButton.widthAnchor.constraint(equalToConstant: 24).isActive = true
        addFavButton.heightAnchor.constraint(equalToConstant: 20).isActive = true
        addFavButton.setContentHuggingPriority(.required, for: .horizontal)
        addFavButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        let favSpacer = NSView()
        favSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        favSpacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let favTitle = caption("즐겨찾기", size: 13, weight: .semibold)
        favTitle.setContentHuggingPriority(.required, for: .horizontal)
        let favHeader = NSStackView(views: [favTitle, favSpacer, addFavButton])
        favHeader.alignment = .centerY
        favHeader.spacing = 4
        favScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 145).isActive = true
        favScroll.heightAnchor.constraint(lessThanOrEqualToConstant: 230).isActive = true
        let divider = NSBox()
        divider.boxType = .separator
        let left = vertical([header, scope, leftScroll, divider, favHeader, favScroll, status, accessButton], spacing: 7)
        let middle = vertical([caption("폴더 경로", size: 16, weight: .semibold), pathScroll], spacing: 12)

        pathLabel.textColor = .secondaryLabelColor
        searchField.placeholderString = "현재 폴더에서 검색 (⌘F)"
        searchField.controlSize = .small
        searchField.sendsSearchStringImmediately = true
        searchField.sendsWholeSearchString = false
        searchField.target = self
        searchField.action = #selector(searchChanged)
        searchField.setAccessibilityLabel("파일 검색")
        searchField.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        searchField.widthAnchor.constraint(lessThanOrEqualToConstant: 240).isActive = true
        let titleRow = NSStackView(views: [folderTitle, NSView(), searchField])
        titleRow.alignment = .centerY
        titleRow.spacing = 8
        fileStatus.textColor = .secondaryLabelColor
        fileStatus.lineBreakMode = .byWordWrapping
        fileStatus.maximumNumberOfLines = 3
        let detail = vertical([titleRow, pathLabel, fileScroll, fileStatus], spacing: 7)

        let columns = BrowserColumns(frame: window.contentView?.bounds ?? .zero, panes: [
            pane(left, sidebar: true).view,
            pane(middle, sidebar: true).view,
            pane(detail, sidebar: false, insets: .init(top: 16, left: 16, bottom: 9, right: 16)).view
        ])
        columns.identifier = .init("FinderDesk.Columns")
        window.contentView = columns
        window.initialFirstResponder = sessionTable
        window.delegate = self
        DispatchQueue.main.async {
            columns.sizeColumns()
            columns.layoutSubtreeIfNeeded()
            self.fitFileColumns()
        }
    }

    @objc func fitFileColumns() {
        guard let scroll = fileTable.enclosingScrollView, fileTable.tableColumns.count == 3 else { return }
        let width = scroll.contentSize.width
        guard width > 230 else { return }
        let date: CGFloat = width > 520 ? 124 : 98
        let size: CGFloat = width > 520 ? 74 : 60
        let cols = fileTable.tableColumns
        cols[1].width = date
        cols[2].width = size
        cols[0].width = max(108, width - date - size - 3 * fileTable.intercellSpacing.width - 5)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.init("back"), .init("forward"), .init("previous"), .init("up"), .flexibleSpace, .init("floatTop"), .init("new"), .init("copyPath"), .init("refresh")]
    }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let config: (String, String, Selector)
        switch identifier.rawValue {
        case "back": config = ("뒤로", "chevron.left", #selector(goBackFolder))
        case "forward": config = ("앞으로", "chevron.right", #selector(goForwardFolder))
        case "previous": config = ("직전 Finder", "arrow.uturn.backward", #selector(previousFolder))
        case "up": config = ("상위 폴더", "arrow.up", #selector(parentFolder))
        case "floatTop": config = ("항상 위에 표시", alwaysOnTop ? "pin.fill" : "pin", #selector(toggleAlwaysOnTop))
        case "new": config = ("폴더 열기", "folder.badge.plus", #selector(chooseFolder))
        case "copyPath": config = ("경로 복사", "doc.on.doc", #selector(copyPaths))
        case "refresh": config = ("새로 고침", "arrow.clockwise", #selector(refresh))
        default: return nil
        }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = config.0
        item.toolTip = config.0
        item.image = NSImage(systemSymbolName: config.1, accessibilityDescription: config.0)
        item.target = self
        item.action = config.2
        item.autovalidates = false
        return item
    }

    func updateTools() {
        for item in window?.toolbar?.items ?? [] {
            switch item.itemIdentifier.rawValue {
            case "back": item.isEnabled = active.map { state.canGoBack($0.id) } ?? false
            case "forward": item.isEnabled = active.map { state.canGoForward($0.id) } ?? false
            case "previous": item.isEnabled = state.previous != nil
            case "up": item.isEnabled = active?.folder.map { $0.path != "/" } ?? false
            case "floatTop":
                item.image = NSImage(systemSymbolName: alwaysOnTop ? "pin.fill" : "pin", accessibilityDescription: "항상 위에 표시")
                item.toolTip = alwaysOnTop ? "항상 위에 표시 켜짐 (⌥⌘T)" : "항상 위에 표시 (⌥⌘T)"
            case "copyPath": item.isEnabled = active?.folder != nil
            default: break
            }
        }
    }
}
