import Foundation

/// 一条替换净化规则（兼容 legado 的字段）
struct CleanRule: Identifiable, Codable, Hashable {

    var id: String
    var name: String
    var group: String
    var pattern: String
    var replacement: String
    var isEnabled: Bool
    var isRegex: Bool
    var scopeTitle: Bool        // 作用于章节标题
    var scopeContent: Bool      // 作用于正文
    var include: String         // 只对这些书名生效
    var exclude: String         // 跳过这些书名

    init(id: String = UUID().uuidString,
         name: String = "",
         group: String = "",
         pattern: String = "",
         replacement: String = "",
         isEnabled: Bool = true,
         isRegex: Bool = true,
         scopeTitle: Bool = false,
         scopeContent: Bool = true,
         include: String = "",
         exclude: String = "") {
        self.id = id
        self.name = name
        self.group = group
        self.pattern = pattern
        self.replacement = replacement
        self.isEnabled = isEnabled
        self.isRegex = isRegex
        self.scopeTitle = scopeTitle
        self.scopeContent = scopeContent
        self.include = include
        self.exclude = exclude
    }

    /// 兼容 legado 导出：isRegex / timeoutMillisecond / scope 等字段名
    enum CodingKeys: String, CodingKey {
        case id, name, group, pattern, replacement
        case isEnabled, isRegex, scopeTitle, scopeContent, include, exclude
        // legado 别名
        case title, rule, replace, enabled, scope
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id      = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        name    = (try? c.decode(String.self, forKey: .name))
                ?? (try? c.decode(String.self, forKey: .title))
                ?? "未命名规则"
        group   = (try? c.decode(String.self, forKey: .group)) ?? ""
        pattern = (try? c.decode(String.self, forKey: .pattern))
                ?? (try? c.decode(String.self, forKey: .rule))
                ?? ""
        replacement = (try? c.decode(String.self, forKey: .replacement))
                    ?? (try? c.decode(String.self, forKey: .replace))
                    ?? ""
        isEnabled = (try? c.decode(Bool.self, forKey: .isEnabled))
                 ?? (try? c.decode(Bool.self, forKey: .enabled))
                 ?? true
        isRegex = (try? c.decode(Bool.self, forKey: .isRegex)) ?? true
        scopeTitle = (try? c.decode(Bool.self, forKey: .scopeTitle)) ?? false
        scopeContent = (try? c.decode(Bool.self, forKey: .scopeContent)) ?? true
        // legado 的 scope 是「替换范围（书名）」
        include = (try? c.decode(String.self, forKey: .include))
                ?? (try? c.decode(String.self, forKey: .scope))
                ?? ""
        exclude = (try? c.decode(String.self, forKey: .exclude)) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(group, forKey: .group)
        try c.encode(pattern, forKey: .pattern)
        try c.encode(replacement, forKey: .replacement)
        try c.encode(isEnabled, forKey: .isEnabled)
        try c.encode(isRegex, forKey: .isRegex)
        try c.encode(scopeTitle, forKey: .scopeTitle)
        try c.encode(scopeContent, forKey: .scopeContent)
        try c.encode(include, forKey: .include)
        try c.encode(exclude, forKey: .exclude)
    }

    var displayName: String {
        name.isEmpty ? "未命名规则" : name
    }

    var summary: String {
        let arrow = replacement.isEmpty ? "删除" : "→ \(replacement)"
        return "\(pattern) \(arrow)"
    }
}

/// 规则仓库：UserDefaults 持久化 + 文本替换
final class CleanRules: ObservableObject {

    static let shared = CleanRules()

    @Published private(set) var rules: [CleanRule] = []

    private let key = "reader.clean.rules"

    private init() {
        load()
    }

    // MARK: 增删改

    func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([CleanRule].self, from: data) else {
            rules = []
            return
        }
        rules = list
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(rules) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    func add(_ rule: CleanRule) {
        rules.insert(rule, at: 0)
        persist()
    }

    func update(_ rule: CleanRule) {
        if let i = rules.firstIndex(where: { $0.id == rule.id }) {
            rules[i] = rule
            persist()
        }
    }

    func remove(ids: Set<String>) {
        rules.removeAll { ids.contains($0.id) }
        persist()
    }

    func toggle(_ id: String) {
        guard let i = rules.firstIndex(where: { $0.id == id }) else { return }
        rules[i].isEnabled.toggle()
        persist()
    }

    /// 导入：数组 / {rules:[...]} / 单对象 都吃
    @discardableResult
    func importJSON(_ text: String) throws -> Int {
        guard let data = text.data(using: .utf8) else { return 0 }

        var incoming: [CleanRule] = []

        if let list = try? JSONDecoder().decode([CleanRule].self, from: data) {
            incoming = list
        } else if let wrapper = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let arr = (wrapper["rules"] ?? wrapper["replaceRules"]) as? [[String: Any]] {
            let d = try JSONSerialization.data(withJSONObject: arr)
            incoming = (try? JSONDecoder().decode([CleanRule].self, from: d)) ?? []
        } else if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let d = try JSONSerialization.data(withJSONObject: [obj])
            incoming = (try? JSONDecoder().decode([CleanRule].self, from: d)) ?? []
        }

        incoming = incoming.filter { !$0.pattern.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !incoming.isEmpty else { return 0 }

        var existing = Set(rules.map { $0.pattern + "||" + $0.replacement })
        var added = 0
        for r in incoming.reversed() {
            let k = r.pattern + "||" + r.replacement
            if existing.contains(k) { continue }
            rules.insert(r, at: 0)
            existing.insert(k)
            added += 1
        }
        persist()
        return added
    }

    func exportJSON() -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        guard let data = try? enc.encode(rules),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }

    // MARK: 应用

    /// 把规则作用到文本上
    func apply(_ text: String, kind: Kind, bookTitle: String) -> String {
        guard !rules.isEmpty, !text.isEmpty else { return text }

        var out = text
        for r in rules {
            guard r.isEnabled, !r.pattern.isEmpty else { continue }

            switch kind {
            case .title:   if !r.scopeTitle { continue }
            case .content: if !r.scopeContent { continue }
            }

            if !r.include.isEmpty && !bookTitle.contains(r.include) { continue }
            if !r.exclude.isEmpty && bookTitle.contains(r.exclude) { continue }

            // 太长的文本跳过，避免正则把线程卡死
            if out.count > 2_000_000 { continue }

            if r.isRegex {
                guard let regex = try? NSRegularExpression(pattern: r.pattern, options: []) else { continue }
                let range = NSRange(out.startIndex..<out.endIndex, in: out)
                out = regex.stringByReplacingMatches(in: out,
                                                     options: [],
                                                     range: range,
                                                     withTemplate: r.replacement)
            } else {
                out = out.replacingOccurrences(of: r.pattern, with: r.replacement)
            }
        }
        return out
    }

    enum Kind {
        case title, content
    }
}
