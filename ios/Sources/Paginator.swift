import UIKit
import CoreText

/// 分页引擎：把一章正文按当前排版切成一页页的字符串
enum Paginator {

    /// 一段排好版的文字
    struct Page {
        let text: String
        /// 这段文字在整章里的起始字符偏移（用于记住阅读位置）
        let offset: Int
    }

    /// - Parameters:
    ///   - text: 整章正文
    ///   - size: 一页可用的排版区域（已扣掉边距）
    ///   - font: 字号
    ///   - lineSpacing: 行间距（px）
    ///   - paragraphSpacing: 段间距（px）
    ///   - firstLineIndent: 首行缩进（px）
    static func paginate(text: String,
                         size: CGSize,
                         font: UIFont,
                         lineSpacing: CGFloat,
                         paragraphSpacing: CGFloat,
                         firstLineIndent: CGFloat,
                         letterSpacing: CGFloat = 0,
                         alignment: NSTextAlignment = .justified) -> [Page] {

        guard !text.isEmpty, size.width > 10, size.height > 10 else {
            return [Page(text: text, offset: 0)]
        }

        let attributed = makeAttributed(text: text,
                                        font: font,
                                        lineSpacing: lineSpacing,
                                        paragraphSpacing: paragraphSpacing,
                                        firstLineIndent: firstLineIndent,
                                        letterSpacing: letterSpacing,
                                        alignment: alignment)

        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: CGRect(origin: .zero, size: size), transform: nil)

        var pages: [Page] = []
        var start = 0
        let total = attributed.length

        while start < total {
            let frame = CTFramesetterCreateFrame(
                framesetter,
                CFRange(location: start, length: 0),
                path,
                nil
            )
            let visible = CTFrameGetVisibleStringRange(frame)
            guard visible.length > 0 else { break }

            // 尽量在段落边界切开，避免一页开始半句话
            var length = visible.length
            let ns = (text as NSString)
            let limit = min(start + length, ns.length)
            if limit < ns.length {
                let searchRange = NSRange(location: start + max(0, length - 200),
                                          length: min(200, limit - (start + max(0, length - 200))))
                if searchRange.length > 0 {
                    let newline = ns.range(of: "\n", options: .backwards, range: searchRange)
                    if newline.location != NSNotFound {
                        length = newline.location - start + 1
                    }
                }
            }

            let safeLength = max(1, min(length, total - start))
            let piece = ns.substring(with: NSRange(location: start, length: safeLength))
            pages.append(Page(text: piece, offset: start))
            start += safeLength
        }

        return pages.isEmpty ? [Page(text: text, offset: 0)] : pages
    }

    // MARK: - 排版本

    static func makeAttributed(text: String,
                               font: UIFont,
                               lineSpacing: CGFloat,
                               paragraphSpacing: CGFloat,
                               firstLineIndent: CGFloat,
                               letterSpacing: CGFloat = 0,
                               alignment: NSTextAlignment = .justified) -> NSAttributedString {

        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.paragraphSpacing = paragraphSpacing
        style.firstLineHeadIndent = firstLineIndent
        style.headIndent = 0
        style.tailIndent = 0
        style.alignment = alignment
        style.lineBreakMode = .byWordWrapping

        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .paragraphStyle: style,
            .foregroundColor: UIColor.label
        ]
        if letterSpacing != 0 {
            attrs[.kern] = letterSpacing
        }
        return NSAttributedString(string: text, attributes: attrs)
    }

    /// 给定字符偏移，算出落在第几页
    static func pageIndex(forOffset offset: Int, in pages: [Page]) -> Int {
        guard !pages.isEmpty else { return 0 }
        // pages 的 offset 是递增的，二分找最后一个 <= offset 的
        var low = 0, high = pages.count - 1, result = 0
        while low <= high {
            let mid = (low + high) / 2
            if pages[mid].offset <= offset {
                result = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return result
    }
}
