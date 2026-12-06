import AppKit

final class BrowserTable: NSTableView {
    var onFocus: (() -> Void)?
    var onReturn: (() -> Void)?
    var onSpace: (() -> Void)?
    var onDelete: (() -> Void)?
    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result { onFocus?() }
        return result
    }
    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " ", event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty, let onSpace {
            onSpace()
        } else if event.keyCode == 36, event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty, let onReturn {
            onReturn()
        } else if (event.keyCode == 51 || event.keyCode == 117), event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty, let onDelete {
            onDelete()
        } else { super.keyDown(with: event) }
    }
}

func caption(_ string: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSTextField {
    let label = NSTextField(labelWithString: string)
    label.font = .systemFont(ofSize: size, weight: weight)
    label.lineBreakMode = .byTruncatingMiddle
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    label.maximumNumberOfLines = 1
    return label
}

final class FolderCell: NSTableCellView {
    let glyph = NSImageView()
    let title = caption("", size: 13, weight: .medium)
    let subtitle = caption("", size: 10.5)
    private var leading: NSLayoutConstraint!
    var thumbnailTicket: UUID?

    func stopThumbnail() {
        if let thumbnailTicket { Thumbnails.shared.cancel(thumbnailTicket) }
        thumbnailTicket = nil
    }

    override func prepareForReuse() {
        stopThumbnail()
        super.prepareForReuse()
    }

    func setIndent(_ amount: CGFloat) { leading.constant = 4 + amount }

    init(detailed: Bool, preview: Bool = false) {
        let icon = glyph
        super.init(frame: .zero)
        let views: [NSView] = detailed ? [title, subtitle] : [title]
        let words = NSStackView(views: views)
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 1
        for view in [icon, words] { view.translatesAutoresizingMaskIntoConstraints = false; addSubview(view) }
        subtitle.textColor = .secondaryLabelColor
        glyph.imageScaling = .scaleProportionallyDown
        leading = icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4)
        NSLayoutConstraint.activate([
            leading,
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: preview ? 46 : (detailed ? 21 : 17)),
            icon.heightAnchor.constraint(equalToConstant: preview ? 33 : (detailed ? 21 : 17)),
            words.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            words.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            words.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
}

// Sidebars share the system sidebar material, including the inactive-window state.
func pane(_ content: NSView, sidebar: Bool, insets: NSEdgeInsets = .init(top: 12, left: 12, bottom: 8, right: 12)) -> NSViewController {
    let controller = NSViewController()
    let root: NSView
    if sidebar {
        let effect = NSVisualEffectView()
        effect.material = .sidebar
        effect.blendingMode = .withinWindow
        root = effect
    } else {
        root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
    }
    controller.view = root
    content.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(content)
    NSLayoutConstraint.activate([
        content.topAnchor.constraint(equalTo: root.topAnchor, constant: insets.top),
        content.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: insets.left),
        content.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -insets.right),
        content.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -insets.bottom)
    ])
    return controller
}

func vertical(_ views: [NSView], spacing: CGFloat) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = spacing
    for v in views { v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
    return stack
}

func scrollTable(_ table: BrowserTable, columns: [(String, String, CGFloat)], sourceList: Bool) -> NSScrollView {
    table.style = sourceList ? .sourceList : .plain
    table.allowsEmptySelection = true
    table.allowsMultipleSelection = !sourceList
    table.usesAlternatingRowBackgroundColors = false
    table.columnAutoresizingStyle = sourceList ? .lastColumnOnlyAutoresizingStyle : .noColumnAutoresizing
    table.focusRingType = .none
    for (id, title, width) in columns {
        let c = NSTableColumn(identifier: .init(id))
        c.title = title
        c.width = width
        c.minWidth = id == "name" ? 108 : 38
        if id == "name" { c.resizingMask = [.autoresizingMask, .userResizingMask] }
        if !sourceList {
            c.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: id == "name")
        }
        table.addTableColumn(c)
    }
    if sourceList { table.headerView = nil }
    table.backgroundColor = .clear
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = !sourceList
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    scroll.documentView = table
    scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
    return scroll
}

func scrollOutline(_ outline: NSOutlineView) -> NSScrollView {
    outline.style = .sourceList
    outline.headerView = nil
    outline.rowHeight = 25
    outline.indentationPerLevel = 13
    outline.allowsEmptySelection = true
    outline.allowsMultipleSelection = false
    outline.focusRingType = .none
    outline.backgroundColor = .clear
    let col = NSTableColumn(identifier: .init("favorite"))
    col.resizingMask = .autoresizingMask
    outline.addTableColumn(col)
    outline.outlineTableColumn = col
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = false
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    scroll.documentView = outline
    scroll.setContentHuggingPriority(.defaultLow, for: .vertical)
    return scroll
}
