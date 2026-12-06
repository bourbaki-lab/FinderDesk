import AppKit
import ApplicationServices

private typealias Descriptor = NSAppleEventDescriptor

private func code(_ text: String) -> UInt32 {
    text.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
}

struct FinderFailure: LocalizedError {
    let status: Int
    var errorDescription: String? {
        switch status {
        case -1743, -1744: return "열린 창을 보려면 Finder 자동화를 허용하세요."
        case -1712: return "Finder 응답을 기다리는 중입니다."
        case -1728: return "Finder에서 이 창을 닫았거나 이동했습니다."
        default: return "Finder 연결 오류 (\(status))"
        }
    }
}

private func specifier(_ kind: String, of parent: Descriptor = .null(),
                       form: String, key: Descriptor) -> Descriptor {
    let record = Descriptor.record()
    record.setDescriptor(Descriptor(typeCode: code(kind)), forKeyword: code("want"))
    record.setDescriptor(parent, forKeyword: code("from"))
    record.setDescriptor(Descriptor(enumCode: code(form)), forKeyword: code("form"))
    record.setDescriptor(key, forKeyword: code("seld"))
    // The object specifier record is constructed locally with all four required keys.
    return record.coerce(toDescriptorType: code("obj "))!
}

private func property(_ name: String, of container: Descriptor) -> Descriptor {
    specifier("prop", of: container, form: "prop", key: Descriptor(typeCode: code(name)))
}

private func send(_ command: String, object: Descriptor, value: Descriptor? = nil,
                  target: Descriptor) throws -> Descriptor {
    let event = Descriptor(eventClass: code("core"), eventID: code(command), targetDescriptor: target,
                           returnID: -1, transactionID: 0)
    event.setParam(object, forKeyword: code("----"))
    if let value { event.setParam(value, forKeyword: code("data")) }
    let reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 3)
    if let error = reply.paramDescriptor(forKeyword: code("errn")), error.int32Value != 0 {
        throw FinderFailure(status: Int(error.int32Value))
    }
    return reply.paramDescriptor(forKeyword: code("----")) ?? .null()
}

enum FinderBridge {
    static func permission(pid: Int32, ask: Bool) -> OSStatus {
        let target = Descriptor(processIdentifier: pid)
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, code("core"), code("getd"), ask)
    }

    static func snapshot(pid: Int32) throws -> [FinderWindow] {
        var lastError: Error?
        for attempt in 0..<3 {
            do {
                return try snapshotOnce(pid: pid)
            } catch let failure as FinderFailure where failure.status == -1728 && attempt < 2 {
                lastError = failure
                Thread.sleep(forTimeInterval: 0.04)
            }
        }
        throw lastError ?? FinderFailure(status: -1728)
    }

    private static func snapshotOnce(pid: Int32) throws -> [FinderWindow] {
        let target = Descriptor(processIdentifier: pid)
        var all = code("all ")
        let ordinal = Descriptor(descriptorType: code("abso"), bytes: &all, length: MemoryLayout.size(ofValue: all))!
        let windows = specifier("brow", form: "indx", key: ordinal)
        let ids = try send("getd", object: property("ID  ", of: windows), target: target)
        guard ids.numberOfItems > 0 else { return [] }
        let names = try send("getd", object: property("pnam", of: windows), target: target)
        let urls = try? send("getd", object: property("pURL", of: property("fvtg", of: windows)), target: target)
        // Each bulk query is a separate Finder event. Discard the batch if a window
        // moved in the z-order or closed between reads, so paths never change owners.
        let finalIDs = try send("getd", object: property("ID  ", of: windows), target: target)
        guard ids.data == finalIDs.data, ids.numberOfItems == names.numberOfItems else {
            throw FinderFailure(status: -1728)
        }
        return (1...ids.numberOfItems).compactMap { i in
            guard let number = ids.atIndex(i)?.int32Value else { return nil }
            var raw: String?
            if let urls, urls.numberOfItems == ids.numberOfItems {
                raw = urls.atIndex(i)?.stringValue
            } else {
                let window = specifier("brow", form: "ID  ", key: Descriptor(int32: number))
                raw = try? send("getd", object: property("pURL", of: property("fvtg", of: window)), target: target).stringValue
            }
            let url = raw.flatMap(URL.init(string:)).flatMap { $0.isFileURL ? $0 : nil }
            return FinderWindow(number: number, title: names.atIndex(i)?.stringValue ?? "Finder", folder: url)
        }
    }

    static func navigate(pid: Int32, window: Int32, to folder: URL) throws {
        let windowRef = specifier("brow", form: "ID  ", key: Descriptor(int32: window))
        _ = try send("setd", object: property("fvtg", of: windowRef), value: Descriptor(fileURL: folder),
                     target: Descriptor(processIdentifier: pid))
    }

    static func close(pid: Int32, window: Int32) throws {
        let ref = specifier("brow", form: "ID  ", key: Descriptor(int32: window))
        _ = try send("clos", object: ref, target: Descriptor(processIdentifier: pid))
    }

    static func raise(pid: Int32, window: Int32) throws {
        let target = Descriptor(processIdentifier: pid)
        let windowRef = specifier("brow", form: "ID  ", key: Descriptor(int32: window))
        _ = try send("setd", object: property("wshd", of: windowRef), value: Descriptor(boolean: false), target: target)
        _ = try send("setd", object: property("pidx", of: windowRef), value: Descriptor(int32: 1), target: target)
    }
}
