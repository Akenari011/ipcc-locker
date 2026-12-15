//
//  PlistEditor.swift
//  IPCCLocker
//
//  Structured plist editor: load (xml / binary), edit the tree, save back in
//  the original format.
//

import SwiftUI
import Foundation
import CoreFoundation

enum PlistType: String, CaseIterable, Identifiable {
    case string = "字符串"
    case integer = "整数"
    case real = "浮点数"
    case bool = "布尔"
    case date = "日期"
    case data = "数据"
    case array = "数组"
    case dict = "字典"

    var id: String { rawValue }
}

struct PlistEntry: Equatable, Sendable {
    var key: String
    var value: PlistValue
}

enum PlistValue: Equatable, Sendable {
    case string(String)
    case integer(Int64)
    case real(Double)
    case bool(Bool)
    case date(Date)
    case data(Data)
    case array([PlistValue])
    case dict([PlistEntry])

    var type: PlistType {
        switch self {
        case .string: return .string
        case .integer: return .integer
        case .real: return .real
        case .bool: return .bool
        case .date: return .date
        case .data: return .data
        case .array: return .array
        case .dict: return .dict
        }
    }

    var typeName: String { type.rawValue }

    var summary: String {
        switch self {
        case .string(let s):
            let one = s.replacingOccurrences(of: "\n", with: " ")
            return one.count > 80 ? String(one.prefix(80)) + "…" : one
        case .integer(let i):
            return "\(i)"
        case .real(let d):
            return "\(d)"
        case .bool(let b):
            return b ? "true" : "false"
        case .date(let d):
            return PlistValue.dateText(d)
        case .data(let d):
            return "\(d.count) 字节"
        case .array(let a):
            return "[\(a.count) 项]"
        case .dict(let e):
            return "{\(e.count) 项}"
        }
    }

    static func dateText(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: d)
    }

    static func hexString(_ d: Data) -> String {
        var out = ""
        out.reserveCapacity(d.count * 2)
        for b in d {
            out += String(format: "%02x", b)
        }
        return out
    }

    static func dataFromHex(_ s: String) -> Data? {
        let cleaned = s.filter { !$0.isWhitespace }
        if cleaned.count % 2 != 0 { return nil }
        var out = Data(capacity: cleaned.count / 2)
        var idx = cleaned.startIndex
        while idx < cleaned.endIndex {
            let next = cleaned.index(idx, offsetBy: 2)
            let pair = cleaned[idx..<next]
            guard let b = UInt8(pair, radix: 16) else { return nil }
            out.append(b)
            idx = next
        }
        return out
    }

    func toAny() -> Any {
        switch self {
        case .string(let s): return s
        case .integer(let i): return NSNumber(value: i)
        case .real(let d): return NSNumber(value: d)
        case .bool(let b): return NSNumber(value: b)
        case .date(let d): return d
        case .data(let d): return d
        case .array(let a): return a.map { $0.toAny() }
        case .dict(let entries):
            var out: [String: Any] = [:]
            for e in entries { out[e.key] = e.value.toAny() }
            return out
        }
    }

    static func fromAny(_ any: Any) -> PlistValue? {
        if let s = any as? String { return .string(s) }
        if let num = any as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() { return .bool(num.boolValue) }
            let t = String(cString: num.objCType)
            if t == "f" || t == "d" { return .real(num.doubleValue) }
            return .integer(num.int64Value)
        }
        if let d = any as? Date { return .date(d) }
        if let d = any as? Data { return .data(d) }
        if let a = any as? [Any] {
            var out: [PlistValue] = []
            for x in a {
                if let v = fromAny(x) { out.append(v) }
            }
            return .array(out)
        }
        if let dict = any as? [String: Any] {
            var entries: [PlistEntry] = []
            for k in dict.keys.sorted() {
                if let v = fromAny(dict[k]!) {
                    entries.append(PlistEntry(key: k, value: v))
                }
            }
            return .dict(entries)
        }
        return nil
    }

    var convertibleString: String {
        switch self {
        case .string(let s): return s
        case .integer(let i): return "\(i)"
        case .real(let d): return "\(d)"
        case .bool(let b): return b ? "true" : "false"
        case .date(let d): return PlistValue.dateText(d)
        case .data(let d): return PlistValue.hexString(d)
        case .array, .dict: return ""
        }
    }

    func converted(to type: PlistType) -> PlistValue {
        switch type {
        case .string:
            return .string(convertibleString)
        case .integer:
            switch self {
            case .integer(let i): return .integer(i)
            case .real(let d): return .integer(Int64(d))
            case .bool(let b): return .integer(b ? 1 : 0)
            default: return .integer(Int64(convertibleString) ?? 0)
            }
        case .real:
            switch self {
            case .real(let d): return .real(d)
            case .integer(let i): return .real(Double(i))
            case .bool(let b): return .real(b ? 1 : 0)
            default: return .real(Double(convertibleString) ?? 0)
            }
        case .bool:
            switch self {
            case .bool(let b): return .bool(b)
            case .integer(let i): return .bool(i != 0)
            case .real(let d): return .bool(d != 0)
            default:
                let s = convertibleString.lowercased()
                return .bool(s == "true" || s == "1" || s == "yes")
            }
        case .date:
            if case .date(let d) = self { return .date(d) }
            return .date(Date())
        case .data:
            if case .data(let d) = self { return .data(d) }
            if case .string(let s) = self, let d = PlistValue.dataFromHex(s) { return .data(d) }
            return .data(Data())
        case .array:
            if case .array = self { return self }
            return .array([])
        case .dict:
            if case .dict = self { return self }
            return .dict([])
        }
    }
}

