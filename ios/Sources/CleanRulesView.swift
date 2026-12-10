import SwiftUI
import UniformTypeIdentifiers

/// 替换净化：规则列表 + 编辑 + 导入导出
struct CleanRulesView: View {

    @ObservedObject private var store = CleanRules.shared
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var editing: CleanRule?
    @State private var showImporter = false
    @State private var showURLInput = false
    @State private var urlText = ""
    @State private var message: String?

    private var filtered: [CleanRule] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return store.rules }
        return store.rules.filter {
            $0.name.localizedCaseInsensitiveContains(q)
            || $0.group.localizedCaseInsensitiveContains(q)
            || $0.pattern.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if filtered.isEmpty {
                    Text(store.rules.isEmpty ? "还没有规则\n点右上角 + 新建或导入" : "没有匹配的规则")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                        .multilineTextAlignment(.center)
                        .listRowSeparator(.hidden)
                }

                ForEach(filtered) { rule in
                    CleanRuleRow(rule: rule,
                                 onToggle: { store.toggle(rule.id) },
                                 onEdit: { editing = rule },
                                 onDelete: { store.remove(ids: [rule.id]) })
                }
            }
            .listStyle(.plain)
            .searchable(text: $query, prompt: "替换净化-搜索")
            .navigationTitle("替换净化")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            editing = CleanRule()
                        } label: {
                            Label("新建替换", systemImage: "plus")
                        }
                        Button {
                            showImporter = true
                        } label: {
                            Label("本地导入", systemImage: "doc.badge.plus")
                        }
                        Button {
                            showURLInput = true
                        } label: {
                            Label("网络导入", systemImage: "globe")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                }
            }
            .sheet(item: $editing) { rule in
                CleanRuleEditor(rule: rule) { saved in
                    if store.rules.contains(where: { $0.id == saved.id }) {
                        store.update(saved)
                    } else {
                        store.add(saved)
                    }
                }
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.json, .text, .data],
                          allowsMultipleSelection: false) { result in
                handleImport(result)
            }
            .alert("网络导入", isPresented: $showURLInput) {
                TextField("https://…", text: $urlText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("下载") { download() }
                Button("取消", role: .cancel) { urlText = "" }
            } message: {
                Text("粘贴一个 JSON 规则文件的直链")
            }
            .alert("提示", isPresented: Binding(get: { message != nil },
                                               set: { if !$0 { message = nil } })) {
                Button("好", role: .cancel) { message = nil }
            } message: {
                Text(message ?? "")
            }
        }
    }

    // MARK: 导入

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            do {
                let text = try String(contentsOf: url, encoding: .utf8)
                let n = try store.importJSON(text)
                message = n > 0 ? "导入完成：新增 \(n) 条" : "没有解析到新规则（可能都已存在）"
            } catch {
                message = "导入失败：\(error.localizedDescription)"
            }
        case .failure(let error):
            message = error.localizedDescription
        }
    }

    private func download() {
        let raw = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        urlText = ""
        guard let url = URL(string: raw), raw.lowercased().hasPrefix("http") else {
            message = "地址要以 http:// 或 https:// 开头"
            return
        }
        Task {
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                guard let text = String(data: data, encoding: .utf8) else {
                    await MainActor.run { message = "下载的内容不是纯文本" }
                    return
                }
                let n = try store.importJSON(text)
                await MainActor.run {
                    message = n > 0 ? "导入完成：新增 \(n) 条" : "没有解析到新规则"
                }
            } catch {
                await MainActor.run { message = "下载失败：\(error.localizedDescription)" }
            }
        }
    }
}

// MARK: - 编辑

struct CleanRuleEditor: View {

    @State var rule: CleanRule
    let onSave: (CleanRule) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("名称") {
                    TextField("比如：修正双引号", text: $rule.name)
                }
                Section("分组") {
                    TextField("比如：排版 / 标点", text: $rule.group)
                }
                Section("替换规则") {
                    TextField("本章未完.*?请收藏", text: $rule.pattern, axis: .vertical)
                        .font(.system(.body, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Toggle("使用正则表达式", isOn: $rule.isRegex)
                }
                Section("替换为") {
                    TextField("留空表示删除匹配内容", text: $rule.replacement)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section("作用范围") {
                    Toggle("作用于标题", isOn: $rule.scopeTitle)
                    Toggle("作用于正文", isOn: $rule.scopeContent)
                }
                Section("限定书目") {
                    TextField("替换范围（书名包含才生效）", text: $rule.include)
                    TextField("排除范围（书名包含则跳过）", text: $rule.exclude)
                }
            }
            .navigationTitle("替换规则编辑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") { save() }
                        .bold()
                }
            }
            .alert("无法保存", isPresented: Binding(get: { errorText != nil },
                                                   set: { if !$0 { errorText = nil } })) {
                Button("好", role: .cancel) { errorText = nil }
            } message: {
                Text(errorText ?? "")
            }
        }
    }

    private func save() {
        let pattern = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pattern.isEmpty else {
            errorText = "替换规则不能为空"
            return
        }
        if rule.isRegex {
            do { _ = try NSRegularExpression(pattern: pattern) }
            catch {
                errorText = "正则写错了：\(error.localizedDescription)"
                return
            }
        }
        guard rule.scopeTitle || rule.scopeContent else {
            errorText = "至少要勾选「作用于标题」或「作用于正文」"
            return
        }

        rule.pattern = pattern
        if rule.name.trimmingCharacters(in: .whitespaces).isEmpty {
            rule.name = "未命名规则"
        }
        onSave(rule)
        dismiss()
    }
}


// MARK: - 单行

struct CleanRuleRow: View {

    let rule: CleanRule
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: onToggle) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(rule.isEnabled
                          ? Color(red: 0.83, green: 0.33, blue: 0.31)
                          : Color(UIColor.systemGray4))
                    .frame(width: 22, height: 22)
                    .overlay {
                        if rule.isEnabled {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 5) {
                Text(rule.displayName)
                    .font(.system(size: 16))
                    .foregroundStyle(rule.isEnabled ? Color.primary : Color.secondary)
                if !rule.group.isEmpty {
                    Text("(\(rule.group))")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color(UIColor.tertiaryLabel))
                }
            }

            Spacer()

            Button(action: onEdit) {
                Image(systemName: "square.and.pencil")
                    .foregroundStyle(Color.secondary)
            }
            .buttonStyle(.plain)
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive, action: onDelete) {
                Label("删除", systemImage: "trash")
            }
        }
    }
}
