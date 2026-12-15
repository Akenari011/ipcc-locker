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
            Button {
                model.applyStatusBarOverride()
            } label: {
                Label("写入 StatusBarOverrides（主卡 povo）", systemImage: "textformat")
            }
        } header: {
            Text("iOS 27 状态栏覆写（StatusBarOverrides）")
        } footer: {
            Text("写 /var/mobile/Library/SpringBoard/StatusBarOverrides.archive，重启 SpringBoard 后主卡状态栏显示 povo。会先备份 .bak。")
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
