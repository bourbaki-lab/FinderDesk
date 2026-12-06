import AppKit
import Quartz

final class FilePreviewPanel: NSPanel {
    private let preview: QLPreviewView
    private var items: [URL] = []
    private var index = 0

    init() {
        let size = NSRect(x: 0, y: 0, width: 700, height: 480)
        preview = QLPreviewView(frame: size, style: .normal)
        super.init(contentRect: size, styleMask: [.titled, .resizable, .closable, .utilityWindow],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = true
        minSize = .init(width: 320, height: 240)
        preview.autostarts = false
        preview.shouldCloseWithWindow = false
        contentView = preview
        setFrameAutosaveName("FinderDesk.QuickLook")
    }
    required init?(coder: NSCoder) { fatalError() }

    func display(_ urls: [URL]) {
        guard !urls.isEmpty else { close(); return }
        if urls != items {
            items = urls
            index = 0
            showItem()
        }
    }
    private func showItem() {
        let url = items[index]
        title = url.lastPathComponent
        representedURL = url
        preview.previewItem = url as NSURL
    }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown && event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            switch event.keyCode {
            case 49, 53: close(); return
            case 123 where index > 0: index -= 1; showItem(); return
            case 124 where index + 1 < items.count: index += 1; showItem(); return
            default: break
            }
        }
        super.sendEvent(event)
    }
    override func close() {
        preview.previewItem = nil
        representedURL = nil
        items = []
        super.close()
    }
}

extension WorkspaceController {
    private func selectedPreviewURLs() -> [URL] {
        fileTable.selectedRowIndexes.compactMap { files.indices.contains($0) ? files[$0].url : nil }
    }

    @objc func togglePreview(_ sender: Any?) {
        if let panel = previewWindow, panel.isVisible {
            panel.close()
            return
        }
        let urls = selectedPreviewURLs()
        guard !urls.isEmpty else { return }
        let panel = previewWindow ?? FilePreviewPanel()
        if previewWindow == nil {
            previewWindow = panel
            if UserDefaults.standard.string(forKey: "NSWindow Frame FinderDesk.QuickLook") == nil { panel.center() }
        }
        panel.display(urls)
        panel.makeKeyAndOrderFront(nil)
    }

    func updatePreviewSelection() {
        guard let panel = previewWindow, panel.isVisible else { return }
        panel.display(selectedPreviewURLs())
    }

    func windowWillClose(_ notification: Notification) {
        if notification.object as? NSWindow === window { previewWindow?.close() }
    }
}
