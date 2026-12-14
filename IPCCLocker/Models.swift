//
//  Models.swift
//  IPCCLocker
//

import Foundation

let kRootPath = "/private/var/mobile/Library/Carrier Bundles"
let kLibraryPath = "/private/var/mobile/Library"

let kUF_IMMUTABLE: UInt32 = 0x0000_0002
let kUF_APPEND: UInt32 = 0x0000_0004

func errnoText(_ e: Int32) -> String {
    if e == 0 { return "" }
    return "\(String(cString: strerror(e))) (errno \(e))"
}

func humanSize(_ n: UInt64) -> String {
    if n < 1024 { return "\(n) B" }
    let units = ["KB", "MB", "GB", "TB"]
    var v = Double(n) / 1024.0
    var i = 0
    while v >= 1024.0 && i < units.count - 1 {
        v /= 1024.0
        i += 1
    }
    return String(format: "%.1f %@", v, units[i])
}

func dateString(_ ts: Double) -> String {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return f.string(from: Date(timeIntervalSince1970: ts))
}

func isValidFileName(_ s: String) -> Bool {
    if s.isEmpty || s == "." || s == ".." { return false }
    if s.contains("/") || s.contains("\0") { return false }
    if s.utf8.count > 255 { return false }
    return true
}

struct Notice: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

struct FileEntry: Identifiable, Hashable, Sendable {
    let name: String
    let path: String
    let isDir: Bool
    let isLink: Bool
    let linkTarget: String
    let linkIsDir: Bool
    let size: UInt64
    let mode: UInt16
    let modeString: String
    let octal: String
    let uid: UInt32
    let gid: UInt32
    let mtime: Double
    let flags: UInt32
    let flagsString: String
    let readable: Bool
    let writable: Bool

    var id: String { path }
    var isDirLike: Bool { isDir || linkIsDir }
    var isLocked: Bool { (flags & kUF_IMMUTABLE) != 0 || (mode & 0o222) == 0 }

    static func parse(_ any: Any) -> FileEntry? {
        guard let d = any as? [String: Any], let name = d["name"] as? String else { return nil }
        return FileEntry(
            name: name,
            path: (d["path"] as? String) ?? name,
            isDir: (d["isDir"] as? Bool) ?? false,
            isLink: (d["isLink"] as? Bool) ?? false,
            linkTarget: (d["linkTarget"] as? String) ?? "",
            linkIsDir: (d["linkIsDir"] as? Bool) ?? false,
            size: (d["size"] as? NSNumber)?.uint64Value ?? 0,
            mode: (d["mode"] as? NSNumber)?.uint16Value ?? 0,
            modeString: (d["modeString"] as? String) ?? "",
            octal: (d["octal"] as? String) ?? "",
            uid: (d["uid"] as? NSNumber)?.uint32Value ?? 0,
            gid: (d["gid"] as? NSNumber)?.uint32Value ?? 0,
            mtime: (d["mtime"] as? NSNumber)?.doubleValue ?? 0,
            flags: (d["flags"] as? NSNumber)?.uint32Value ?? 0,
            flagsString: (d["flagsString"] as? String) ?? "-",
            readable: (d["readable"] as? Bool) ?? false,
            writable: (d["writable"] as? Bool) ?? false
        )
    }
}

struct ListResult: Sendable {
    let ok: Bool
    let errno: Int32
    let entries: [FileEntry]

    static func load(path: String) -> ListResult {
        let raw = hd_list_extended(path) as? [String: Any] ?? [:]
        let arr = raw["entries"] as? [Any] ?? []
        return ListResult(
            ok: (raw["ok"] as? Bool) ?? false,
            errno: (raw["errno"] as? NSNumber)?.int32Value ?? 0,
            entries: arr.compactMap { FileEntry.parse($0) }
        )
    }
}

struct FileStat: Sendable {
    var exists = false
    var isDir = false
    var isLink = false
    var isReg = false
    var linkTarget = ""
    var linkIsDir = false
    var size: UInt64 = 0
    var mode: UInt16 = 0
    var modeString = ""
    var octal = ""
    var uid: UInt32 = 0
    var gid: UInt32 = 0
    var owner = ""
    var group = ""
    var mtime: Double = 0
    var ctime: Double = 0
    var flags: UInt32 = 0
    var flagsString = "-"
    var inode: UInt64 = 0
    var nlink: UInt32 = 0
    var readable = false
    var writable = false
    var executable = false
    var canChmod = false
    var processUid: UInt32 = 0
    var processGid: UInt32 = 0
    var errno: Int32 = 0

    static func load(path: String) -> FileStat {
        var s = FileStat()
        let d = hd_stat_full(path) as? [String: Any] ?? [:]
        s.exists = (d["exists"] as? Bool) ?? false
        s.errno = (d["errno"] as? NSNumber)?.int32Value ?? 0
        s.processUid = (d["processUid"] as? NSNumber)?.uint32Value ?? 0
        s.processGid = (d["processGid"] as? NSNumber)?.uint32Value ?? 0
        guard s.exists else { return s }
        s.isDir = (d["isDir"] as? Bool) ?? false
        s.isLink = (d["isLink"] as? Bool) ?? false
        s.isReg = (d["isReg"] as? Bool) ?? false
        s.linkTarget = (d["linkTarget"] as? String) ?? ""
        s.linkIsDir = (d["linkIsDir"] as? Bool) ?? false
        s.size = (d["size"] as? NSNumber)?.uint64Value ?? 0
        s.mode = (d["mode"] as? NSNumber)?.uint16Value ?? 0
        s.modeString = (d["modeString"] as? String) ?? ""
        s.octal = (d["octal"] as? String) ?? ""
        s.uid = (d["uid"] as? NSNumber)?.uint32Value ?? 0
        s.gid = (d["gid"] as? NSNumber)?.uint32Value ?? 0
        s.owner = (d["owner"] as? String) ?? ""
        s.group = (d["group"] as? String) ?? ""
        s.mtime = (d["mtime"] as? NSNumber)?.doubleValue ?? 0
        s.ctime = (d["ctime"] as? NSNumber)?.doubleValue ?? 0
        s.flags = (d["flags"] as? NSNumber)?.uint32Value ?? 0
        s.flagsString = (d["flagsString"] as? String) ?? "-"
        s.inode = (d["inode"] as? NSNumber)?.uint64Value ?? 0
        s.nlink = (d["nlink"] as? NSNumber)?.uint32Value ?? 0
        s.readable = (d["readable"] as? Bool) ?? false
        s.writable = (d["writable"] as? Bool) ?? false
        s.executable = (d["executable"] as? Bool) ?? false
        s.canChmod = (d["canChmod"] as? Bool) ?? false
        return s
    }
}
