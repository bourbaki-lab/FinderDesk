import AppKit

final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    private lazy var browser = WorkspaceController()

    func applicationWillFinishLaunching(_ notification: Notification) {
        installMenus()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        browser.show()
        browser.startSync()
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        browser.show()
        OpenRequest.parseAll(urls).forEach(browser.receive)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        browser.show()
        browser.poll()
        return false
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func installMenus() {
        let bar = NSMenu()
        func menu(_ name: String) -> NSMenu {
            let item = NSMenuItem()
            bar.addItem(item)
            let child = NSMenu(title: name)
            item.submenu = child
            return child
        }
        func add(_ menu: NSMenu, _ title: String, _ key: String, _ action: Selector, _ target: AnyObject?,
                 _ modifiers: NSEvent.ModifierFlags = [.command]) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = target
        }
        let app = menu("FinderDesk")
        add(app, "FinderDesk 정보", "", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), NSApp)
        app.addItem(.separator())
        let defaultViewerItem = app.addItem(withTitle: "기본 파일 뷰어로 설정 (NSFileViewer)", action: #selector(WorkspaceController.toggleDefaultViewer(_:)), keyEquivalent: "")
        defaultViewerItem.target = browser
        defaultViewerItem.state = DefaultViewer.status().isFinderDeskDefault ? .on : .off
        let autoRaiseItem = app.addItem(withTitle: "Finder 열릴 때 자동 전면 표시", action: #selector(WorkspaceController.toggleAutoRaise(_:)), keyEquivalent: "")
        autoRaiseItem.target = browser
        autoRaiseItem.state = browser.autoRaise.isEnabled ? .on : .off
        app.addItem(.separator())
        add(app, "FinderDesk 가리기", "h", #selector(NSApplication.hide(_:)), NSApp)
        add(app, "FinderDesk 종료", "q", #selector(NSApplication.terminate(_:)), NSApp)
        let file = menu("파일")
        add(file, "폴더 열기…", "o", #selector(WorkspaceController.chooseFolder(_:)), browser)
        add(file, "빠른 보기", "", #selector(WorkspaceController.togglePreview(_:)), browser)
        add(file, "새로 고침", "r", #selector(WorkspaceController.refresh(_:)), browser)
        add(file, "휴지통으로 이동", "\u{08}", #selector(WorkspaceController.moveSelectionToTrash(_:)), browser)
        file.addItem(.separator())
        add(file, "선택한 열린 항목 닫기", "w", #selector(WorkspaceController.closeFolder(_:)), browser, [.command, .shift])
        add(file, "목록에서 제거", "", #selector(WorkspaceController.removeSessionFromList(_:)), browser)
        add(file, "닫힌 항목 일괄 정리", "", #selector(WorkspaceController.clearClosedSessionsAction(_:)), browser)
        add(file, "윈도우 닫기", "w", #selector(NSWindow.performClose(_:)), nil)
        let edit = menu("편집")
        add(edit, "경로 복사", "c", #selector(WorkspaceController.copyPaths(_:)), browser)
        add(edit, "파일명 복사", "c", #selector(WorkspaceController.copyFileNames(_:)), browser, [.command, .option])
        add(edit, "전체 선택", "a", #selector(NSText.selectAll(_:)), nil)
        edit.addItem(.separator())
        add(edit, "현재 폴더에서 검색", "f", #selector(WorkspaceController.focusSearch(_:)), browser)
        let go = menu("이동")
        add(go, "뒤로", "[", #selector(WorkspaceController.goBackFolder(_:)), browser)
        add(go, "앞으로", "]", #selector(WorkspaceController.goForwardFolder(_:)), browser)
        go.addItem(.separator())
        add(go, "직전 Finder 보기", "\u{F702}", #selector(WorkspaceController.previousFolder(_:)), browser, [.command, .option])
        add(go, "상위 폴더", "\u{F700}", #selector(WorkspaceController.parentFolder(_:)), browser)
        add(go, "Finder에서 보기", "", #selector(WorkspaceController.raiseFinder(_:)), browser)
        add(go, "현재 폴더 즐겨찾기 추가", "d", #selector(WorkspaceController.addCurrentToFavorites(_:)), browser)
        go.addItem(.separator())
        add(go, "숨김 파일 보기/가리기", ".", #selector(WorkspaceController.toggleHiddenFiles(_:)), browser, [.command, .shift])
        let win = menu("윈도우")
        add(win, "최소화", "m", #selector(NSWindow.performMiniaturize(_:)), nil)
        add(win, "확대/축소", "", #selector(NSWindow.performZoom(_:)), nil)
        let floatItem = win.addItem(withTitle: "항상 위에 표시", action: #selector(WorkspaceController.toggleAlwaysOnTop(_:)), keyEquivalent: "t")
        floatItem.keyEquivalentModifierMask = [.command, .option]
        floatItem.target = browser
        floatItem.state = browser.alwaysOnTop ? .on : .off
        win.addItem(.separator())
        for n in 1...9 {
            let item = win.addItem(withTitle: "열린 창 \(n)", action: #selector(WorkspaceController.selectSessionAtNumber(_:)), keyEquivalent: "\(n)")
            item.keyEquivalentModifierMask = [.command]
            item.tag = n
            item.target = browser
        }
        NSApp.windowsMenu = win
        NSApp.mainMenu = bar
    }
}

let app = NSApplication.shared
let delegate = ApplicationDelegate()
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
