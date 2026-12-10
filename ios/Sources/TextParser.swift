import Foundation

/// TXT 解码 + 分章（从网页版逻辑移植过来，保持行为一致）
enum TextParser {

    // MARK: 解码

    static func decode(_ data: Data) -> String {
        // 1) 严格 UTF-8
        if let s = String(data: data, encoding: .utf8) { return s }

        // 2) BOM
        let bytes = [UInt8](data.prefix(2))
        if bytes.count == 2 {
            if bytes[0] == 0xFF && bytes[1] == 0xFE {
                if let s = String(data: data, encoding: .utf16LittleEndian) { return s }
            }
            if bytes[0] == 0xFE && bytes[1] == 0xFF {
                if let s = String(data: data, encoding: .utf16BigEndian) { return s }
            }
        }

        // 3) GB18030（覆盖 GBK / GB2312）
        let gbEncoding = CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
        if let s = String(data: data, encoding: String.Encoding(rawValue: gbEncoding)) { return s }

        // 4) 兜底
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: 分章

    private static let chapterPattern =
        #"^[ \t　]*((?:第[零一二三四五六七八九十百千万两0-9]{1,10}[章节回卷集篇部]|序[章言]?|前言|后记|尾声|番外)[^\n]{0,40})[ \t　]*$"#

    static func splitChapters(_ text: String) -> [Chapter] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
                                 .replacingOccurrences(of: "\r", with: "\n")

        guard let regex = try? NSRegularExpression(pattern: chapterPattern,
                                                   options: [.anchorsMatchLines]) else {
            return chunkFallback(normalized)
        }

        let ns = normalized as NSString
        let matches = regex.matches(in: normalized, range: NSRange(location: 0, length: ns.length))

        // 章节标记少于 2 个：按 3000 字切块
        guard matches.count >= 2 else { return chunkFallback(normalized) }

        var result: [Chapter] = []

        // 第一个标记之前的内容（如果有意义）
        if let first = matches.first {
            let head = ns.substring(to: first.range.location).trimmingCharacters(in: .whitespacesAndNewlines)
            if head.count > 20 {
                result.append(Chapter(title: "开始", content: head))
            }
        }

        for (idx, m) in matches.enumerated() {
            let titleRange = m.range(at: 1)
            let title = ns.substring(with: titleRange).trimmingCharacters(in: .whitespaces)

            let start = m.range.location
            let end = (idx + 1 < matches.count) ? matches[idx + 1].range.location : ns.length
            guard end >= start else { continue }

            var body = ns.substring(with: NSRange(location: start, length: end - start))

            // 去掉标题那一行
            if let nl = body.firstIndex(of: "\n") {
                body = String(body[body.index(after: nl)...])
            } else {
                body = ""
            }

            result.append(Chapter(title: title, content: body.trimmingCharacters(in: .whitespacesAndNewlines)))
        }

        return result.isEmpty ? chunkFallback(normalized) : result
    }

    /// 找不到章节标题时，按 3000 字一块切开
    private static func chunkFallback(_ text: String) -> [Chapter] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [Chapter(title: "正文", content: "")] }

        let size = 3000
        var out: [Chapter] = []
        var index = trimmed.startIndex
        var n = 1

        while index < trimmed.endIndex {
            let next = trimmed.index(index, offsetBy: size, limitedBy: trimmed.endIndex) ?? trimmed.endIndex
            out.append(Chapter(title: "第 \(n) 节", content: String(trimmed[index..<next])))
            index = next
            n += 1
        }
        return out
    }
}
