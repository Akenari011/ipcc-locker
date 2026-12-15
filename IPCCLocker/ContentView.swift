//
//  ContentView.swift
//  IPCCLocker
//
//  Minimal file manager for /private/var/mobile/Library/Carrier Bundles.
//

import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            switch model.phase {
            case .ready:
                BrowserView()
            case .idle, .working, .failed:
                BootstrapView()
            }
        }
        .alert(item: $model.notice) { n in
            Alert(title: Text(n.title), message: Text(n.message), dismissButton: .default(Text("好")))
        }
    }
}

// MARK: - Bootstrap

struct BootstrapView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("IPCC Locker").font(.title3.bold())
                        Text("/var/mobile/Library/Carrier Bundles").font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 12) {
                        phaseIcon
                        Text(phaseText).font(.footnote)
                    }
                }

                Section("操作") {
                    Button {
                        model.bootstrap()
                    } label: {
                        Label(model.phase == .working ? "正在授权…" : "重新授权", systemImage: "key.horizontal")
                    }
                    .disabled(model.phase == .working)
                    Button {
                        model.showLog = true
                    } label: {
                        Label("查看 hotd0g 日志", systemImage: "text.alignleft")
                    }
                }

                if !model.bootSummary.isEmpty {
                    Section("授权结果") {
                        Text(model.bootSummary)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("IPCC Locker")
            .task {
                if model.phase == .idle { model.bootstrap() }
            }
            .sheet(isPresented: $model.showLog) {
                NavigationStack { LogView() }
            }
        }
    }

    @ViewBuilder private var phaseIcon: some View {
        switch model.phase {
        case .idle:
            Image(systemName: "circle.dashed").foregroundStyle(.secondary)
        case .working:
            ProgressView()
        case .ready:
            Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        }
    }

    private var phaseText: String {
        switch model.phase {
        case .idle:
            return "未授权"
        case .working:
            return "正在通过 hotd0g 获取沙盒扩展…（首次需扫描 inode，约 10–30 秒）"
        case .ready:
            return "已获得 Carrier Bundles 访问权限"
        case .failed(let e):
            return "授权失败：\(e)"
        }
    }
}

struct LogView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(model.logs.indices, id: \.self) { i in
                    Text(model.logs[i])
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(12)
        }
        .navigationTitle("hotd0g 日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("清空") { model.logs.removeAll() }
            }
        }
    }
}

// MARK: - Browser

struct BrowserView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            FileListView(path: model.root, isRoot: true)
                .navigationDestination(for: String.self) { p in
                    FileListView(path: p, isRoot: false)
                }
        }
    }
}

struct FileListView: View {
    @EnvironmentObject var model: AppModel
    let path: String
    var isRoot: Bool = false

    @State private var entries: [FileEntry] = []
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var activeSheet: ActiveSheet?
    @State private var deleteTarget: FileEntry?
    @State private var working = false

