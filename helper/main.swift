// The "hands and eyes" of the agent. It lists the controls in one app's window
// and presses one of them. It has no AI and makes no network connections.
//
// Python starts this app and passes the path of a private Unix socket. Each
// request and each answer is one line of JSON. The helper quits when the socket
// closes. The text inside fields is never read, and password fields are skipped.
import AppKit
import ApplicationServices
import Foundation

struct Snapshot {
    let id: Int
    let pid: pid_t
    let controls: [Control]
}

// MARK: - Requests

var snapshot: Snapshot?
var counter = 0

func regularApps() -> [NSRunningApplication] {
    NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
}

func handle(_ request: [String: Any]) throws -> [String: Any] {
    let command = request["cmd"] as? String ?? ""
    switch command {
    case "status":
        return ["trusted": AXIsProcessTrusted()]
    case "ask_permission":
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return ["trusted": AXIsProcessTrustedWithOptions(options)]
    case "apps":
        return ["apps": regularApps().compactMap { $0.localizedName }.sorted()]
    default:
        break
    }
    guard AXIsProcessTrusted() else {
        throw Failure(code: "no_permission", message: "Accessibility permission is off.")
    }
    switch command {
    case "list":
        let wantedApp = (request["app"] as? String ?? "").lowercased()
        let found = regularApps().filter {
            $0.localizedName?.lowercased() == wantedApp
                || $0.bundleIdentifier?.lowercased() == wantedApp
        }
        guard let app = found.first else {
            throw Failure(code: "no_app", message: "That app isn't running.")
        }
        let result = try scan(app.processIdentifier)
        counter += 1
        snapshot = Snapshot(id: counter, pid: app.processIdentifier, controls: result.controls)
        let controls: [[String: Any]] = result.controls.enumerated().map { index, control in
            [
                "id": index + 1, "kind": kinds[control.role] ?? control.role,
                "name": control.name, "enabled": control.enabled,
                "frame": [
                    Double(control.frame.minX), Double(control.frame.minY),
                    Double(control.frame.width), Double(control.frame.height),
                ],
            ]
        }
        return [
            "snapshot": counter, "window": result.title, "partial": result.partial,
            "controls": controls,
        ]
    case "press":
        guard let saved = snapshot, saved.id == request["snapshot"] as? Int else {
            throw Failure(code: "stale", message: "That list is out of date. List again.")
        }
        guard let id = request["id"] as? Int, id >= 1, id <= saved.controls.count else {
            throw Failure(code: "bad_id", message: "There's no control with that number.")
        }
        let done = try press(saved.controls[id - 1], saved.pid)
        return [
            "name": done.name, "method": done.method, "refound": done.refound,
            "confirmed": done.confirmed,
        ]
    default:
        throw Failure(code: "bad_command", message: "Unknown command.")
    }
}

func answer(_ line: String) -> Data {
    var reply: [String: Any]
    do {
        guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)),
            let request = object as? [String: Any]
        else { throw Failure(code: "bad_request", message: "That wasn't valid JSON.") }
        reply = try handle(request)
        reply["ok"] = true
    } catch let failure as Failure {
        reply = ["ok": false, "code": failure.code, "message": failure.message]
    } catch {
        reply = ["ok": false, "code": "failed", "message": "\(error)"]
    }
    let data = try? JSONSerialization.data(withJSONObject: reply)
    return (data ?? Data(#"{"ok":false,"code":"failed","message":"Encoding failed"}"#.utf8))
        + Data([10])
}

// MARK: - Connection

func connectTo(_ path: String) -> Int32? {
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return nil }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
    let size = socklen_t(MemoryLayout<sockaddr_un>.size)
    let status = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(descriptor, $0, size)
        }
    }
    return status == 0 ? descriptor : nil
}

signal(SIGPIPE, SIG_IGN)
guard CommandLine.arguments.count == 2, let descriptor = connectTo(CommandLine.arguments[1])
else {
    FileHandle.standardError.write(Data("Start this through agent.py.\n".utf8))
    exit(1)
}

let application = NSApplication.shared
application.setActivationPolicy(.accessory)

// Read on another thread. AppKit and the requests stay on the main one.
Thread.detachNewThread {
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    var buffer = Data()
    while true {
        let chunk = handle.availableData
        if chunk.isEmpty { exit(0) }
        buffer.append(chunk)
        while let end = buffer.firstIndex(of: 10) {
            let line = String(decoding: buffer[buffer.startIndex..<end], as: UTF8.self)
            buffer = Data(buffer[buffer.index(after: end)...])
            let reply = DispatchQueue.main.sync { answer(line) }
            do { try handle.write(contentsOf: reply) } catch { exit(0) }
        }
    }
}
application.run()
