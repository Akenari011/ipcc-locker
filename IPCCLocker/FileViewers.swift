//
//  FileViewers.swift
//  IPCCLocker
//

import SwiftUI
import UIKit

func decodeUTF8Prefix(_ d: Data) -> String? {
    if let s = String(data: d, encoding: .utf8) { return s }
    if d.count > 4 {
        for cut in 1...3 {
            let sub = d.dropLast(cut)
            if let s = String(data: Data(sub), encoding: .utf8) { return s }
        }
    }
    return nil
}

struct FileViewerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let path: String
    @State private var kind: Kind = .loading

    enum Kind: Sendable {
        case loading
        case plist
        case text
        case hex
        case error(String)
    }

    var body: some View {
        NavigationStack {
            Group {
                switch kind {
                case .loading:
                    ProgressView("读取中…")
                case .plist:
                    PlistEditorView(path: path)
                case .text:
                    TextFileEditorView(path: path)
                case .hex:
                    HexFileView(path: path)
                case .error(let m):
                    VStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.largeTitle)
                            .foregroundStyle(.orange)
                        Text(m)
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                            .textSelection(.enabled)
                            .padding()
                    }
                }
            }
            .navigationTitle((path as NSString).lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .task { await detectKind() }
    }

    private func detectKind() async {
        let p = path
        let k = await Task.detached(priority: .userInitiated) { FileViewerSheet.detect(path: p) }.value
        kind = k
    }

    nonisolated static func detect(path: String) -> Kind {
        let raw = hd_read(path, 0, 65536) as? [String: Any] ?? [:]
        guard (raw["ok"] as? Bool) == true, let data = raw["data"] as? Data else {
            let err = (raw["errnoValue"] as? NSNumber)?.int32Value ?? 0
            return .error(errnoText(err))
        }
        let ext = (path as NSString).pathExtension.lowercased()
        let prefix6 = data.prefix(6)
        let isBinaryPlist = prefix6 == Data("bplist".utf8)
        let headText = decodeUTF8Prefix(data.prefix(1024)) ?? ""
        let trimmed = headText.trimmingCharacters(in: .whitespacesAndNewlines)
        let isXMLPlist = trimmed.hasPrefix("<?xml") || trimmed.hasPrefix("<plist")
        let looksLikePlist = ext == "plist" || isBinaryPlist || (isXMLPlist && trimmed.contains("<plist"))
        if looksLikePlist { return .plist }
        if let s = decodeUTF8Prefix(data), !s.contains("\0") {
            return .text
        }
        return .hex
    }
}

// MARK: - text editor

struct TextLoad: Sendable {
    let text: String
    let truncated: Bool
    let size: UInt64
    let error: String?

    static func load(path: String) -> TextLoad {
        let raw = hd_read(path, 0, 2_000_000) as? [String: Any] ?? [:]
        guard (raw["ok"] as? Bool) == true, let data = raw["data"] as? Data else {
            let err = (raw["errnoValue"] as? NSNumber)?.int32Value ?? 0
            return TextLoad(text: "", truncated: false, size: 0, error: errnoText(err))
        }
        let size = (raw["size"] as? NSNumber)?.uint64Value ?? UInt64(data.count)
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        return TextLoad(text: text, truncated: size > UInt64(data.count), size: size, error: nil)
    }
}

struct TextFileEditorView: View {
    let path: String

    @State private var text = ""
    @State private var originalText = ""
    @State private var loaded = false
    @State private var truncated = false
    @State private var fileSize: UInt64 = 0
    @State private var errorText: String?
    @State private var saving = false
    @State private var notice: Notice?

    private var dirty: Bool { loaded && text != originalText }