enum PIndex: Hashable {
    case key(String)
    case index(Int)
}

struct PlistRoute: Hashable {
    let path: [PIndex]
}

// MARK: - document

final class PlistDocument: ObservableObject {
    @Published var root: PlistValue
    @Published var binary: Bool
    @Published var dirty: Bool = false
    var filePath: String = ""

    init(root: PlistValue = .dict([]), binary: Bool = false) {
        self.root = root
        self.binary = binary
    }

    func replace(root: PlistValue, binary: Bool) {
        self.root = root
        self.binary = binary
        self.dirty = false
    }

    func saveNow() -> PlistSaveResult {
        PlistLoadResult.save(root: root, binary: binary, path: filePath)
    }

    func value(at path: [PIndex]) -> PlistValue? {
        var cur = root
        for idx in path {
            switch (cur, idx) {
            case (.dict(let entries), .key(let k)):
                guard let e = entries.first(where: { $0.key == k }) else { return nil }
                cur = e.value
            case (.array(let arr), .index(let i)):
                guard arr.indices.contains(i) else { return nil }
                cur = arr[i]
            default:
                return nil
            }
        }
        return cur
    }

    func setValue(_ v: PlistValue, at path: [PIndex]) {
        if path.isEmpty {
            root = v
            dirty = true
            return
        }
        root = PlistDocument.replacing(node: root, path: path, with: v)
        dirty = true
    }

    private static func replacing(node: PlistValue, path: [PIndex], with v: PlistValue) -> PlistValue {
        guard let first = path.first else { return v }
        let rest = Array(path.dropFirst())
        switch (node, first) {
        case (.dict(let entries), .key(let k)):
            var es = entries
            if let i = es.firstIndex(where: { $0.key == k }) {
                es[i].value = replacing(node: es[i].value, path: rest, with: v)
            }
            return .dict(es)
        case (.array(let arr), .index(let i)):
            var a = arr
            if a.indices.contains(i) {
                a[i] = replacing(node: a[i], path: rest, with: v)
            }
            return .array(a)
        default:
            return node
        }
    }

    func string(at path: [PIndex]) -> String? {
        if case .string(let s)? = value(at: path) { return s }
        return nil
    }

    func bool(at path: [PIndex]) -> Bool? {
        if case .bool(let b)? = value(at: path) { return b }
        return nil
    }

    func date(at path: [PIndex]) -> Date? {
        if case .date(let d)? = value(at: path) { return d }
        return nil
    }

