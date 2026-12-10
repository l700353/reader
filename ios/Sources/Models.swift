import SwiftUI
import UIKit

/// 书架上一本书的元数据（不含章节正文，正文按需再读）
struct BookMeta: Identifiable, Hashable {

    let id: String
    var title: String
    var chapter: Int          // 当前读到第几章（下标）
    var offset: Int           // 章节内字符偏移
    var percent: Int          // 全书进度
    var lastRead: Double      // 上次阅读时间戳
    var chapterCount: Int
    var lastChapterTitle: String   // 上次读到那章的标题
    var lastChapterOfBook: String  // 全书最后一章的标题

    // MARK: 展示用

    var coverLetter: String {
        String(title.prefix(1))
    }

    /// 由书名派生的稳定色相，保证同一本书每次颜色一样
    var coverHue: Double {
        var h = 7.0
        for u in title.unicodeScalars {
            h = (h * 31 + Double(u.value)).truncatingRemainder(dividingBy: 360)
        }
        return h
    }

    var coverColor: Color {
        Color(hue: coverHue / 360, saturation: 0.12, brightness: 0.96)
    }

    var coverTextColor: Color {
        Color(hue: coverHue / 360, saturation: 0.55, brightness: 0.48)
    }

    /// 第二行：读了多少
    var statusText: String {
        if percent >= 99 { return "已读完" }
        if percent <= 0 && chapter <= 0 { return "\(chapterCount) 章未读" }
        return "已读 \(min(chapter + 1, chapterCount)) / \(chapterCount) 章 · \(percent)%"
    }

    /// 第三行：最新章节 或 上次阅读时间
    var newestChapterText: String {
        if !lastChapterOfBook.isEmpty { return lastChapterOfBook }
        return "共 \(chapterCount) 章"
    }

    var readTimeText: String {
        guard lastRead > 0 else { return "尚未开始阅读" }
        let date = Date(timeIntervalSince1970: lastRead)
        let elapsed = Date().timeIntervalSince(date)
        let min = Int(elapsed / 60)
        if min < 1 { return "刚刚" }
        if min < 60 { return "\(min) 分钟前" }
        let hour = min / 60
        if hour < 24 { return "\(hour) 小时前" }
        let day = hour / 24
        if day == 1 { return "昨天" }
        if day < 7 { return "\(day) 天前" }
        let f = DateFormatter()
        f.dateFormat = "M月d日"
        return f.string(from: date)
    }
}

/// 一个章节
struct Chapter: Hashable {
    var title: String
    var content: String

    /// 去掉空白后的字数
    var wordCount: Int {
        content.reduce(into: 0) { n, ch in
            if !ch.isWhitespace { n += 1 }
        }
    }

    var wordText: String {
        let n = wordCount
        if n < 15 { return "卷标题" }
        if n >= 10000 { return String(format: "%.1f 万字", Double(n) / 10000) }
        return "\(n) 字"
    }
}

/// 阅读器的排版设置（存在 UserDefaults）
final class ReaderSettings: ObservableObject {

    static let shared = ReaderSettings()

    @Published var fontSize: Double    { didSet { save() } }
    @Published var letterSpacing: Double { didSet { save() } }
    @Published var lineHeight: Double  { didSet { save() } }
    @Published var paraSpacing: Double { didSet { save() } }
    @Published var indent: Double      { didSet { save() } }
    @Published var padding: Double     { didSet { save() } }
    @Published var theme: Theme        { didSet { save() } }
    @Published var align: Align        { didSet { save() } }
    @Published var font: FontChoice    { didSet { save() } }
    @Published var headerOn: Bool      { didSet { save() } }
    @Published var footerOn: Bool      { didSet { save() } }

    enum Align: String, CaseIterable {
        case justify, left
        var label: String { self == .justify ? "两端对齐" : "左对齐" }
        var nsAlignment: NSTextAlignment { self == .justify ? .justified : .left }
    }

