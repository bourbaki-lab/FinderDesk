import AppKit

final class BrowserColumns: NSSplitView, NSSplitViewDelegate {
    private let prefs = UserDefaults.standard
    private var layingOut = false
    private var draggingDivider = false

    init(frame: NSRect, panes: [NSView]) {
        super.init(frame: frame)
        isVertical = true
        dividerStyle = .thin
        delegate = self
        for pane in panes {
            pane.translatesAutoresizingMaskIntoConstraints = true
            addArrangedSubview(pane)
        }
        sizeColumns()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        if draggingDivider { super.resizeSubviews(withOldSize: oldSize) }
        else { sizeColumns() }
    }

    func sizeColumns() {
        guard !layingOut, subviews.count == 3, bounds.width > 0 else { return }
        layingOut = true
        defer { layingOut = false }
        let width = bounds.width, gap = dividerThickness
        let storedLeft = prefs.object(forKey: "BrowserLeftWidth") as? CGFloat
        let storedPath = prefs.object(forKey: "BrowserPathWidth") as? CGFloat
        let left = min(max(148, storedLeft ?? 210), min(390, max(148, width - 465)))
        let path = min(max(118, storedPath ?? 170), min(360, max(118, width - left - 325 - 2*gap)))
        let edges: [CGFloat] = [0, left+gap, left+gap+path+gap]
        let widths = [left, path, max(1, width-edges[2])]
        for index in 0..<3 {
            subviews[index].frame = NSRect(x:edges[index], y:0, width:widths[index], height:bounds.height)
        }
    }

    override func mouseDown(with event: NSEvent) {
        draggingDivider = true
        super.mouseDown(with: event)
        draggingDivider = false
        if subviews.count == 3 {
            prefs.set(subviews[0].frame.width, forKey: "BrowserLeftWidth")
            prefs.set(subviews[1].frame.width, forKey: "BrowserPathWidth")
        }
    }
    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        index == 0 ? 148 : subviews[0].frame.maxX + dividerThickness + 118
    }
    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposed: CGFloat, ofSubviewAt index: Int) -> CGFloat {
        index == 0 ? min(390, subviews[2].frame.minX - 118 - 2*dividerThickness) :
            min(subviews[0].frame.maxX + dividerThickness + 360, bounds.width - 325 - dividerThickness)
    }
}