    var body: some View {
        Group {
            if let e = errorText, !loaded {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.largeTitle)
                        .foregroundStyle(.orange)
                    Text(e).font(.footnote).multilineTextAlignment(.center).padding()
                }
            } else if !loaded {
                ProgressView("读取中…")
            } else {
                VStack(spacing: 0) {
                    if truncated {
                        Text("文件较大（\(humanSize(fileSize))），仅只读显示前 2 MB")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    }
                    TextEditor(text: $text)
                        .font(.system(.footnote, design: .monospaced))
                        .autocorrectionDisabled(true)
                        .textInputAutocapitalization(.never)
                        .disabled(truncated)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(saving ? "保存中…" : "保存") { save() }
                            .disabled(!dirty || truncated || saving)
                    }
                }
            }
        }
        .alert(item: $notice) { n in
            Alert(title: Text(n.title), message: Text(n.message), dismissButton: .default(Text("好")))
        }
        .task { await load() }
    }

    private func load() async {
        let p = path
        let res = await Task.detached(priority: .userInitiated) { TextLoad.load(path: p) }.value
        if let e = res.error { errorText = e }
        text = res.text
        originalText = res.text
        truncated = res.truncated
        fileSize = res.size
        loaded = true
    }

    private func save() {
        saving = true
        let p = path
        let data = Data(text.utf8)
        let snapshot = text
        Task.detached(priority: .userInitiated) {
            let raw = hd_write_file(p, data, 0o644) as? [String: Any] ?? [:]
            let ok = (raw["ok"] as? Bool) ?? false
            let err = (raw["errno"] as? NSNumber)?.int32Value ?? 0
            let written = (raw["bytesWritten"] as? NSNumber)?.intValue ?? 0
            let title = ok ? "已保存" : "保存失败"
            let msg = ok ? "写入 \(written) 字节" : errnoText(err)
            await MainActor.run {
                self.saving = false
                if ok { self.originalText = snapshot }
                self.notice = Notice(title: title, message: msg)
            }
        }
    }
}

// MARK: - hex viewer

struct HexLoad: Sendable {
    let rows: [HexFileView.HexRow]
    let size: UInt64
    let truncated: Bool
    let error: String?

    static func load(path: String) -> HexLoad {
        let raw = hd_read(path, 0, 32768) as? [String: Any] ?? [:]
        guard (raw["ok"] as? Bool) == true, let data = raw["data"] as? Data else {
            let err = (raw["errnoValue"] as? NSNumber)?.int32Value ?? 0
            return HexLoad(rows: [], size: 0, truncated: false, error: errnoText(err))
        }
        let size = (raw["size"] as? NSNumber)?.uint64Value ?? UInt64(data.count)
        let bytes = [UInt8](data)
        var rows: [HexFileView.HexRow] = []
        var i = 0
        var rowID = 0
        while i < bytes.count {
            let end = min(i + 8, bytes.count)
            var hexParts: [String] = []
            var ascii = ""
            for j in i..<end {
                let b = bytes[j]
                hexParts.append(String(format: "%02X", b))
                if b >= 32 && b < 127 {
                    ascii.append(Character(UnicodeScalar(b)))
                } else {
                    ascii.append(".")
                }
            }
            let pad = String(repeating: "   ", count: 8 - (end - i))
            rows.append(HexFileView.HexRow(id: rowID,
                                           offset: String(format: "%08X", i),
                                           hex: hexParts.joined(separator: " ") + pad,
                                           ascii: ascii))
            rowID += 1
            i = end
        }
        return HexLoad(rows: rows, size: size, truncated: size > UInt64(data.count), error: nil)
    }
}

struct HexFileView: View {
    let path: String

    struct HexRow: Identifiable, Sendable {
        let id: Int
        let offset: String
        let hex: String
        let ascii: String
    }

    @State private var rows: [HexRow] = []
    @State private var loaded = false
    @State private var errorText: String?
    @State private var totalSize: UInt64 = 0
    @State private var truncated = false

    var body: some View {
        Group {
            if !loaded {
                ProgressView("读取中…")
            } else if let e = errorText {
                Text(e).padding()
            } else {
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        if truncated {
                            Text("仅显示前 32 KB（文件共 \(humanSize(totalSize))）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.bottom, 4)
                        }
                        ForEach(rows) { r in
                            HStack(spacing: 8) {
                                Text(r.offset).foregroundStyle(.secondary)
                                Text(r.hex)
                                Text(r.ascii).foregroundStyle(.secondary)
                            }
                            .font(.system(size: 10, design: .monospaced))
                            .lineLimit(1)
                        }
                    }
                    .padding(8)
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        let p = path
        let res = await Task.detached(priority: .userInitiated) { HexLoad.load(path: p) }.value
        rows = res.rows
        errorText = res.error
        totalSize = res.size
        truncated = res.truncated
        loaded = true
    }
}

// MARK: - share

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
