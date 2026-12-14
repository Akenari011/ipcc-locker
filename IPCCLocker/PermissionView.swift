//
//  PermissionView.swift
//  IPCCLocker
//
//  File details: size, Unix mode, owner/group, flags, chmod presets and
//  lock levels (0555/0444 read-only, chflags uchg immutable).
//

import SwiftUI

struct PermissionSheet: View {
    @Environment(\.dismiss) private var dismiss
    let path: String

    @State private var stat = FileStat()
    @State private var loaded = false
    @State private var recursive = false
    @State private var customOctal = ""
    @State private var notice: Notice?
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                Section("路径") {
                    Text(path)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                }
                if !loaded {
                    Section {
                        HStack { Spacer(); ProgressView(); Spacer() }
                    }
                } else if !stat.exists {
                    Section {
                        Text("路径不存在：\(errnoText(stat.errno))").foregroundStyle(.red)
                    }
                } else {
                    infoSection
                    modeSection
                    lockSection
                }
            }
            .navigationTitle("详情与权限")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .alert(item: $notice) { n in
                Alert(title: Text(n.title), message: Text(n.message), dismissButton: .default(Text("好")))
            }
            .task { await load() }
            .overlay(alignment: .top) {
                if working {
                    ProgressView()
                        .padding(10)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                        .padding(.top, 8)
                }
            }
        }
    }

    private var typeText: String {
        if stat.isLink { return stat.linkIsDir ? "符号链接 → 目录" : "符号链接 → 文件" }
        if stat.isDir { return "目录" }
        if stat.isReg { return "文件" }
        return "其他"
    }

    private var presets: [String] {
        if stat.isDir {
            return ["0755", "0700", "0555", "0777", "0000"]
        }
        return ["0644", "0600", "0444", "0666", "0777", "0000"]
    }

    private var lockButtonTitle: String {
        if stat.isDir {
            return recursive ? "只读锁：目录 0555 / 文件 0444（递归）" : "只读锁：目录 0555"
        }
        return "只读锁：文件 0444"
    }

    @ViewBuilder private var infoSection: some View {
        Section("基本信息") {
            LabeledContent("类型", value: typeText)
            if stat.isLink { LabeledContent("链接目标", value: stat.linkTarget) }
            LabeledContent("大小", value: "\(stat.size) 字节（\(humanSize(stat.size))）")
            LabeledContent("修改时间", value: dateString(stat.mtime))
            LabeledContent("状态变更", value: dateString(stat.ctime))
        }
        Section("Unix 权限") {
            LabeledContent("权限位", value: "\(stat.octal)  \(stat.modeString)")
            LabeledContent("所有者", value: "\(stat.owner) (uid \(stat.uid))")
            LabeledContent("用户组", value: "\(stat.group) (gid \(stat.gid))")
            LabeledContent("本进程", value: "uid \(stat.processUid) / gid \(stat.processGid)")
            LabeledContent("r/w/x", value: "\(stat.readable ? "r" : "-")\(stat.writable ? "w" : "-")\(stat.executable ? "x" : "-")")
            LabeledContent("flags", value: stat.flagsString)
            LabeledContent("inode", value: "\(stat.inode)  nlink \(stat.nlink)")
            if !stat.canChmod {
                Text("当前进程不是该项目的所有者：chmod / chflags 预计返回 EPERM。hotd0g 只提供文件访问，不会提权到 root。")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder private var modeSection: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], spacing: 8) {
                ForEach(presets, id: \.self) { p in
                    Button(p) { applyMode(p) }
                        .buttonStyle(.bordered)
                        .font(.system(.footnote, design: .monospaced))
                }
            }
            HStack {
                TextField("自定义八进制（如 0555）", text: $customOctal)
                    .keyboardType(.numbersAndPunctuation)
                    .font(.system(.body, design: .monospaced))
                Button("应用") { applyMode(customOctal) }
            }
        } header: {
            Text("修改 Unix 权限（chmod，仅当前项目）")
        } footer: {
            Text("0755=rwxr-xr-x，0555=r-xr-xr-x（只读+可进入），0444=r--r--r--（只读），0000=完全无权限。")
        }
    }

    @ViewBuilder private var lockSection: some View {
        Section {
            if stat.isDir {
                Toggle("递归应用到目录内全部项目", isOn: $recursive)
            }
            Button {
                applyReadonlyLock()
            } label: {
                Label(lockButtonTitle, systemImage: "lock.fill")
            }
            Button {
                applyChflags(set: true)
            } label: {
                Label(recursive && stat.isDir ? "不可变锁：uchg（递归）" : "不可变锁：uchg",
                      systemImage: "lock.rectangle.on.rectangle")
            }
            Button(role: .destructive) {
                applyUnlock()
            } label: {
                Label(recursive && stat.isDir ? "解除锁定（递归）：0755/0644 + 清除 uchg" : "解除锁定：0755/0644 + 清除 uchg",
                      systemImage: "lock.open")
            }
        } header: {
            Text("锁定")
        } footer: {
            Text("hotd0g 只给你 mobile(501) 权限的文件访问，不是 root，所以：\n• 0555 / 0444：POSIX 只读锁。属主 mobile 仍可 chmod 改回（软锁），但能挡住 CommCenter 等 mobile 进程的写入与替换；目录 0555 还会禁止在其中新建、删除、改名。\n• chflags uchg：不可变标志，连属主也不能写、改名、删除，需先清除 uchg，比 0555 更强。\n• 不能 chown，不能设 schg（需要 root）；项目不属于 mobile 时 chmod/chflags 会返回 EPERM。")
        }
    }

    // MARK: actions

    private func load() async {
        let p = path
        let s = await Task.detached(priority: .userInitiated) { FileStat.load(path: p) }.value
        stat = s
        loaded = true
    }

    private func applyMode(_ raw: String) {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let m = Int32(cleaned, radix: 8), m >= 0, m <= 0o7777 else {
            notice = Notice(title: "权限无效", message: "请输入八进制数 0–7777，例如 0555")
            return
        }
        working = true
        let p = path
        Task.detached(priority: .userInitiated) {
            let raw = hd_chmod_path(p, m) as? [String: Any] ?? [:]
            let ok = (raw["ok"] as? Bool) ?? false
            let err = (raw["errno"] as? NSNumber)?.int32Value ?? 0
            let title = ok ? "已修改权限" : "chmod 失败"
            let msg = ok ? String(format: "%04o", m) : errnoText(err)
            let finalMsg = msg
            await MainActor.run {
                self.working = false
                self.notice = Notice(title: title, message: finalMsg)
                Task { await self.load() }
            }
        }
    }

    private func applyReadonlyLock() {
        working = true
        let p = path
        let isDir = stat.isDir
        let rec = recursive && isDir
        Task.detached(priority: .userInitiated) {
            let raw: [String: Any]
            if rec {
                raw = hd_set_mode_tree(p, 0o555, 0o444, true) as? [String: Any] ?? [:]
            } else {
                raw = hd_chmod_path(p, isDir ? 0o555 : 0o444) as? [String: Any] ?? [:]
            }
            let ok = (raw["ok"] as? Bool) ?? false
            let err = (raw["errno"] as? NSNumber)?.int32Value ?? 0
            let changed = (raw["changed"] as? NSNumber)?.intValue ?? 1
            let failed = (raw["failed"] as? NSNumber)?.intValue ?? 0
            let first = (raw["firstFailedPath"] as? String) ?? ""
            let title = ok ? "已加只读锁" : "只读锁未完全成功"
            var msg: String
            if ok {
                if rec {
                    msg = "修改 \(changed) 项：目录 0555 / 文件 0444"
                } else {
                    msg = isDir ? "目录已设为 0555" : "文件已设为 0444"
                }
            } else {
                msg = "\(errnoText(err))，失败 \(failed) 项"
                if !first.isEmpty { msg += "\n\(first)" }
            }
            let finalMsg = msg
            await MainActor.run {
                self.working = false
                self.notice = Notice(title: title, message: finalMsg)
                Task { await self.load() }
            }
        }
    }

    private func applyChflags(set: Bool) {
        working = true
        let p = path
        let rec = recursive && stat.isDir
        Task.detached(priority: .userInitiated) {
            let raw = hd_set_flags_tree(p, kUF_IMMUTABLE, set, rec) as? [String: Any] ?? [:]
            let ok = (raw["ok"] as? Bool) ?? false
            let err = (raw["errno"] as? NSNumber)?.int32Value ?? 0
            let changed = (raw["changed"] as? NSNumber)?.intValue ?? 0
            let failed = (raw["failed"] as? NSNumber)?.intValue ?? 0
            let first = (raw["firstFailedPath"] as? String) ?? ""
            let title: String
            if ok { title = set ? "已设置 uchg" : "已清除 uchg" }
            else { title = set ? "uchg 设置未完全成功" : "uchg 清除未完全成功" }
            var msg: String
            if ok {
                msg = "修改 \(changed) 项"
            } else {
                msg = "\(errnoText(err))，失败 \(failed) 项"
                if !first.isEmpty { msg += "\n\(first)" }
            }
            let finalMsg = msg
            await MainActor.run {
                self.working = false
                self.notice = Notice(title: title, message: finalMsg)
                Task { await self.load() }
            }
        }
    }

    private func applyUnlock() {
        working = true
        let p = path
        let isDir = stat.isDir
        let rec = recursive && isDir
        Task.detached(priority: .userInitiated) {
            _ = hd_set_flags_tree(p, kUF_IMMUTABLE | kUF_APPEND, false, rec)
            let raw: [String: Any]
            if rec {
                raw = hd_set_mode_tree(p, 0o755, 0o644, true) as? [String: Any] ?? [:]
            } else {
                raw = hd_chmod_path(p, isDir ? 0o755 : 0o644) as? [String: Any] ?? [:]
            }
            let ok = (raw["ok"] as? Bool) ?? false
            let err = (raw["errno"] as? NSNumber)?.int32Value ?? 0
            let title = ok ? "已解除锁定" : "解锁未完全成功"
            let msg: String
            if ok {
                if rec {
                    msg = "目录 0755 / 0644，已清除 uchg"
                } else {
                    msg = isDir ? "目录已设为 0755，已清除 uchg" : "文件已设为 0644，已清除 uchg"
                }
            } else {
                msg = errnoText(err)
            }
            let finalMsg = msg
            await MainActor.run {
                self.working = false
                self.notice = Notice(title: title, message: finalMsg)
                Task { await self.load() }
            }
        }
    }
}
