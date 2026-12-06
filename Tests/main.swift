import AppKit

func check(_ ok: @autoclosure () -> Bool, _ message: String) {
    if !ok() { fatalError(message) }
}
let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
let a = base.appendingPathComponent("경로 A #1+%&", isDirectory: true)
let b = base.appendingPathComponent("창 'B'", isDirectory: true)
let fm = FileManager.default
try fm.createDirectory(at: a, withIntermediateDirectories: true)
try fm.createDirectory(at: b, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: base) }
let file = a.appendingPathComponent(".숨김 +#&.txt")
try Data().write(to: file)
let state = DeskState()
let wa = FinderWindow(number: 12, title: "A", folder: a)
let wb = FinderWindow(number: 15, title: "B", folder: b)
let virtual = FinderWindow(number: 23, title: "가상 위치", folder: nil)
let cold = DeskState()
let incoming = cold.open(base)
cold.clearUnavailableFinder()
cold.sync([wa, wb], pid: 7)
check(cold.sorted.first?.id == incoming, "cold CLI request stays ahead of pre-existing Finder windows")
state.sync([wa, wb], pid: 7)
let aid = SessionID.finder(pid: 7, window: 12), bid = SessionID.finder(pid: 7, window: 15)
check(state.sorted.map(\.id) == [aid, bid], "initial front-to-back")
state.select(bid)
check(state.sorted.map(\.id) == [aid, bid], "select preserves opening order")
check(state.byLastView.map(\.id) == [bid, aid], "recently viewed order follows actual selection")
check(state.previous == aid, "previous is last visited")
state.select(aid)
check(state.previous == bid, "toggle previous")
state.sync([wb, wa], pid: 7)
check(state.sorted.map(\.id) == [aid, bid], "Finder z-order doesn't alter open order")
state.sync([virtual, wb, wa], pid: 7)
check(state.sorted.first?.name == "가상 위치", "new Finder window first")
let id = state.open(base)
check(state.sorted.first?.id == id && state.sorted.count == 4, "new managed folder")
check(state.open(base) == id, "reuse current folder")
check(state.open(b) == bid && state.sorted.count == 4, "reuse open real Finder folder")
state.sync([wa], pid: 7)
check(state.sorted.count == 3 && state.current != nil && state.sorted.contains(where: { $0.folder?.path == cleanURL(b).path && !$0.isFinderLive }), "closed Finder windows stay retained while virtual window disappears")
let restored = DeskState(finderRanks: state.finderRanks)
restored.sync([wa], pid: 7)
check(restored.finderRanks == state.finderRanks, "restore ranks")
state.sync([wa], pid: 19)
check(!state.sorted.contains(where: { $0.id == aid }) && state.sorted.contains(where: { $0.id == SessionID.finder(pid: 19, window: 12) }), "Finder process relaunch rebinds live window")
if let keptB = state.sorted.first(where: { $0.folder?.path == cleanURL(b).path }) {
    state.removeSession(keptB.id)
}
state.closeLocal(id)
check(state.sorted.count == 1 && state.current != nil, "manual removal and close managed session")
check(ancestors(of: a).first?.path == "/" && ancestors(of: a).last?.path == a.path, "component path")
for req in [OpenRequest.open(a), .reveal(file), .reveal(b), .previous] {
    let parsed = OpenRequest.parse(req.link)
    check(parsed?.link.absoluteString == req.link.absoluteString, "URL scheme round trip")
}
let dest = try OpenRequest.reveal(file).destination()!
check(dest.folder.path == a.path && dest.selection?.path == file.path, "reveal selects the file")
let revealFolder = try OpenRequest.reveal(b).destination()!
check(revealFolder.folder.path == base.path && revealFolder.selection?.path == b.path, "reveal a directory")
let openFile = try OpenRequest.open(file).destination()!
check(openFile.selection?.path == file.path, "documents are revealed")
let hidden = try FileRow.read(a, reveal: file)
check(hidden.first?.url.path == file.path, "hidden file reveal")
check(OpenRequest.parse(URL(string: "finderdesk://open?path=relative")!) == nil, "absolute paths only")
print("PASS · Finder 상태, 열린 순서, 직전 전환, 중복 재사용, 가상 위치, 종료, 경로와 파일 표시")