    enum FontChoice: String, CaseIterable {
        case system, song, kai, hei
        var label: String {
            switch self {
            case .system: return "系统"
            case .song:   return "宋体"
            case .kai:    return "楷体"
            case .hei:    return "黑体"
            }
        }
        func uiFont(size: CGFloat) -> UIFont {
            switch self {
            case .system: return .systemFont(ofSize: size)
            case .song:   return UIFont(name: "Songti SC", size: size) ?? .systemFont(ofSize: size)
            case .kai:    return UIFont(name: "Kaiti SC", size: size) ?? .systemFont(ofSize: size)
            case .hei:    return UIFont(name: "PingFang SC", size: size) ?? .systemFont(ofSize: size)
            }
        }
    }

    enum Theme: String, CaseIterable {
        case light, sepia, dark

        var background: Color {
            switch self {
            case .light: return Color.white
            case .sepia: return Color(red: 0.91, green: 0.86, blue: 0.77)
            case .dark:  return Color(red: 0.086, green: 0.094, blue: 0.11)
            }
        }

        var foreground: Color {
            switch self {
            case .light: return Color(red: 0.12, green: 0.12, blue: 0.13)
            case .sepia: return Color(red: 0.29, green: 0.25, blue: 0.19)
            case .dark:  return Color(red: 0.79, green: 0.80, blue: 0.81)
            }
        }

        var secondary: Color { foreground.opacity(0.55) }

        /// UITextView / NSAttributedString 用，直接给 UIColor 更可靠
        var uiForeground: UIColor {
            switch self {
            case .light: return UIColor(red: 0.12, green: 0.12, blue: 0.13, alpha: 1)
            case .sepia: return UIColor(red: 0.29, green: 0.25, blue: 0.19, alpha: 1)
            case .dark:  return UIColor(red: 0.79, green: 0.80, blue: 0.81, alpha: 1)
            }
        }

        var uiBackground: UIColor {
            switch self {
            case .light: return .white
            case .sepia: return UIColor(red: 0.91, green: 0.86, blue: 0.77, alpha: 1)
            case .dark:  return UIColor(red: 0.086, green: 0.094, blue: 0.11, alpha: 1)
            }
        }
    }

    private init() {
        let d = UserDefaults.standard
        fontSize      = d.object(forKey: "rd.fs") as? Double ?? 19
        letterSpacing = d.object(forKey: "rd.ls") as? Double ?? 0
        lineHeight    = d.object(forKey: "rd.lh") as? Double ?? 18
        paraSpacing   = d.object(forKey: "rd.ps") as? Double ?? 6
        indent        = d.object(forKey: "rd.ind") as? Double ?? 2
        padding       = d.object(forKey: "rd.pad") as? Double ?? 22
        theme         = Theme(rawValue: d.string(forKey: "rd.theme") ?? "") ?? .light
        align         = Align(rawValue: d.string(forKey: "rd.align") ?? "") ?? .justify
        font          = FontChoice(rawValue: d.string(forKey: "rd.font") ?? "") ?? .system
        headerOn      = d.object(forKey: "rd.hdOn") as? Bool ?? true
        footerOn      = d.object(forKey: "rd.ftOn") as? Bool ?? true
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(fontSize, forKey: "rd.fs")
        d.set(letterSpacing, forKey: "rd.ls")
        d.set(lineHeight, forKey: "rd.lh")
        d.set(paraSpacing, forKey: "rd.ps")
        d.set(indent, forKey: "rd.ind")
        d.set(padding, forKey: "rd.pad")
        d.set(theme.rawValue, forKey: "rd.theme")
        d.set(align.rawValue, forKey: "rd.align")
        d.set(font.rawValue, forKey: "rd.font")
        d.set(headerOn, forKey: "rd.hdOn")
        d.set(footerOn, forKey: "rd.ftOn")
    }
}


/// 从「文件」App 或分享菜单传进来的文件
final class ExternalFile: ObservableObject {

    static let shared = ExternalFile()

    @Published var pending: URL?

    private init() {}

    func take() -> URL? {
        defer { pending = nil }
        return pending
    }
}