    var body: some View {
        List {
            if isRoot { rootLockSection }
            contentSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle(titleText)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .task(id: path) { await reload() }
        .refreshable { await reload() }
        .sheet(item: $activeSheet) { sheet in sheetView(sheet) }
        .confirmationDialog("确认删除", isPresented: deleteBinding, presenting: deleteTarget) { t in
            Button("删除 \(t.name)", role: .destructive) { performDelete(t) }
            Button("取消", role: .cancel) { deleteTarget = nil }
        } message: { t in
            Text(t.isDirLike ? "将递归删除目录及其中全部内容，无法撤销。" : "删除后无法撤销。")
        }
        .overlay(alignment: .top) {
            if working {
                ProgressView()
                    .padding(10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .padding(.top, 8)
            }
        }
    }

    private var titleText: String {
        if path == model.root { return "Carrier Bundles" }
        return (path as NSString).lastPathComponent
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } })
    }

    @ViewBuilder private var rootLockSection: some View {
        Section {
            NavigationLink {
                StatusBarOverridesView()
            } label: {
                Label("状态栏覆写（自定义名称 / 信号 / 备份）", systemImage: "textformat")
            }
        } header: {
            Text("iOS 27 状态栏覆写（StatusBarOverrides）")
        } footer: {
            Text("写 /var/mobile/Library/SpringBoard/StatusBarOverrides.archive；可自定义名称与信号显示，带备份列表。")
        }
        Section {
            HStack(spacing: 12) {
                Button {
                    lockTree(lock: true)
                } label: {
                    Label("锁定 IPCC", systemImage: "lock.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    lockTree(lock: false)
                } label: {
                    Label("解锁", systemImage: "lock.open")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        } header: {
            Text("IPCC 锁定")
        } footer: {
            Text("Carrier Helper 思路：目录 0555 / 文件 0444，阻止 CommCenter 改写 Carrier Bundle。要更强锁定，可长按项目 → 详情 → 添加 uchg 不可变标志。")
        }
    }

    @ViewBuilder private var contentSection: some View {
        if isLoading && entries.isEmpty {
            Section {
                HStack { Spacer(); ProgressView(); Spacer() }
            }
        } else if let err = loadError {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("无法列出目录", systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    Text(err).font(.caption).textSelection(.enabled)
                    Text(path)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    Button("重新加载") { _ = Task { await reload() } }
                }
            }
        } else if entries.isEmpty {
            Section {
                Text("空目录").foregroundStyle(.secondary)
            }
        } else {
            Section("\(entries.count) 项") {
                ForEach(entries) { e in
                    row(for: e)
                }
            }
        }
    }

    @ViewBuilder private func row(for e: FileEntry) -> some View {
        if e.isDir && !e.isLink {
            NavigationLink(value: e.path) { rowLabel(e) }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) { deleteTarget = e } label: { Label("删除", systemImage: "trash") }
                    Button { activeSheet = ActiveSheet(kind: .permission(e.path)) } label: { Label("详情", systemImage: "info.circle") }
                        .tint(.orange)
                }
                .contextMenu { rowMenu(e) }
        } else {
            Button {
                if e.isLink {
                    activeSheet = ActiveSheet(kind: .permission(e.path))
                } else {
                    activeSheet = ActiveSheet(kind: .viewer(e.path))
                }
            } label: {
                rowLabel(e)
            }
            .buttonStyle(.plain)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive) { deleteTarget = e } label: { Label("删除", systemImage: "trash") }
                Button { activeSheet = ActiveSheet(kind: .permission(e.path)) } label: { Label("详情", systemImage: "info.circle") }
                    .tint(.orange)
            }
            .contextMenu { rowMenu(e) }
        }
    }

    private func rowLabel(_ e: FileEntry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: iconName(e))
                .foregroundStyle(e.isDir ? Color.accentColor : .secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.name).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 6) {
                    Text(e.isDir ? "目录" : humanSize(e.size))
                    Text(e.octal)
                    if e.isLocked { Image(systemName: "lock.fill").foregroundStyle(.orange) }
                    if e.isLink { Image(systemName: "link") }
                }
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
            }
        }
    }

    private func iconName(_ e: FileEntry) -> String {
        if e.isLink { return "link" }
        if e.isDir { return "folder" }
        if (e.name as NSString).pathExtension.lowercased() == "plist" { return "doc.text" }
        return "doc"
    }

    @ViewBuilder private func rowMenu(_ e: FileEntry) -> some View {
        Button {
            activeSheet = ActiveSheet(kind: .permission(e.path))
        } label: {
            Label("详情 / 权限 / 锁定", systemImage: "info.circle")
        }
        Button {
            copyToClipboard(e)
        } label: {
            Label("复制", systemImage: "doc.on.doc")
        }
        if e.isDir && !e.isLink && model.clipboardPath != nil {
            Button {
                paste(into: e.path)
            } label: {
                Label("粘贴到此处", systemImage: "doc.on.clipboard")
            }
        }
        if !e.isLink {
            Button {
                activeSheet = ActiveSheet(kind: .prompt(.rename(e.name)))
            } label: {
                Label("重命名", systemImage: "pencil")
            }
            Button {
                duplicate(e)
            } label: {
                Label("复制副本", systemImage: "plus.square.on.square")
            }
            Button {
                share(e)
            } label: {
                Label("分享", systemImage: "square.and.arrow.up")
            }
        }
        Divider()
        Button(role: .destructive) {
            deleteTarget = e
        } label: {
            Label("删除", systemImage: "trash")
        }
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    activeSheet = ActiveSheet(kind: .prompt(.newFile))
                } label: {
                    Label("新建文件", systemImage: "doc.badge.plus")
                }
                Button {
                    activeSheet = ActiveSheet(kind: .prompt(.newFolder))
                } label: {
                    Label("新建文件夹", systemImage: "folder.badge.plus")
                }
                Divider()
                if let cp = model.clipboardPath {
                    Button {
                        paste(into: path)
                    } label: {
                        Label("粘贴 \(((cp as NSString).lastPathComponent))", systemImage: "doc.on.clipboard")
                    }
                }
                Divider()
                Button {
                    lockTree(lock: true)
                } label: {
                    Label("锁定当前目录（555/444）", systemImage: "lock.fill")
                }
                Button {
                    lockTree(lock: false)
                } label: {
                    Label("解锁当前目录（755/644）", systemImage: "lock.open")
                }
                Button {
                    flagsTree(set: true)
                } label: {
                    Label("不可变锁 uchg", systemImage: "lock.rectangle")
                }
                Button {
                    flagsTree(set: false)
                } label: {
                    Label("解除不可变锁", systemImage: "lock.rectangle.open")
                }
                Divider()
                Button {
                    _ = Task { await reload() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                Button {
                    activeSheet = ActiveSheet(kind: .log)
                } label: {
                    Label("hotd0g 日志", systemImage: "text.alignleft")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    @ViewBuilder private func sheetView(_ sheet: ActiveSheet) -> some View {
        switch sheet.kind {
        case .viewer(let p):
            FileViewerSheet(path: p)
        case .permission(let p):
            PermissionSheet(path: p)
        case .prompt(let kind):
            PromptSheet(kind: kind, directory: path) { _ = Task { await reload() } }
        case .share(let url):
            ShareSheet(items: [url])
        case .log:
            NavigationStack { LogView() }
        }
    }

    // MARK: async work

    private func reload() async {
        let p = path
        let res = await Task.detached(priority: .userInitiated) { ListResult.load(path: p) }.value
        entries = res.entries
        loadError = res.ok ? nil : errnoText(res.errno)
        isLoading = false
    }

    private func copyToClipboard(_ e: FileEntry) {
        model.clipboardPath = e.path
        UIPasteboard.general.string = e.path
    }

    private func paste(into dir: String) {
        guard let src = model.clipboardPath else { return }
        working = true
        let srcName = (src as NSString).lastPathComponent
        Task.detached(priority: .userInitiated) {
            let base = (srcName as NSString).deletingPathExtension
            let ext = (srcName as NSString).pathExtension
            var finalPath = (dir as NSString).appendingPathComponent(srcName)
            var n = 2
            while true {
                let exists = ((hd_stat_full(finalPath) as? [String: Any])?["exists"] as? Bool) ?? false
                if !exists { break }
                let candidate = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
                finalPath = (dir as NSString).appendingPathComponent(candidate)
                n += 1
                if n > 500 { break }
            }
            let raw = hd_copy_path(src, finalPath) as? [String: Any] ?? [:]
            let ok = (raw["ok"] as? Bool) ?? false
            let err = (raw["errno"] as? NSNumber)?.int32Value ?? 0
            let files = (raw["files"] as? NSNumber)?.intValue ?? 0
            let dirs = (raw["dirs"] as? NSNumber)?.intValue ?? 0
            let title = ok ? "已粘贴" : "粘贴失败"
            var msg = "复制 \(files) 个文件，\(dirs) 个目录 → \((finalPath as NSString).lastPathComponent)"
            if !ok { msg = errnoText(err) }
            let finalMsg = msg
            await MainActor.run {
                self.working = false
                self.model.showNotice(title, finalMsg)
                Task { await self.reload() }
            }
        }
    }

    private func duplicate(_ e: FileEntry) {
        working = true
        let src = e.path
        Task.detached(priority: .userInitiated) {
            let dir = (src as NSString).deletingLastPathComponent
            let name = (src as NSString).lastPathComponent
            let base = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            let first = ext.isEmpty ? "\(base) copy" : "\(base) copy.\(ext)"
            var dst = (dir as NSString).appendingPathComponent(first)
            var n = 2
            while true {
                let exists = ((hd_stat_full(dst) as? [String: Any])?["exists"] as? Bool) ?? false
                if !exists { break }
                let nm = ext.isEmpty ? "\(base) copy \(n)" : "\(base) copy \(n).\(ext)"
                dst = (dir as NSString).appendingPathComponent(nm)
                n += 1
                if n > 500 { break }
            }
            let raw = hd_copy_path(src, dst) as? [String: Any] ?? [:]
            let ok = (raw["ok"] as? Bool) ?? false
            let err = (raw["errno"] as? NSNumber)?.int32Value ?? 0
            let title = ok ? "已创建副本" : "复制失败"
            let msg = ok ? (dst as NSString).lastPathComponent : errnoText(err)
            await MainActor.run {
                self.working = false
                self.model.showNotice(title, msg)
                Task { await self.reload() }
            }
        }
    }

    private func share(_ e: FileEntry) {
        working = true
        let src = e.path
        let name = e.name
        Task.detached(priority: .userInitiated) {
            let dir = NSTemporaryDirectory() + "IPCCLockerShare"
            _ = hd_delete_path(dir)
            _ = hd_mkdir(dir, 0o755)
            let dst = dir + "/" + name
            let raw = hd_copy_path(src, dst) as? [String: Any] ?? [:]
            let ok = (raw["ok"] as? Bool) ?? false
            let err = (raw["errno"] as? NSNumber)?.int32Value ?? 0
            let url: URL? = ok ? URL(fileURLWithPath: dst) : nil
            await MainActor.run {
                self.working = false
                if let url {
                    self.activeSheet = ActiveSheet(kind: .share(url))
                } else {
                    self.model.showNotice("分享失败", "复制到临时目录失败：\(errnoText(err))")
                }
            }
        }
    }

    private func performDelete(_ e: FileEntry) {
        working = true
        let p = e.path
        Task.detached(priority: .userInitiated) {
            let raw = hd_delete_path(p) as? [String: Any] ?? [:]
            let ok = (raw["ok"] as? Bool) ?? false
            let removed = (raw["removed"] as? NSNumber)?.intValue ?? 0
            let err = (raw["errno"] as? NSNumber)?.int32Value ?? 0
            let failedPath = (raw["failedPath"] as? String) ?? ""
            let title = ok ? "已删除" : "删除失败"
            var msg = "已删除 \(removed) 项"
            if !ok {
                msg += "，失败：\(errnoText(err))"
                if !failedPath.isEmpty { msg += "\n\(failedPath)" }
            }
            let finalMsg = msg
            await MainActor.run {
                self.working = false
                self.deleteTarget = nil
                self.model.showNotice(title, finalMsg)
                Task { await self.reload() }
            }
        }
    }

    private func lockTree(lock: Bool) {
        working = true
        let p = path
        Task.detached(priority: .userInitiated) {
            let raw: [String: Any]
            if lock {
                raw = hd_set_mode_tree(p, 0o555, 0o444, true) as? [String: Any] ?? [:]
            } else {
                _ = hd_set_flags_tree(p, kUF_IMMUTABLE | kUF_APPEND, false, true)
                raw = hd_set_mode_tree(p, 0o755, 0o644, true) as? [String: Any] ?? [:]
            }
            let ok = (raw["ok"] as? Bool) ?? false
            let changed = (raw["changed"] as? NSNumber)?.intValue ?? 0
            let failed = (raw["failed"] as? NSNumber)?.intValue ?? 0
            let skipped = (raw["skipped"] as? NSNumber)?.intValue ?? 0
            let err = (raw["errno"] as? NSNumber)?.int32Value ?? 0
            let first = (raw["firstFailedPath"] as? String) ?? ""
            let title: String
            if ok { title = lock ? "已锁定" : "已解锁" }
            else { title = lock ? "锁定未完全成功" : "解锁未完全成功" }
            var msg = "修改 \(changed) 项"
            if skipped > 0 { msg += "，跳过 \(skipped) 项" }
            if !ok {
                msg += "，失败 \(failed) 项：\(errnoText(err))"
                if !first.isEmpty { msg += "\n\(first)" }
            }
            let finalMsg = msg
            await MainActor.run {
                self.working = false
                self.model.showNotice(title, finalMsg)
                Task { await self.reload() }
            }
        }
    }

    private func flagsTree(set: Bool) {
        working = true
        let p = path
        let flags = kUF_IMMUTABLE
        Task.detached(priority: .userInitiated) {
            let raw = hd_set_flags_tree(p, flags, set, true) as? [String: Any] ?? [:]
            let ok = (raw["ok"] as? Bool) ?? false
            let changed = (raw["changed"] as? NSNumber)?.intValue ?? 0
            let failed = (raw["failed"] as? NSNumber)?.intValue ?? 0
            let skipped = (raw["skipped"] as? NSNumber)?.intValue ?? 0
            let err = (raw["errno"] as? NSNumber)?.int32Value ?? 0
            let first = (raw["firstFailedPath"] as? String) ?? ""
            let title = ok ? (set ? "已设置 uchg" : "已清除 uchg")
                            : (set ? "uchg 设置未完全成功" : "uchg 清除未完全成功")
            var msg = "修改 \(changed) 项"
            if skipped > 0 { msg += "，跳过 \(skipped) 项" }
            if !ok {
                msg += "，失败 \(failed) 项：\(errnoText(err))"
                if !first.isEmpty { msg += "\n\(first)" }
            }
            let finalMsg = msg
            await MainActor.run {
                self.working = false
                self.model.showNotice(title, finalMsg)
                Task { await self.reload() }
            }
        }
    }
}

// MARK: - prompts / sheets

enum PromptKind {
    case newFile
    case newFolder
    case rename(String)
}

struct ActiveSheet: Identifiable {
    let id = UUID()
    let kind: Kind

    enum Kind {
        case viewer(String)
        case permission(String)
        case prompt(PromptKind)
        case share(URL)
        case log
    }
}

struct PromptSheet: View {
    let kind: PromptKind
    let directory: String
    let onDone: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var errorText: String?

    init(kind: PromptKind, directory: String, onDone: @escaping () -> Void) {
        self.kind = kind
        self.directory = directory
        self.onDone = onDone
        if case .rename(let name) = kind {
            _text = State(initialValue: name)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(placeholder, text: $text)
                        .disableAutocorrection(true)
                        .textInputAutocapitalization(.never)
                        .font(.system(.body, design: .monospaced))
                } footer: {
                    if let e = errorText {
                        Text(e).foregroundStyle(.red)
                    } else {
                        Text(directory).font(.system(.caption2, design: .monospaced))
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确定") { commit() }
                }
            }
        }
    }

    private var title: String {
        switch kind {
        case .newFile: return "新建文件"
        case .newFolder: return "新建文件夹"
        case .rename: return "重命名"
        }
    }

    private var placeholder: String {
        switch kind {
        case .newFile: return "文件名"
        case .newFolder: return "文件夹名"
        case .rename: return "新名称"
        }
    }

    private func commit() {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidFileName(name) else {
            errorText = "名称无效：不能为空，不能含 /，不能是 . 或 .."
            return
        }
        let target = (directory as NSString).appendingPathComponent(name)
        let raw: [String: Any]
        switch kind {
        case .newFile:
            raw = hd_write_file(target, Data(), 0o644) as? [String: Any] ?? [:]
        case .newFolder:
            raw = hd_mkdir(target, 0o755) as? [String: Any] ?? [:]
        case .rename(let oldName):
            let src = (directory as NSString).appendingPathComponent(oldName)
            raw = hd_rename(src, target) as? [String: Any] ?? [:]
        }
        let ok = (raw["ok"] as? Bool) ?? false
        if ok {
            onDone()
            dismiss()
        } else {
            let err = (raw["errno"] as? NSNumber)?.int32Value ?? 0
            errorText = errnoText(err)
        }
    }
}


// MARK: - iOS 27 StatusBarOverrides

let sbArchivePath = "/var/mobile/Library/SpringBoard/StatusBarOverrides.archive"
let sbTemplateB64 = "YnBsaXN0MDDUAQIDBAUGQkVZJGFyY2hpdmVyWCRvYmplY3RzVCR0b3BYJHZlcnNpb25fEA9OU0tleWVkQXJjaGl2ZXKqBwgPExQsNTg7PlUkbnVsbNMJCgsMDQ5WJGNsYXNzXXN0YXR1c0JhckRhdGFfECdzdXBwcmVzc2VkQmFja2dyb3VuZEFjdGl2aXR5SWRlbnRpZmllcnOACIACgAnSCRAREl1jZWxsdWxhckVudHJ5gAaABFRwb3Zv3xARCRUWFxgZGhscHR4fICEiIyQlJicoKSonJykpJycrKCYpJ1tiYWRnZVN0cmluZ18QFWNhbGxGb3J3YXJkaW5nRW5hYmxlZF8QD2Nyb3NzZmFkZVN0cmluZ18QD2Rpc3BsYXlSYXdWYWx1ZVdlbmFibGVkXxATaXNCb290c3RyYXBDZWxsdWxhcl8QEWxvd0RhdGFNb2RlQWN0aXZlXxASbnVtYmVyU2hhcmluZ1N0YXRlWHJhd1ZhbHVlXxAUc2hvd3NTT1NXaGVuRGlzYWJsZWRcc29zQXZhaWxhYmxlVnN0YXR1c1ZzdHJpbmdcc3VmZml4U3RyaW5nVHR5cGVfEBJ3aWZpQ2FsbGluZ0VuYWJsZWSABQAIgAMQAAkQBdItLi8wWCRjbGFzc2VzWiRjbGFzc25hbWWlMDEyMzRfEBxTVFN0YXR1c0JhckRhdGFDZWxsdWxhckVudHJ5XxAbU1RTdGF0dXNCYXJEYXRhTmV0d29ya0VudHJ5XxAbU1RTdGF0dXNCYXJEYXRhSW50ZWdlckVudHJ5XxAUU1RTdGF0dXNCYXJEYXRhRW50cnlYTlNPYmplY3TSLS42N6I3NF8QD1NUU3RhdHVzQmFyRGF0YdItLjk6ojo0VU5TU2V00i0uPD2iPTRfEC5fU0JTeXN0ZW1TdGF0dXNTdGF0dXNCYXJPdmVycmlkZXNBcmNoaXZlUmVjb3Jk0gk/QEFaTlMub2JqZWN0c4AHoNFDRFRyb290gAESAAGGoAAIABEAGwAkACkAMgBEAE8AVQBcAGMAcQCbAJ0AnwChAKYAtAC2ALgAvQDiAO4BBgEYASoBMgFIAVwBcQF6AZEBngGlAawBuQG+AdMB1QHWAdcB2QHbAdwB3gHjAewB9wH9AhwCOgJYAm8CeAJ9AoACkgKXApoCoAKlAqgC2QLeAukC6wLsAu8C9AL2AAAAAAAAAgEAAAAAAAAARgAAAAAAAAAAAAAAAAAAAvs="

let sbTemplateTwoB64 = "YnBsaXN0MDDUAQIDBAUGTlFZJGFyY2hpdmVyWCRvYmplY3RzVCR0b3BYJHZlcnNpb25fEA9OU0tleWVkQXJjaGl2ZXKuBwgPFRYXMzQ1OEFER0pVJG51bGzTCQoLDA0OViRjbGFzc11zdGF0dXNCYXJEYXRhXxAnc3VwcHJlc3NlZEJhY2tncm91bmRBY3Rpdml0eUlkZW50aWZpZXJzgAyAAoAN0wkQERITFF1jZWxsdWxhckVudHJ5XxAWc2Vjb25kYXJ5Q2VsbHVsYXJFbnRyeYAKgAWACFtfX1BSSU1BUllfX1hfX0JBREdFMd8QEgkYGRobHB0eHyAhIiMkJSYnKCkqKywtLi8rKy0tKyswLDEyK1tiYWRnZVN0cmluZ18QFWNhbGxGb3J3YXJkaW5nRW5hYmxlZF8QD2Nyb3NzZmFkZVN0cmluZ18QD2Rpc3BsYXlSYXdWYWx1ZVxkaXNwbGF5VmFsdWVXZW5hYmxlZF8QE2lzQm9vdHN0cmFwQ2VsbHVsYXJfEBFsb3dEYXRhTW9kZUFjdGl2ZV8QEm51bWJlclNoYXJpbmdTdGF0ZVhyYXdWYWx1ZV8QFHNob3dzU09TV2hlbkRpc2FibGVkXHNvc0F2YWlsYWJsZVZzdGF0dXNWc3RyaW5nXHN1ZmZpeFN0cmluZ1R0eXBlXxASd2lmaUNhbGxpbmdFbmFibGVkgAmABAiAAxAAEAQJEAUAEApdX19TRUNPTkRBUllfX1hfX0JBREdFMt8QEgkYGRobHB0eHyAhIiMkJSYnKCk2KzctLi8rKy0tKyswNzEyK4AHgAbSOTo7PFgkY2xhc3Nlc1okY2xhc3NuYW1lpTw9Pj9AXxAcU1RTdGF0dXNCYXJEYXRhQ2VsbHVsYXJFbnRyeV8QG1NUU3RhdHVzQmFyRGF0YU5ldHdvcmtFbnRyeV8QG1NUU3RhdHVzQmFyRGF0YUludGVnZXJFbnRyeV8QFFNUU3RhdHVzQmFyRGF0YUVudHJ5WE5TT2JqZWN00jk6QkOiQ0BfEA9TVFN0YXR1c0JhckRhdGHSOTpFRqJGQFVOU1NldNI5OkhJoklAXxAuX1NCU3lzdGVtU3RhdHVzU3RhdHVzQmFyT3ZlcnJpZGVzQXJjaGl2ZVJlY29yZNIJS0xNWk5TLm9iamVjdHOAC6DRT1BUcm9vdIABEgABhqAACAARABsAJAApADIARABTAFkAYABnAHUAnwChAKMApQCsALoA0wDVANcA2QDlAO4BFQEhATkBSwFdAWoBcgGIAZwBsQG6AdEB3gHlAewB+QH+AhMCFQIXAhgCGgIcAh4CHwIhAiICJAIyAjsCYgJkAmYCawJ0An8ChQKkAsIC4AL3AwADBQMIAxoDHwMiAygDLQMwA2EDZgNxA3MDdAN3A3wDfgAAAAAAAAIBAAAAAAAAAFIAAAAAAAAAAAAAAAAAAAOD"
let sbTemplateTwoXMLB64 = "PD94bWwgdmVyc2lvbj0iMS4wIiBlbmNvZGluZz0iVVRGLTgiPz4KPCFET0NUWVBFIHBsaXN0IFBVQkxJQyAiLS8vQXBwbGUvL0RURCBQTElTVCAxLjAvL0VOIiAiaHR0cDovL3d3dy5hcHBsZS5jb20vRFREcy9Qcm9wZXJ0eUxpc3QtMS4wLmR0ZCI+CjxwbGlzdCB2ZXJzaW9uPSIxLjAiPgo8ZGljdD4KCTxrZXk+JGFyY2hpdmVyPC9rZXk+Cgk8c3RyaW5nPk5TS2V5ZWRBcmNoaXZlcjwvc3RyaW5nPgoJPGtleT4kb2JqZWN0czwva2V5PgoJPGFycmF5PgoJCTxzdHJpbmc+JG51bGw8L3N0cmluZz4KCQk8ZGljdD4KCQkJPGtleT4kY2xhc3M8L2tleT4KCQkJPGRpY3Q+CgkJCQk8a2V5PkNGJFVJRDwva2V5PgoJCQkJPGludGVnZXI+MTI8L2ludGVnZXI+CgkJCTwvZGljdD4KCQkJPGtleT5zdGF0dXNCYXJEYXRhPC9rZXk+CgkJCTxkaWN0PgoJCQkJPGtleT5DRiRVSUQ8L2tleT4KCQkJCTxpbnRlZ2VyPjI8L2ludGVnZXI+CgkJCTwvZGljdD4KCQkJPGtleT5zdXBwcmVzc2VkQmFja2dyb3VuZEFjdGl2aXR5SWRlbnRpZmllcnM8L2tleT4KCQkJPGRpY3Q+CgkJCQk8a2V5PkNGJFVJRDwva2V5PgoJCQkJPGludGVnZXI+MTM8L2ludGVnZXI+CgkJCTwvZGljdD4KCQk8L2RpY3Q+CgkJPGRpY3Q+CgkJCTxrZXk+JGNsYXNzPC9rZXk+CgkJCTxkaWN0PgoJCQkJPGtleT5DRiRVSUQ8L2tleT4KCQkJCTxpbnRlZ2VyPjEwPC9pbnRlZ2VyPgoJCQk8L2RpY3Q+CgkJCTxrZXk+Y2VsbHVsYXJFbnRyeTwva2V5PgoJCQk8ZGljdD4KCQkJCTxrZXk+Q0YkVUlEPC9rZXk+CgkJCQk8aW50ZWdlcj41PC9pbnRlZ2VyPgoJCQk8L2RpY3Q+CgkJCTxrZXk+c2Vjb25kYXJ5Q2VsbHVsYXJFbnRyeTwva2V5PgoJCQk8ZGljdD4KCQkJCTxrZXk+Q0YkVUlEPC9rZXk+CgkJCQk8aW50ZWdlcj44PC9pbnRlZ2VyPgoJCQk8L2RpY3Q+CgkJPC9kaWN0PgoJCTxzdHJpbmc+X19QUklNQVJZX188L3N0cmluZz4KCQk8c3RyaW5nPl9fQkFER0UxPC9zdHJpbmc+CgkJPGRpY3Q+CgkJCTxrZXk+JGNsYXNzPC9rZXk+CgkJCTxkaWN0PgoJCQkJPGtleT5DRiRVSUQ8L2tleT4KCQkJCTxpbnRlZ2VyPjk8L2ludGVnZXI+CgkJCTwvZGljdD4KCQkJPGtleT5iYWRnZVN0cmluZzwva2V5PgoJCQk8ZGljdD4KCQkJCTxrZXk+Q0YkVUlEPC9rZXk+CgkJCQk8aW50ZWdlcj40PC9pbnRlZ2VyPgoJCQk8L2RpY3Q+CgkJCTxrZXk+Y2FsbEZvcndhcmRpbmdFbmFibGVkPC9rZXk+CgkJCTxmYWxzZS8+CgkJCTxrZXk+Y3Jvc3NmYWRlU3RyaW5nPC9rZXk+CgkJCTxkaWN0PgoJCQkJPGtleT5DRiRVSUQ8L2tleT4KCQkJCTxpbnRlZ2VyPjM8L2ludGVnZXI+CgkJCTwvZGljdD4KCQkJPGtleT5kaXNwbGF5UmF3VmFsdWU8L2tleT4KCQkJPGludGVnZXI+MDwvaW50ZWdlcj4KCQkJPGtleT5kaXNwbGF5VmFsdWU8L2tleT4KCQkJPGludGVnZXI+NDwvaW50ZWdlcj4KCQkJPGtleT5lbmFibGVkPC9rZXk+CgkJCTx0cnVlLz4KCQkJPGtleT5pc0Jvb3RzdHJhcENlbGx1bGFyPC9rZXk+CgkJCTxmYWxzZS8+CgkJCTxrZXk+bG93RGF0YU1vZGVBY3RpdmU8L2tleT4KCQkJPGZhbHNlLz4KCQkJPGtleT5udW1iZXJTaGFyaW5nU3RhdGU8L2tleT4KCQkJPGludGVnZXI+MDwvaW50ZWdlcj4KCQkJPGtleT5yYXdWYWx1ZTwva2V5PgoJCQk8aW50ZWdlcj4wPC9pbnRlZ2VyPgoJCQk8a2V5PnNob3dzU09TV2hlbkRpc2FibGVkPC9rZXk+CgkJCTxmYWxzZS8+CgkJCTxrZXk+c29zQXZhaWxhYmxlPC9rZXk+CgkJCTxmYWxzZS8+CgkJCTxrZXk+c3RhdHVzPC9rZXk+CgkJCTxpbnRlZ2VyPjU8L2ludGVnZXI+CgkJCTxrZXk+c3RyaW5nPC9rZXk+CgkJCTxkaWN0PgoJCQkJPGtleT5DRiRVSUQ8L2tleT4KCQkJCTxpbnRlZ2VyPjM8L2ludGVnZXI+CgkJCTwvZGljdD4KCQkJPGtleT50eXBlPC9rZXk+CgkJCTxpbnRlZ2VyPjEwPC9pbnRlZ2VyPgoJCQk8a2V5PndpZmlDYWxsaW5nRW5hYmxlZDwva2V5PgoJCQk8ZmFsc2UvPgoJCTwvZGljdD4KCQk8c3RyaW5nPl9fU0VDT05EQVJZX188L3N0cmluZz4KCQk8c3RyaW5nPl9fQkFER0UyPC9zdHJpbmc+CgkJPGRpY3Q+CgkJCTxrZXk+JGNsYXNzPC9rZXk+CgkJCTxkaWN0PgoJCQkJPGtleT5DRiRVSUQ8L2tleT4KCQkJCTxpbnRlZ2VyPjk8L2ludGVnZXI+CgkJCTwvZGljdD4KCQkJPGtleT5iYWRnZVN0cmluZzwva2V5PgoJCQk8ZGljdD4KCQkJCTxrZXk+Q0YkVUlEPC9rZXk+CgkJCQk8aW50ZWdlcj43PC9pbnRlZ2VyPgoJCQk8L2RpY3Q+CgkJCTxrZXk+Y2FsbEZvcndhcmRpbmdFbmFibGVkPC9rZXk+CgkJCTxmYWxzZS8+CgkJCTxrZXk+Y3Jvc3NmYWRlU3RyaW5nPC9rZXk+CgkJCTxkaWN0PgoJCQkJPGtleT5DRiRVSUQ8L2tleT4KCQkJCTxpbnRlZ2VyPjY8L2ludGVnZXI+CgkJCTwvZGljdD4KCQkJPGtleT5kaXNwbGF5UmF3VmFsdWU8L2tleT4KCQkJPGludGVnZXI+MDwvaW50ZWdlcj4KCQkJPGtleT5kaXNwbGF5VmFsdWU8L2tleT4KCQkJPGludGVnZXI+NDwvaW50ZWdlcj4KCQkJPGtleT5lbmFibGVkPC9rZXk+CgkJCTx0cnVlLz4KCQkJPGtleT5pc0Jvb3RzdHJhcENlbGx1bGFyPC9rZXk+CgkJCTxmYWxzZS8+CgkJCTxrZXk+bG93RGF0YU1vZGVBY3RpdmU8L2tleT4KCQkJPGZhbHNlLz4KCQkJPGtleT5udW1iZXJTaGFyaW5nU3RhdGU8L2tleT4KCQkJPGludGVnZXI+MDwvaW50ZWdlcj4KCQkJPGtleT5yYXdWYWx1ZTwva2V5PgoJCQk8aW50ZWdlcj4wPC9pbnRlZ2VyPgoJCQk8a2V5PnNob3dzU09TV2hlbkRpc2FibGVkPC9rZXk+CgkJCTxmYWxzZS8+CgkJCTxrZXk+c29zQXZhaWxhYmxlPC9rZXk+CgkJCTxmYWxzZS8+CgkJCTxrZXk+c3RhdHVzPC9rZXk+CgkJCTxpbnRlZ2VyPjU8L2ludGVnZXI+CgkJCTxrZXk+c3RyaW5nPC9rZXk+CgkJCTxkaWN0PgoJCQkJPGtleT5DRiRVSUQ8L2tleT4KCQkJCTxpbnRlZ2VyPjY8L2ludGVnZXI+CgkJCTwvZGljdD4KCQkJPGtleT50eXBlPC9rZXk+CgkJCTxpbnRlZ2VyPjEwPC9pbnRlZ2VyPgoJCQk8a2V5PndpZmlDYWxsaW5nRW5hYmxlZDwva2V5PgoJCQk8ZmFsc2UvPgoJCTwvZGljdD4KCQk8ZGljdD4KCQkJPGtleT4kY2xhc3Nlczwva2V5PgoJCQk8YXJyYXk+CgkJCQk8c3RyaW5nPlNUU3RhdHVzQmFyRGF0YUNlbGx1bGFyRW50cnk8L3N0cmluZz4KCQkJCTxzdHJpbmc+U1RTdGF0dXNCYXJEYXRhTmV0d29ya0VudHJ5PC9zdHJpbmc+CgkJCQk8c3RyaW5nPlNUU3RhdHVzQmFyRGF0YUludGVnZXJFbnRyeTwvc3RyaW5nPgoJCQkJPHN0cmluZz5TVFN0YXR1c0JhckRhdGFFbnRyeTwvc3RyaW5nPgoJCQkJPHN0cmluZz5OU09iamVjdDwvc3RyaW5nPgoJCQk8L2FycmF5PgoJCQk8a2V5PiRjbGFzc25hbWU8L2tleT4KCQkJPHN0cmluZz5TVFN0YXR1c0JhckRhdGFDZWxsdWxhckVudHJ5PC9zdHJpbmc+CgkJPC9kaWN0PgoJCTxkaWN0PgoJCQk8a2V5PiRjbGFzc2VzPC9rZXk+CgkJCTxhcnJheT4KCQkJCTxzdHJpbmc+U1RTdGF0dXNCYXJEYXRhPC9zdHJpbmc+CgkJCQk8c3RyaW5nPk5TT2JqZWN0PC9zdHJpbmc+CgkJCTwvYXJyYXk+CgkJCTxrZXk+JGNsYXNzbmFtZTwva2V5PgoJCQk8c3RyaW5nPlNUU3RhdHVzQmFyRGF0YTwvc3RyaW5nPgoJCTwvZGljdD4KCQk8ZGljdD4KCQkJPGtleT4kY2xhc3Nlczwva2V5PgoJCQk8YXJyYXk+CgkJCQk8c3RyaW5nPk5TU2V0PC9zdHJpbmc+CgkJCQk8c3RyaW5nPk5TT2JqZWN0PC9zdHJpbmc+CgkJCTwvYXJyYXk+CgkJCTxrZXk+JGNsYXNzbmFtZTwva2V5PgoJCQk8c3RyaW5nPk5TU2V0PC9zdHJpbmc+CgkJPC9kaWN0PgoJCTxkaWN0PgoJCQk8a2V5PiRjbGFzc2VzPC9rZXk+CgkJCTxhcnJheT4KCQkJCTxzdHJpbmc+X1NCU3lzdGVtU3RhdHVzU3RhdHVzQmFyT3ZlcnJpZGVzQXJjaGl2ZVJlY29yZDwvc3RyaW5nPgoJCQkJPHN0cmluZz5OU09iamVjdDwvc3RyaW5nPgoJCQk8L2FycmF5PgoJCQk8a2V5PiRjbGFzc25hbWU8L2tleT4KCQkJPHN0cmluZz5fU0JTeXN0ZW1TdGF0dXNTdGF0dXNCYXJPdmVycmlkZXNBcmNoaXZlUmVjb3JkPC9zdHJpbmc+CgkJPC9kaWN0PgoJCTxkaWN0PgoJCQk8a2V5PiRjbGFzczwva2V5PgoJCQk8ZGljdD4KCQkJCTxrZXk+Q0YkVUlEPC9rZXk+CgkJCQk8aW50ZWdlcj4xMTwvaW50ZWdlcj4KCQkJPC9kaWN0PgoJCQk8a2V5Pk5TLm9iamVjdHM8L2tleT4KCQkJPGFycmF5Lz4KCQk8L2RpY3Q+Cgk8L2FycmF5PgoJPGtleT4kdG9wPC9rZXk+Cgk8ZGljdD4KCQk8a2V5PnJvb3Q8L2tleT4KCQk8ZGljdD4KCQkJPGtleT5DRiRVSUQ8L2tleT4KCQkJPGludGVnZXI+MTwvaW50ZWdlcj4KCQk8L2RpY3Q+Cgk8L2RpY3Q+Cgk8a2V5PiR2ZXJzaW9uPC9rZXk+Cgk8aW50ZWdlcj4xMDAwMDA8L2ludGVnZXI+CjwvZGljdD4KPC9wbGlzdD4K"
let sbResetB64 = "YnBsaXN0MDDUAQIDBAUGISRZJGFyY2hpdmVyWCRvYmplY3RzVCR0b3BYJHZlcnNpb25fEA9OU0tleWVkQXJjaGl2ZXKnBwgPERcaHVUkbnVsbNMJCgsMDQ5WJGNsYXNzXXN0YXR1c0JhckRhdGFfECdzdXBwcmVzc2VkQmFja2dyb3VuZEFjdGl2aXR5SWRlbnRpZmllcnOABYACgAbRCRCAA9ISExQVWCRjbGFzc2VzWiRjbGFzc25hbWWiFRZfEA9TVFN0YXR1c0JhckRhdGFYTlNPYmplY3TSEhMYGaIZFlVOU1NldNISExscohwWXxAuX1NCU3lzdGVtU3RhdHVzU3RhdHVzQmFyT3ZlcnJpZGVzQXJjaGl2ZVJlY29yZNIJHh8gWk5TLm9iamVjdHOABKDRIiNUcm9vdIABEgABhqAACAARABsAJAApADIARABMAFIAWQBgAG4AmACaAJwAngChAKMAqACxALwAvwDRANoA3wDiAOgA7QDwASEBJgExATMBNAE3ATwBPgAAAAAAAAIBAAAAAAAAACUAAAAAAAAAAAAAAAAAAAFD"
func sbBackupDir() -> URL {
    let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    let d = base.appendingPathComponent("StatusBarBackups", isDirectory: true)
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

func sbBackupFiles() -> [URL] {
    let d = sbBackupDir()
    let list = (try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? []
    return list.sorted { $0.lastPathComponent > $1.lastPathComponent }
}

func sbBuildArchive(name: String, bars: Int?, networkType: Int?) -> Data? {
    guard let tpl = Data(base64Encoded: sbTemplateB64) else { return nil }
    var fmt = PropertyListSerialization.PropertyListFormat.binary
    guard var root = (try? PropertyListSerialization.propertyList(from: tpl, options: [], format: &fmt)) as? [String: Any],
          var objs = root["$objects"] as? [Any],
          objs.count >= 5,
          var entry = objs[4] as? [String: Any] else { return nil }
    objs[3] = name
    if let bars = bars { entry["displayValue"] = max(0, min(5, bars)) }
    entry["type"] = networkType ?? 0
    objs[4] = entry
    root["$objects"] = objs
    return try? PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
}

func sbApply(name: String, bars: Int?, networkType: Int?) -> String {
    var out = ""
    let g = hd_fid_grant("/private/var/mobile/Library") as? [String: Any] ?? [:]
    out += "grantLibrary=\((g["ok"] as? Bool) ?? false)\n"
    let rd = hd_read(sbArchivePath, 0, 16 * 1024 * 1024) as? [String: Any] ?? [:]
    if (rd["ok"] as? Bool) == true, let old = rd["data"] as? Data, !old.isEmpty {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
        let u = sbBackupDir().appendingPathComponent("StatusBarOverrides-\(f.string(from: Date())).archive")
        if (try? old.write(to: u)) != nil { out += "已备份 \(old.count) 字节\n" } else { out += "备份失败\n" }
    } else {
        out += "原文件不存在或读取失败，无备份\n"
    }
    guard let data = sbBuildArchive(name: name, bars: bars, networkType: networkType) else { out += "生成 archive 失败"; return out }
    let w = hd_write_file(sbArchivePath, data, 0o644) as? [String: Any] ?? [:]
    out += "write ok=\((w["ok"] as? Bool) ?? false) bytes=\(data.count) errno=\((w["errno"] as? NSNumber)?.intValue ?? 0)\n重启后生效"
    return out
}

func sbRestore(url: URL) -> String {
    guard let data = try? Data(contentsOf: url) else { return "读取备份失败" }
    _ = hd_fid_grant("/private/var/mobile/Library")
    let w = hd_write_file(sbArchivePath, data, 0o644) as? [String: Any] ?? [:]
    return ((w["ok"] as? Bool) ?? false) ? "已恢复 \(data.count) 字节，重启生效" : "恢复失败 errno=\((w["errno"] as? NSNumber)?.intValue ?? 0)"
}

func sbBuildArchiveTwo(primaryName: String, primaryBadge: String?, bars: Int?, networkType: Int?, secondaryName: String?, secondaryBadge: String?, secondaryBars: Int?, secondaryNetworkType: Int?) -> Data? {
    guard let tpl = Data(base64Encoded: sbTemplateTwoXMLB64) else { return nil }
    var fmt = PropertyListSerialization.PropertyListFormat.binary
    guard var root = (try? PropertyListSerialization.propertyList(from: tpl, options: [], format: &fmt)) as? [String: Any],
          var objs = root["$objects"] as? [Any],
          objs.count >= 9 else { return nil }
    for i in 0..<objs.count {
        if let v = objs[i] as? String {
            if v == "__PRIMARY__" { objs[i] = primaryName }
            else if v == "__SECONDARY__" { objs[i] = secondaryName ?? "" }
            else if v == "__BADGE1" { objs[i] = primaryBadge ?? "" }
            else if v == "__BADGE2" { objs[i] = secondaryBadge ?? "" }
        }
    }
    if var e = objs[5] as? [String: Any] {
        e["displayValue"] = max(0, min(5, bars ?? 4))
        e["type"] = networkType ?? 10
        if (primaryBadge ?? "").isEmpty { e.removeValue(forKey: "badgeString") }
        objs[5] = e
    }
    if var e = objs[8] as? [String: Any] {
        e["displayValue"] = max(0, min(5, secondaryBars ?? 4))
        e["type"] = secondaryNetworkType ?? 10
        if (secondaryBadge ?? "").isEmpty { e.removeValue(forKey: "badgeString") }
        objs[8] = e
    }
    if (secondaryName ?? "").isEmpty {
        if var d = objs[2] as? [String: Any] { d.removeValue(forKey: "secondaryCellularEntry"); objs[2] = d }
    }
    root["$objects"] = objs
    return try? PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)
}

func sbApply2(name: String, primaryBadge: String?, bars: Int?, networkType: Int?, secondName: String?, secondaryBadge: String?, secondBars: Int?, secondNetworkType: Int?) -> String {
    var out = ""
    let g = hd_fid_grant("/private/var/mobile/Library") as? [String: Any] ?? [:]
    out += "grantLibrary=\((g["ok"] as? Bool) ?? false)\n"
    let rd = hd_read(sbArchivePath, 0, 16 * 1024 * 1024) as? [String: Any] ?? [:]
    if (rd["ok"] as? Bool) == true, let old = rd["data"] as? Data, !old.isEmpty {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
        let u = sbBackupDir().appendingPathComponent("StatusBarOverrides-\(f.string(from: Date())).archive")
        if (try? old.write(to: u)) != nil { out += "已备份 \(old.count) 字节\n" } else { out += "备份失败\n" }
    } else { out += "原文件不存在或读取失败，无备份\n" }
    let data = sbBuildArchiveTwo(primaryName: name, primaryBadge: primaryBadge, bars: bars, networkType: networkType, secondaryName: secondName, secondaryBadge: secondaryBadge, secondaryBars: secondBars, secondaryNetworkType: secondNetworkType)
    guard let d = data else { out += "生成 archive 失败"; return out }
    let w = hd_write_file(sbArchivePath, d, 0o644) as? [String: Any] ?? [:]
    out += "write ok=\((w["ok"] as? Bool) ?? false) bytes=\(d.count) errno=\((w["errno"] as? NSNumber)?.intValue ?? 0)\n重启后生效"
    return out
}

func sbDeleteStatusBarOverride() -> String {
    _ = hd_fid_grant("/private/var/mobile/Library")
    let r = hd_delete_path(sbArchivePath) as? [String: Any] ?? [:]
    let ok = (r["ok"] as? Bool) ?? false
    return ok ? "已删除 StatusBarOverrides.archive，重启后恢复原样" : "删除失败 errno=\((r["errno"] as? NSNumber)?.intValue ?? 0)"
}

func sbClearStatusBarOverride() -> String {
    _ = hd_fid_grant("/private/var/mobile/Library")
    guard let d = Data(base64Encoded: sbResetB64) else { return "reset archive 缺失" }
    let w = hd_write_file(sbArchivePath, d, 0o644) as? [String: Any] ?? [:]
    return ((w["ok"] as? Bool) ?? false) ? "已清除状态栏覆写（reset archive \(d.count) 字节），重启后恢复原样" : "清除失败 errno=\((w["errno"] as? NSNumber)?.intValue ?? 0)"
}

struct StatusBarOverridesView: View {
    @State private var name = "povo"
    @State private var badge = "电信"
    @State private var barsText = "4"
    @State private var typeText = "10"
    @State private var name2 = ""
    @State private var badge2 = "移动"
    @State private var bars2Text = "4"
    @State private var type2Text = "10"
    @State private var msg: String?
    @State private var working = false

    var body: some View {
        Form {
            Section("主卡运营商名称") {
                TextField("名称", text: $name)
                    .autocorrectionDisabled(true)
                    .textInputAutocapitalization(.never)
                TextField("卡标签（badge，留空=不显示）", text: $badge)
            }
            Section("主卡 信号/制式显示") {
                TextField("信号格数 0-4", text: $barsText).keyboardType(.numberPad)
                TextField("网络制式代码（10=5G, 8=LTE）", text: $typeText).keyboardType(.numberPad)
            }
            Section("副卡（名称留空 = 不改）") {
                TextField("副卡名称", text: $name2)
                    .autocorrectionDisabled(true)
                    .textInputAutocapitalization(.never)
                TextField("副卡卡标签（badge）", text: $badge2)
                TextField("副卡信号格数 0-4", text: $bars2Text).keyboardType(.numberPad)
                TextField("副卡网络制式代码", text: $type2Text).keyboardType(.numberPad)
            }
            Section {
                Button(working ? "写入中…" : "生成并写入 StatusBarOverrides") {
                    working = true
                    let n = name
                    let b = Int(barsText.trimmingCharacters(in: .whitespaces))
                    let t = Int(typeText.trimmingCharacters(in: .whitespaces))
                    let sn = name2.trimmingCharacters(in: .whitespaces)
                    let sb2 = Int(bars2Text.trimmingCharacters(in: .whitespaces))
                    let st2 = Int(type2Text.trimmingCharacters(in: .whitespaces))
                    Task.detached(priority: .userInitiated) {
                        let m = sbApply2(name: n, primaryBadge: badge, bars: b, networkType: t, secondName: sn.isEmpty ? nil : sn, secondaryBadge: badge2, secondBars: sb2, secondNetworkType: st2)
                        await MainActor.run { msg = m; working = false }
                    }
                }.disabled(working)
            }
            if let m = msg { Section("结果") { Text(m).font(.system(.footnote, design: .monospaced)) } }
            Section { NavigationLink("备份列表", destination: StatusBarBackupsView()) }
            Section {
                Button("清除状态栏覆写（恢复原样）") {
                    Task.detached(priority: .userInitiated) {
                        let m = sbClearStatusBarOverride()
                        await MainActor.run { msg = m }
                    }
                }
                Button("彻底清除：删除 StatusBarOverrides.archive") {
                    Task.detached(priority: .userInitiated) {
                        let m = sbDeleteStatusBarOverride()
                        await MainActor.run { msg = m }
                    }
                }
            }
        }
        .navigationTitle("状态栏覆写")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct StatusBarBackupsView: View {
    @State private var items: [URL] = []
    @State private var msg: String?

    var body: some View {
        List {
            if items.isEmpty { Text("暂无备份") }
            ForEach(items, id: \.self) { u in
                VStack(alignment: .leading, spacing: 4) {
                    Text(u.lastPathComponent).font(.footnote)
                    Text("\((try? Data(contentsOf: u).count) ?? 0) 字节").font(.caption).foregroundStyle(.secondary)
                    Button("恢复这个备份") { msg = sbRestore(url: u) }
                }
            }
            .onDelete { idx in
                for i in idx { try? FileManager.default.removeItem(at: items[i]) }
                items = sbBackupFiles()
            }
            if let m = msg { Text(m).font(.footnote) }
        }
        .navigationTitle("备份列表")
        .onAppear { items = sbBackupFiles() }
    }
}