    func addKey(_ key: String, type: PlistType, in dictPath: [PIndex]) -> String? {
        guard !key.isEmpty else { return "键不能为空" }
        guard case .dict(let entries)? = value(at: dictPath) else { return "当前节点不是字典" }
        if entries.contains(where: { $0.key == key }) { return "键已存在：\(key)" }
        let initial: PlistValue
        switch type {
        case .string: initial = .string("")
        case .integer: initial = .integer(0)
        case .real: initial = .real(0)
        case .bool: initial = .bool(false)
        case .date: initial = .date(Date())
        case .data: initial = .data(Data())
        case .array: initial = .array([])
        case .dict: initial = .dict([])
        }
        var es = entries
        es.append(PlistEntry(key: key, value: initial))
        setValue(.dict(es), at: dictPath)
        return nil
    }

    func renameKey(_ oldKey: String, to newKey: String, in dictPath: [PIndex]) -> String? {
        guard !newKey.isEmpty else { return "键不能为空" }
        if newKey == oldKey { return nil }
        guard case .dict(let entries)? = value(at: dictPath) else { return "当前节点不是字典" }
        if entries.contains(where: { $0.key == newKey }) { return "键已存在：\(newKey)" }
        var es = entries
        guard let i = es.firstIndex(where: { $0.key == oldKey }) else { return "键不存在" }
        es[i].key = newKey
        setValue(.dict(es), at: dictPath)
        return nil
    }

    func addElement(in arrayPath: [PIndex]) {
        guard case .array(let arr)? = value(at: arrayPath) else { return }
        setValue(.array(arr + [.string("")]), at: arrayPath)
    }

    func remove(at path: [PIndex]) {
        guard let last = path.last else { return }
        let parentPath = Array(path.dropLast())
        guard let parent = value(at: parentPath) else { return }
        switch (parent, last) {
        case (.dict(let entries), .key(let k)):
            setValue(.dict(entries.filter { $0.key != k }), at: parentPath)
        case (.array(let arr), .index(let i)):
            if arr.indices.contains(i) {
                var a = arr
                a.remove(at: i)
                setValue(.array(a), at: parentPath)
            }
        default:
            break
        }
    }
}

// MARK: - load / save

struct PlistLoadResult: Sendable {
    let ok: Bool
    let root: PlistValue
    let binary: Bool
    let error: String

    static func load(path: String) -> PlistLoadResult {
        let raw = hd_read(path, 0, 16 * 1024 * 1024) as? [String: Any] ?? [:]
        guard (raw["ok"] as? Bool) == true, let data = raw["data"] as? Data else {
            let err = (raw["errnoValue"] as? NSNumber)?.int32Value ?? 0
            return PlistLoadResult(ok: false, root: .dict([]), binary: false, error: errnoText(err))
        }
        var fmt = PropertyListSerialization.PropertyListFormat.xml
        do {
            let any = try PropertyListSerialization.propertyList(from: data, options: [], format: &fmt)
            guard let value = PlistValue.fromAny(any) else {
                return PlistLoadResult(ok: false, root: .dict([]), binary: false, error: "不支持的 plist 根类型")
            }
            let isBinary = fmt == .binary || data.starts(with: Data("bplist".utf8))
            return PlistLoadResult(ok: true, root: value, binary: isBinary, error: "")
        } catch {
            return PlistLoadResult(ok: false, root: .dict([]), binary: false,
                                   error: "解析失败：\(error.localizedDescription)")
        }
    }

    static func save(root: PlistValue, binary: Bool, path: String) -> PlistSaveResult {
        let fmt: PropertyListSerialization.PropertyListFormat = binary ? .binary : .xml
        do {
            let data = try PropertyListSerialization.data(fromPropertyList: root.toAny(),
                                                           format: fmt, options: 0)
            let raw = hd_write_file(path, data, 0o644) as? [String: Any] ?? [:]
            if (raw["ok"] as? Bool) == true {
                return PlistSaveResult(ok: true, message: "写入 \(data.count) 字节")
            }
            let err = (raw["errno"] as? NSNumber)?.int32Value ?? 0
            return PlistSaveResult(ok: false, message: errnoText(err))
        } catch {
            return PlistSaveResult(ok: false, message: "序列化失败：\(error.localizedDescription)")
        }
    }
}

