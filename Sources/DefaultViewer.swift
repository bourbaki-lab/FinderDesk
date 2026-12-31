import Foundation

struct DefaultViewerStatus: Equatable {
    let currentViewer: String?
    var isFinderDeskDefault: Bool { currentViewer == DefaultViewer.bundleID }
    var summary: String {
        if isFinderDeskDefault {
            return "기본 파일 뷰어: FinderDesk (NSFileViewer=\(DefaultViewer.bundleID))"
        }
        if let currentViewer, !currentViewer.isEmpty {
            return "기본 파일 뷰어: \(currentViewer) (FinderDesk 미지정)"
        }
        return "기본 파일 뷰어: 시스템 Finder (기본값)"
    }
}

enum DefaultViewer {
    static let bundleID = "local.finderdesk.mac"
    static let enableShellCommand = "defaults write -g NSFileViewer -string \(bundleID)"
    static let disableShellCommand = "defaults delete -g NSFileViewer"

    @discardableResult
    private static func runDefaults(_ arguments: [String]) -> (code: Int32, out: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (process.terminationStatus, text)
        } catch {
            return (-1, "")
        }
    }

    static func status() -> DefaultViewerStatus {
        let res = runDefaults(["read", "-g", "NSFileViewer"])
        if res.code == 0, !res.out.isEmpty {
            return DefaultViewerStatus(currentViewer: res.out)
        }
        return DefaultViewerStatus(currentViewer: nil)
    }

    static func shouldDeleteNSFileViewer(for status: DefaultViewerStatus) -> Bool {
        status.isFinderDeskDefault
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        if enabled {
            let res = runDefaults(["write", "-g", "NSFileViewer", "-string", bundleID])
            return res.code == 0
        } else {
            // Never clobber another third-party file viewer's NSFileViewer setting.
            guard shouldDeleteNSFileViewer(for: status()) else { return true }
            let res = runDefaults(["delete", "-g", "NSFileViewer"])
            return res.code == 0 || status().currentViewer == nil
        }
    }
}
