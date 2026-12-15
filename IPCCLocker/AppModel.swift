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

    func applyStatusBarOverride() {
        let b64 = "YnBsaXN0MDDUAQIDBAUGQkVZJGFyY2hpdmVyWCRvYmplY3RzVCR0b3BYJHZlcnNpb25fEA9OU0tleWVkQXJjaGl2ZXKqBwgPExQsNTg7PlUkbnVsbNMJCgsMDQ5WJGNsYXNzXXN0YXR1c0JhckRhdGFfECdzdXBwcmVzc2VkQmFja2dyb3VuZEFjdGl2aXR5SWRlbnRpZmllcnOACIACgAnSCRAREl1jZWxsdWxhckVudHJ5gAaABFRwb3Zv3xARCRUWFxgZGhscHR4fICEiIyQlJicoKSonJykpJycrKCYpJ1tiYWRnZVN0cmluZ18QFWNhbGxGb3J3YXJkaW5nRW5hYmxlZF8QD2Nyb3NzZmFkZVN0cmluZ18QD2Rpc3BsYXlSYXdWYWx1ZVdlbmFibGVkXxATaXNCb290c3RyYXBDZWxsdWxhcl8QEWxvd0RhdGFNb2RlQWN0aXZlXxASbnVtYmVyU2hhcmluZ1N0YXRlWHJhd1ZhbHVlXxAUc2hvd3NTT1NXaGVuRGlzYWJsZWRcc29zQXZhaWxhYmxlVnN0YXR1c1ZzdHJpbmdcc3VmZml4U3RyaW5nVHR5cGVfEBJ3aWZpQ2FsbGluZ0VuYWJsZWSABQAIgAMQAAkQBdItLi8wWCRjbGFzc2VzWiRjbGFzc25hbWWlMDEyMzRfEBxTVFN0YXR1c0JhckRhdGFDZWxsdWxhckVudHJ5XxAbU1RTdGF0dXNCYXJEYXRhTmV0d29ya0VudHJ5XxAbU1RTdGF0dXNCYXJEYXRhSW50ZWdlckVudHJ5XxAUU1RTdGF0dXNCYXJEYXRhRW50cnlYTlNPYmplY3TSLS42N6I3NF8QD1NUU3RhdHVzQmFyRGF0YdItLjk6ojo0VU5TU2V00i0uPD2iPTRfEC5fU0JTeXN0ZW1TdGF0dXNTdGF0dXNCYXJPdmVycmlkZXNBcmNoaXZlUmVjb3Jk0gk/QEFaTlMub2JqZWN0c4AHoNFDRFRyb290gAESAAGGoAAIABEAGwAkACkAMgBEAE8AVQBcAGMAcQCbAJ0AnwChAKYAtAC2ALgAvQDiAO4BBgEYASoBMgFIAVwBcAXkBegGPAZwBowGqAbcBvAHBAdYB2AHZAdsB3QHfAeEB4wHmAe8B+gIAAh8CPQJbAnICewKAAoMClQKaAp0CowKoAqsC3ALhAuwC7gLvAvIC9wL5AAAAAAAAAgEAAAAAAAAARgAAAAAAAAAAAAAAAAAAAvs="
        Task.detached(priority: .userInitiated) { [weak self] in
            var msg = ""
            let g = hd_fid_grant("/private/var/mobile/Library") as? [String: Any] ?? [:]
            let gok = (g["ok"] as? Bool) ?? false
            let gp = (g["resolved"] as? String) ?? ""
            msg += "grantLibrary=\(gok) resolved=\(gp)\n"
            let path = "/private/var/mobile/Library/SpringBoard/StatusBarOverrides.archive"
            let st = hd_stat_full(path) as? [String: Any] ?? [:]
            let exists = (st["exists"] as? Bool) ?? false
            msg += "exists=\(exists) mode=\(st["octal"] ?? "-") size=\(st["size"] ?? 0)\n"
            if exists {
                let cp = hd_copy_path(path, path + ".bak") as? [String: Any] ?? [:]
                msg += "backup ok=\((cp["ok"] as? Bool) ?? false)\n"
            }
            let data = Data(base64Encoded: b64) ?? Data()
            let w = hd_write_file(path, data, 0o644) as? [String: Any] ?? [:]
            let wok = (w["ok"] as? Bool) ?? false
            msg += "write ok=\(wok) bytes=\(data.count) errno=\((w["errno"] as? NSNumber)?.intValue ?? 0)"
            DispatchQueue.main.async {
                self?.appendLog("statusbar override: " + msg)
                self?.showNotice("StatusBarOverrides", msg)
            }
        }
    }
}