struct PlistSaveResult: Sendable {
    let ok: Bool
    let message: String
}

// MARK: - plist editor view

struct PlistEditorView: View {
    let path: String
    @StateObject private var doc = PlistDocument()
    @State private var loading = true
    @State private var loadError: String?
    @State private var notice: Notice?
    @State private var saving = false

    var body: some View {
        Group {
            if loading {
                ProgressView("读取 plist…")
            } else if let e = loadError {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.largeTitle)
                        .foregroundStyle(.orange)
                    Text(e)
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                        .padding()
                }
            } else {
                PlistNodeView(doc: doc, path: [])
            }
        }
        .navigationDestination(for: PlistRoute.self) { route in
            PlistNodeView(doc: doc, path: route.path)
                .navigationTitle(nodeTitle(route.path))
                .navigationBarTitleDisplayMode(.inline)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(saving ? "保存中…" : (doc.dirty ? "保存*" : "保存")) { save() }
                    .disabled(loading || loadError != nil || saving)
            }
        }
        .alert(item: $notice) { n in
            Alert(title: Text(n.title), message: Text(n.message), dismissButton: .default(Text("好")))
        }
        .task { await load() }
    }

    private func nodeTitle(_ p: [PIndex]) -> String {
        guard let last = p.last else { return "plist" }
        switch last {
        case .key(let k): return k
        case .index(let i): return "Item \(i + 1)"
        }
    }

    private func load() async {
        let p = path
        let res = await Task.detached(priority: .userInitiated) { PlistLoadResult.load(path: p) }.value
        if res.ok {
            doc.replace(root: res.root, binary: res.binary)
            doc.filePath = p
        } else {
            loadError = res.error
        }
        loading = false
    }

    private func save() {
        saving = true
        let root = doc.root
        let binary = doc.binary
        let p = path
        Task.detached(priority: .userInitiated) {
            let res = PlistLoadResult.save(root: root, binary: binary, path: p)
            let ok = res.ok
            let msg = res.message
            await MainActor.run {
                self.saving = false
                if ok { self.doc.dirty = false }
                self.notice = Notice(title: ok ? "已保存" : "保存失败", message: msg)
            }
        }
    }
}

// MARK: - node editor

enum NodeSheet: Identifiable {
    case addKey
    case renameKey(String)

    var id: String {
        switch self {
        case .addKey: return "add"
        case .renameKey(let k): return "rename:\(k)"
        }
    }
}

struct PlistNodeView: View {
    @ObservedObject var doc: PlistDocument
    let path: [PIndex]

    @State private var sheet: NodeSheet?

