//
//  AppModel.swift
//  IPCCLocker
//

import Foundation
import Combine

final class AppModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case working
        case ready
        case failed(String)
    }

    @Published var phase: Phase = .idle
    @Published var logs: [String] = []
    @Published var bootSummary = ""
    @Published var notice: Notice?
    @Published var clipboardPath: String?
    @Published var showLog = false

    let root = kRootPath

    private var loggerInstalled = false
    private var booting = false

    init() {
        installLogger()
    }

    func installLogger() {
        if loggerInstalled { return }
        loggerInstalled = true
        hd_set_logger { [weak self] line in
            let s = line ?? ""
            DispatchQueue.main.async {
                self?.appendLog(s)
            }
        }
    }

    func appendLog(_ s: String) {
        logs.append(s)
        if logs.count > 500 {
            logs.removeFirst(logs.count - 500)
        }
    }

    func showNotice(_ title: String, _ message: String) {
        notice = Notice(title: title, message: message)
    }

    func bootstrap() {
        if booting { return }
        booting = true
        phase = .working
        appendLog("== bootstrap ==")
        Task.detached(priority: .userInitiated) { [weak self] in
            let raw = hd_bootstrap(kRootPath) as? [String: Any] ?? [:]
            let summary = AppModel.summarizeBootstrap(raw)
            let ok = (raw["ok"] as? Bool) ?? false
            let err = (raw["error"] as? String) ?? "授权失败（未知错误）"
            DispatchQueue.main.async {
                guard let self else { return }
                self.booting = false
                self.bootSummary = summary
                if ok {
                    self.phase = .ready
                } else {
                    self.phase = .failed(err)
                }
            }
        }
    }

    static func summarizeBootstrap(_ raw: [String: Any]) -> String {
        var lines: [String] = []
        let connect = raw["connect"] as? [String: Any] ?? [:]
        let ctrl = (connect["control"] as? String) ?? (connect["error"] as? String) ?? "?"
        lines.append("XPC: \(ctrl)")

        if let g = raw["grantDirect"] as? [String: Any] {
            let ok = (g["ok"] as? Bool) ?? false
            let resolved = (g["resolved"] as? String) ?? (g["resolvedPath"] as? String) ?? "-"
            let token = (g["tokenClass"] as? String) ?? "-"
            lines.append("direct fid grant: ok=\(ok) resolved=\(resolved) token=\(token)")
            if let detail = g["detail"] as? String, !detail.isEmpty {
                lines.append("  detail: \(detail)")
            }
            if let stage = g["stage"] as? String {
                lines.append("  stage: \(stage)")
            }
        }
        if let g = raw["grantLibrary"] as? [String: Any] {
            let ok = (g["ok"] as? Bool) ?? false
            let resolved = (g["resolved"] as? String) ?? "-"
            let token = (g["tokenClass"] as? String) ?? "-"
            lines.append("library fallback grant: ok=\(ok) resolved=\(resolved) token=\(token)")
        }
        let count = (raw["entryCount"] as? NSNumber)?.intValue ?? -1
        lines.append("entries: \(count)")
        if let st = raw["status"] as? [String: Any] {
            let exists = (st["exists"] as? Bool) ?? false
            let readable = (st["readable"] as? Bool) ?? false
            let writable = (st["writable"] as? Bool) ?? false
            lines.append("status: exists=\(exists) readable=\(readable) writable=\(writable)")
        }
        if let e = raw["error"] as? String {
            lines.append("error: \(e)")
        }
        return lines.joined(separator: "\n")
    }
}
