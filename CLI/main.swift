import AppKit
import Darwin

func fail(_ message: String, _ status: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data(("finderdesk: " + message + "\n").utf8))
    exit(status)
}

let usage = """
사용법
  finderdesk open <폴더 또는 파일> ...    폴더 열기, 파일은 상위 폴더에서 선택
  finderdesk reveal <경로> ...           파일 또는 폴더를 상위 폴더에서 선택
  finderdesk previous                   직전에 보던 열린 창으로 전환
  finderdesk default-viewer [on|off|status]  macOS 기본 파일 뷰어(NSFileViewer) 설정·조회
  finderdesk --version                  설치된 FinderDesk 버전 출력
  finderdesk                            앱 열기
"""

let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
let bundle = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

var arguments = Array(CommandLine.arguments.dropFirst())
let verb = arguments.isEmpty ? "activate" : arguments.removeFirst()
if ["-h", "--help", "help"].contains(verb) { print(usage); exit(0) }
if ["-v", "--version", "version"].contains(verb) {
    let ver = (Bundle(url: bundle)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.4.0"
    print("FinderDesk \(ver)")
    exit(0)
}
if verb == "default-viewer" {
    let mode = arguments.first ?? "status"
    switch mode {
    case "status":
        print(DefaultViewer.status().summary)
        exit(0)
    case "on", "enable":
        guard DefaultViewer.setEnabled(true) else { fail("기본 파일 뷰어 설정에 실패했습니다.") }
        print(DefaultViewer.status().summary)
        exit(0)
    case "off", "disable":
        guard DefaultViewer.setEnabled(false) else { fail("기본 파일 뷰어 복원에 실패했습니다.") }
        print(DefaultViewer.status().summary)
        exit(0)
    default:
        fail(usage, 2)
    }
}
if arguments.first == "--" { arguments.removeFirst() }
let requests: [OpenRequest]
switch verb {
case "activate", "previous":
    guard arguments.isEmpty else { fail(usage, 2) }
    requests = verb == "previous" ? [.previous] : []
case "open", "reveal":
    guard !arguments.isEmpty else { fail(usage, 2) }
    requests = arguments.map { arg in
        let path = (arg as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)).standardizedFileURL
        let request: OpenRequest = verb == "reveal" ? .reveal(url) : .open(url)
        do { _ = try request.destination() } catch { fail(error.localizedDescription) }
        return request
    }
default: fail(usage, 2)
}

// The CLI lives in Contents/Helpers. Resolve even when invoked via ~/.local/bin.
guard Bundle(url: bundle)?.bundleIdentifier == "local.finderdesk.mac" else {
    fail("FinderDesk.app 안의 실행 파일 또는 앱에 연결된 finderdesk 명령을 사용하세요.")
}
let configuration = NSWorkspace.OpenConfiguration()
configuration.activates = true
let complete: (NSRunningApplication?, Error?) -> Void = { _, error in
    if let error { fail(error.localizedDescription) }
    exit(0)
}
if requests.isEmpty {
    NSWorkspace.shared.openApplication(at: bundle, configuration: configuration, completionHandler: complete)
} else {
    NSWorkspace.shared.open(requests.map(\.link), withApplicationAt: bundle, configuration: configuration, completionHandler: complete)
}
RunLoop.main.run()