    var body: some View {
        Group {
            if let value = doc.value(at: path) {
                switch value {
                case .dict(let entries):
                    dictList(entries)
                case .array(let items):
                    arrayList(items)
                default:
                    ScalarEditor(doc: doc, path: path)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "questionmark.folder").font(.largeTitle).foregroundStyle(.secondary)
                    Text("节点不存在").foregroundStyle(.secondary)
                }
            }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .addKey:
                AddKeySheet(doc: doc, dictPath: path)
            case .renameKey(let k):
                RenameKeySheet(doc: doc, dictPath: path, oldKey: k)
            }
        }
    }

    @ViewBuilder private func dictList(_ entries: [PlistEntry]) -> some View {
        List {
            Section("字典 · \(entries.count) 项") {
                ForEach(entries, id: \.key) { entry in
                    NavigationLink(value: PlistRoute(path: path + [.key(entry.key)])) {
                        HStack(spacing: 8) {
                            Text(entry.key).lineLimit(1)
                            Spacer(minLength: 6)
                            Text(entry.value.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text(entry.value.typeName)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            doc.remove(at: path + [.key(entry.key)])
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                    .contextMenu {
                        Button {
                            sheet = .renameKey(entry.key)
                        } label: {
                            Label("重命名字典键", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            doc.remove(at: path + [.key(entry.key)])
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
            Section {
                Button {
                    sheet = .addKey
                } label: {
                    Label("添加键", systemImage: "plus")
                }
            }
        }
    }

    @ViewBuilder private func arrayList(_ items: [PlistValue]) -> some View {
        List {
            Section("数组 · \(items.count) 项") {
                ForEach(items.indices, id: \.self) { idx in
                    NavigationLink(value: PlistRoute(path: path + [.index(idx)])) {
                        HStack(spacing: 8) {
                            Text("Item \(idx + 1)").foregroundStyle(.secondary)
                            Spacer(minLength: 6)
                            Text(items[idx].summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Text(items[idx].typeName)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            doc.remove(at: path + [.index(idx)])
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
            Section {
                Button {
                    doc.addElement(in: path)
                } label: {
                    Label("添加元素（字符串）", systemImage: "plus")
                }
            }
        }
    }
}

// MARK: - scalar editors

struct ScalarEditor: View {
    @ObservedObject var doc: PlistDocument
    let path: [PIndex]

    var body: some View {
        Form {
            if let value = doc.value(at: path) {
                Section {
                    scalarEditor(for: value)
                } header: {
                    Text("值 · \(value.typeName)")
                }
                Section {
                    Menu {
                        ForEach(PlistType.allCases) { t in
                            Button(t.rawValue) {
                                doc.setValue(value.converted(to: t), at: path)
                            }
                        }
                    } label: {
                        Label("转换为其他类型", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
            }
        }
    }

    @ViewBuilder private func scalarEditor(for value: PlistValue) -> some View {
        switch value {
        case .string(let s):
            StringEditor(doc: doc, path: path, initial: s)
        case .integer(let i):
            IntEditor(doc: doc, path: path, value: i)
        case .real(let d):
            RealEditor(doc: doc, path: path, value: d)
        case .bool:
            BoolEditor(doc: doc, path: path)
        case .date(let d):
            DateEditor(doc: doc, path: path, value: d)
        case .data(let d):
            DataEditor(doc: doc, path: path, value: d)
        default:
            EmptyView()
        }
    }
}

struct StringEditor: View {
    @ObservedObject var doc: PlistDocument
    let path: [PIndex]
    let initial: String
    @State private var text: String

    init(doc: PlistDocument, path: [PIndex], initial: String) {
        self.doc = doc
        self.path = path
        self.initial = initial
        _text = State(initialValue: initial)
    }

    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("字符串值", text: $text, axis: .vertical)
                .font(.system(.body, design: .monospaced))
                .autocorrectionDisabled(true)
                .textInputAutocapitalization(.never)
                .lineLimit(1...5)
                .onChange(of: text) { _, newValue in
                    doc.setValue(.string(newValue), at: path)
                }
            Button("写回并立即保存到文件") {
                doc.setValue(.string(text), at: path)
                let r = doc.saveNow()
                if r.ok { doc.dirty = false }
                message = r.ok ? "已保存（\(r.message)）" : "保存失败：\(r.message)"
            }
            if let m = message {
                Text(m).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

struct IntEditor: View {
    @ObservedObject var doc: PlistDocument
    let path: [PIndex]
    @State private var text: String
    @State private var bad = false

    init(doc: PlistDocument, path: [PIndex], value: Int64) {
        self.doc = doc
        self.path = path
        _text = State(initialValue: String(value))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("整数", text: $text)
                .keyboardType(.numbersAndPunctuation)
                .font(.system(.body, design: .monospaced))
                .onChange(of: text) { _, newValue in
                    if let v = Int64(newValue.trimmingCharacters(in: .whitespaces)) {
                        bad = false
                        doc.setValue(.integer(v), at: path)
                    } else {
                        bad = true
                    }
                }
            if bad {
                Text("无效的整数").font(.caption).foregroundStyle(.red)
            }
        }
    }
}

struct RealEditor: View {
    @ObservedObject var doc: PlistDocument
    let path: [PIndex]
    @State private var text: String
    @State private var bad = false

    init(doc: PlistDocument, path: [PIndex], value: Double) {
        self.doc = doc
        self.path = path
        _text = State(initialValue: String(value))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("浮点数", text: $text)
                .keyboardType(.numbersAndPunctuation)
                .font(.system(.body, design: .monospaced))
                .onChange(of: text) { _, newValue in
                    if let v = Double(newValue.trimmingCharacters(in: .whitespaces)) {
                        bad = false
                        doc.setValue(.real(v), at: path)
                    } else {
                        bad = true
                    }
                }
            if bad {
                Text("无效的浮点数").font(.caption).foregroundStyle(.red)
            }
        }
    }
}

struct BoolEditor: View {
    @ObservedObject var doc: PlistDocument
    let path: [PIndex]

    var body: some View {
        Toggle("值", isOn: Binding(get: { doc.bool(at: path) ?? false },
                                  set: { doc.setValue(.bool($0), at: path) }))
    }
}

struct DateEditor: View {
    @ObservedObject var doc: PlistDocument
    let path: [PIndex]
    @State private var date: Date

    init(doc: PlistDocument, path: [PIndex], value: Date) {
        self.doc = doc
        self.path = path
        _date = State(initialValue: value)
    }

    var body: some View {
        DatePicker("日期", selection: $date, displayedComponents: [.date, .hourAndMinute])
            .onChange(of: date) { _, newValue in
                doc.setValue(.date(newValue), at: path)
            }
    }
}

struct DataEditor: View {
    @ObservedObject var doc: PlistDocument
    let path: [PIndex]
    @State private var hex: String
    @State private var bad = false

    init(doc: PlistDocument, path: [PIndex], value: Data) {
        self.doc = doc
        self.path = path
        _hex = State(initialValue: PlistValue.hexString(value))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextEditor(text: $hex)
                .font(.system(.footnote, design: .monospaced))
                .autocorrectionDisabled(true)
                .textInputAutocapitalization(.never)
                .frame(minHeight: 100)
                .onChange(of: hex) { _, newValue in
                    if let d = PlistValue.dataFromHex(newValue) {
                        bad = false
                        doc.setValue(.data(d), at: path)
                    } else {
                        bad = true
                    }
                }
            if bad {
                Text("十六进制格式无效").font(.caption).foregroundStyle(.red)
            } else {
                Text("\(hex.filter { !$0.isWhitespace }.count / 2) 字节")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - add / rename key sheets

struct AddKeySheet: View {
    @ObservedObject var doc: PlistDocument
    let dictPath: [PIndex]

    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var type: PlistType = .string
    @State private var value = ""
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("键名") {
                    TextField("新键名", text: $key)
                        .disableAutocorrection(true)
                        .textInputAutocapitalization(.never)
                        .font(.system(.body, design: .monospaced))
                }
                Section("类型") {
                    Picker("类型", selection: $type) {
                        ForEach(PlistType.allCases) { t in
                            Text(t.rawValue).tag(t)
                        }
                    }
                }
                if type == .string {
                    Section("字符串值") {
                        TextField("值（可直接填）", text: $value)
                            .disableAutocorrection(true)
                            .textInputAutocapitalization(.never)
                            .font(.system(.body, design: .monospaced))
                    }
                }
                if let e = errorText {
                    Section {
                        Text(e).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("添加键")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加") {
                        if let err = doc.addKey(key, type: type, in: dictPath) {
                            errorText = err
                        } else {
                            if type == .string, !value.isEmpty {
                                doc.setValue(.string(value), at: dictPath + [.key(key)])
                            }
                            dismiss()
                        }
                    }
                }
            }
        }
    }
}

struct RenameKeySheet: View {
    @ObservedObject var doc: PlistDocument
    let dictPath: [PIndex]
    let oldKey: String

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var errorText: String?

    init(doc: PlistDocument, dictPath: [PIndex], oldKey: String) {
        self.doc = doc
        self.dictPath = dictPath
        self.oldKey = oldKey
        _text = State(initialValue: oldKey)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("键名") {
                    TextField("新键名", text: $text)
                        .disableAutocorrection(true)
                        .textInputAutocapitalization(.never)
                        .font(.system(.body, design: .monospaced))
                }
                if let e = errorText {
                    Section {
                        Text(e).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("重命名键")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("重命名") {
                        if let err = doc.renameKey(oldKey, to: text, in: dictPath) {
                            errorText = err
                        } else {
                            dismiss()
                        }
                    }
                }
            }
        }
    }
}
