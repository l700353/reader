import SwiftUI
import UIKit

/// 原生阅读页
struct NativeReaderView: View {

    let book: BookMeta
    let onClose: () -> Void

    @State private var chapters: [Chapter] = []
    @State private var chapterIndex = 0
    @State private var pages: [Paginator.Page] = []
    @State private var pageIndex = 0
    @State private var showBars = true
    @State private var showTOC = false
    @State private var showSettings = false
    @State private var loading = true
    @State private var lastSize: CGSize = .zero
    @State private var scrollID: Int?

    @ObservedObject private var settings = ReaderSettings.shared

    private var chapter: Chapter? {
        chapters.indices.contains(chapterIndex) ? chapters[chapterIndex] : nil
    }

    var body: some View {
        GeometryReader { geo in
            readerBody(size: geo.size)
        }
        .sheet(isPresented: $showTOC) {
            TOCSheet(chapters: chapters,
                     current: chapterIndex,
                     theme: settings.theme) { idx in
                showTOC = false
                // 等 sheet 关闭动画走完再重排，否则会感觉"点了没反应"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
                    goChapter(idx)
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsSheet()
                .presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder
    private func readerBody(size: CGSize) -> some View {
        // 用 overlay 而不是 ZStack：
        // ZStack 的高度由最大子视图决定，条件视图会让它收缩成半屏，
        // 表现就是「顶栏跑到屏幕中间」「正文只占上半部分」。
        pageContent(size: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(settings.theme.background)
            .overlay { headerFooterLayer }
            .overlay { tapLayer }
            .overlay {
                if showBars {
                    barsLayer
                }
            }
            .animation(.easeOut(duration: 0.2), value: showBars)
        .onChange(of: size) { _, newSize in
            guard newSize != lastSize, newSize.width > 0 else { return }
            lastSize = newSize
            if !loading {
                repaginate(size: contentSize(in: newSize), keepOffset: currentOffset)
            }
        }
        .onAppear {
            lastSize = size
            load(size: contentSize(in: size))
        }
    }

    @ViewBuilder
    private func pageContent(size: CGSize) -> some View {
        if loading {
            ProgressView()
        } else if pages.isEmpty {
            Text("这一章没有正文")
                .foregroundStyle(settings.theme.secondary)
        } else {
            // 不用 TabView(.page)：它在翻页过渡期会给页面加透明度，
            // 导致正文看起来「看不清」。换成 iOS 17 的分页滚动，没有这个副作用。
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(pages.indices, id: \.self) { i in
                        PageTextView(text: pages[i].text, settings: settings)
                            .padding(.horizontal, settings.padding)
                            .padding(.vertical, verticalPadding(in: size))
                            .frame(width: size.width, height: size.height, alignment: .topLeading)
                            .id(i)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $scrollID)
            .scrollIndicators(.hidden)
            .background(Color.clear)
            .opacity(1)
            .ignoresSafeArea()
            .onChange(of: scrollID) { _, newValue in
                guard let v = newValue, v != pageIndex else { return }
                pageIndex = v
                saveProgress()
            }
        }
    }

    /// 页眉页脚：顶部章节名 + 书名，底部页码 + 百分比
    @ViewBuilder
    private var headerFooterLayer: some View {
        VStack(spacing: 0) {
            if settings.headerOn {
                HStack(spacing: 6) {
                    Text(chapter?.title ?? "")
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(book.title)
                        .lineLimit(1)
                }
                .font(.system(size: 11.5))
                .foregroundStyle(settings.theme.secondary)
                .padding(.horizontal, settings.padding)
                .padding(.top, 6)
            }

            Spacer(minLength: 0)

            if settings.footerOn {
                HStack(spacing: 6) {
                    Text("\(pageIndex + 1) / \(max(1, pages.count))")
                        .monospacedDigit()
                    Spacer(minLength: 8)
                    Text("\(percent) %")
                        .monospacedDigit()
                }
                .font(.system(size: 11.5))
                .foregroundStyle(settings.theme.secondary)
                .padding(.horizontal, settings.padding)
                .padding(.bottom, 6)
            }
        }
        .allowsHitTesting(false)
    }

    private var percent: Int {
        guard !chapters.isEmpty else { return 0 }
        let inChapter = pages.isEmpty ? 0 : Double(pageIndex) / Double(max(1, pages.count))
        return Int((Double(chapterIndex) + inChapter) / Double(chapters.count) * 100)
    }

    private var tapLayer: some View {
        HStack(spacing: 0) {
            tapZone { turnPage(-1) }
            tapZone { showBars.toggle() }
            tapZone { turnPage(1) }
        }
        .ignoresSafeArea()
    }

    private func tapZone(_ action: @escaping () -> Void) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
    }

    private var barsLayer: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            bottomBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transition(.opacity)
    }

    // MARK: 布局

    private func verticalPadding(in size: CGSize) -> CGFloat {
        size.height * 0.055
    }

    private func contentSize(in size: CGSize) -> CGSize {
        let v = verticalPadding(in: size)
        // 页眉页脚各占一行，分页时要扣掉，否则正文会被压住
        let headerH: CGFloat = settings.headerOn ? 24 : 0
        let footerH: CGFloat = settings.footerOn ? 24 : 0
        return CGSize(width: max(80, size.width - settings.padding * 2),
                      height: max(80, size.height - v * 2 - headerH - footerH))
    }

    private var currentOffset: Int {
        pages.indices.contains(pageIndex) ? pages[pageIndex].offset : 0
    }

    // MARK: 顶栏

    private var topBar: some View {
        HStack {
            Button {
                saveProgress()
                onClose()
            } label: {
                HStack(spacing: 2) {
                    Image(systemName: "chevron.left")
                    Text("书架")
                }
                .font(.system(size: 16))
            }
            Spacer()
            Text(book.title)
                .font(.system(size: 15, weight: .medium))
                .lineLimit(1)
            Spacer()
            Color.clear.frame(width: 56)
        }
        .foregroundStyle(settings.theme.foreground)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(settings.theme.background.opacity(0.97))
    }

    // MARK: 底栏

    private var bottomBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Button("上一章") { goChapter(chapterIndex - 1) }
                    .font(.system(size: 15))

                Slider(
                    value: Binding(
                        get: { Double(pageIndex) },
                        set: {
                            pageIndex = Int($0.rounded())
                            syncScroll()
                        }
                    ),
                    in: 0...Double(max(1, pages.count - 1)),
                    step: 1
                )
                .tint(Color(red: 0.85, green: 0.33, blue: 0.31))

                Button("下一章") { goChapter(chapterIndex + 1) }
                    .font(.system(size: 15))
            }
            .padding(.horizontal, 8)

            HStack {
                Button { showTOC = true } label: {
                    VStack(spacing: 5) {
                        Image(systemName: "list.bullet").font(.system(size: 19))
                        Text("目录").font(.system(size: 13))
                    }
                    .frame(maxWidth: .infinity)
                }
                Button { showSettings = true } label: {
                    VStack(spacing: 5) {
                        Text("Aa").font(.system(size: 19, weight: .medium, design: .serif))
                        Text("界面").font(.system(size: 13))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .foregroundStyle(settings.theme.foreground)
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(settings.theme.background.opacity(0.97))
    }

    // MARK: 数据

    private func load(size: CGSize) {
        chapters = BookStore.shared.chapters(of: book.id)
        guard !chapters.isEmpty else {
            loading = false
            return
        }
        chapterIndex = min(max(0, book.chapter), chapters.count - 1)
        repaginate(size: size, keepOffset: book.offset)
        loading = false
    }

    private func syncScroll() {
        if scrollID != pageIndex {
            scrollID = pageIndex
        }
    }

    private func repaginate(size: CGSize, keepOffset: Int) {
        guard let ch = chapter else { pages = []; return }

        // 先把替换净化跑一遍，再分页
        let cleaned = CleanRules.shared.apply(ch.content, kind: .content, bookTitle: book.title)

        let font = settings.font.uiFont(size: settings.fontSize)
        pages = Paginator.paginate(
            text: cleaned,
            size: size,
            font: font,
            lineSpacing: CGFloat(settings.lineHeight / 10),
            paragraphSpacing: CGFloat(settings.paraSpacing / 10) * font.pointSize,
            firstLineIndent: CGFloat(settings.indent) * font.pointSize,
            letterSpacing: CGFloat(settings.letterSpacing / 10),
            alignment: settings.align.nsAlignment
        )
        pageIndex = min(Paginator.pageIndex(forOffset: keepOffset, in: pages),
                        max(0, pages.count - 1))
        syncScroll()
    }

    private func turnPage(_ delta: Int) {
        let next = pageIndex + delta
        if next < 0 {
            goChapter(chapterIndex - 1, toLastPage: true)
        } else if next >= pages.count {
            goChapter(chapterIndex + 1)
        } else {
            pageIndex = next
            syncScroll()
        }
    }

    private func goChapter(_ idx: Int, toLastPage: Bool = false) {
        guard chapters.indices.contains(idx) else { return }
        chapterIndex = idx
        repaginate(size: lastSize == .zero ? CGSize(width: 350, height: 700) : contentSize(in: lastSize),
                   keepOffset: 0)
        if toLastPage { pageIndex = max(0, pages.count - 1) }
        syncScroll()
        saveProgress()
    }

    private func saveProgress() {
        guard !pages.isEmpty else { return }
        let offset = currentOffset
        let inChapter = pages.count > 1 ? Double(pageIndex) / Double(pages.count) : 0
        let percent = Int((Double(chapterIndex) + inChapter) / Double(max(1, chapters.count)) * 100)
        BookStore.shared.updateProgress(id: book.id,
                                        chapter: chapterIndex,
                                        offset: offset,
                                        percent: min(99, percent))
    }
}

// MARK: - 单页（UITextView 渲染，排版和分页引擎一致）

struct PageTextView: UIViewRepresentable {

    let text: String
    let settings: ReaderSettings

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        label.backgroundColor = .clear
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .vertical)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) {
        label.attributedText = attributed()
        label.backgroundColor = .clear
        label.textColor = settings.theme.uiForeground
    }

    private func attributed() -> NSAttributedString {
        let font = settings.font.uiFont(size: settings.fontSize)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = settings.lineHeight / 10
        style.paragraphSpacing = (settings.paraSpacing / 10) * font.pointSize
        style.firstLineHeadIndent = CGFloat(settings.indent) * font.pointSize
        style.alignment = settings.align.nsAlignment
        style.lineBreakMode = .byWordWrapping

        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .paragraphStyle: style,
            .foregroundColor: settings.theme.uiForeground
        ]
        if settings.letterSpacing != 0 {
            attrs[.kern] = settings.letterSpacing / 10
        }
        return NSAttributedString(string: text, attributes: attrs)
    }
}

// MARK: - 目录

struct TOCSheet: View {

    let chapters: [Chapter]
    let current: Int
    let theme: ReaderSettings.Theme
    let onPick: (Int) -> Void

    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    private var filtered: [(Int, Chapter)] {
        chapters.enumerated()
            .filter { query.isEmpty || $0.element.title.localizedCaseInsensitiveContains(query) }
            .map { ($0.offset, $0.element) }
    }

    var body: some View {
        NavigationStack {
            List(filtered, id: \.0) { item in
                let (idx, ch) = item
                Button {
                    onPick(idx)
                } label: {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(ch.title.isEmpty ? "第 \(idx + 1) 章" : ch.title)
                                .font(.system(size: 17))
                                .foregroundStyle(idx == current
                                                 ? Color(red: 0.75, green: 0.22, blue: 0.17)
                                                 : .primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Text(ch.wordText)
                                .font(.system(size: 13.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if idx == current {
                            Image(systemName: "checkmark")
                                .foregroundStyle(Color(red: 0.84, green: 0.47, blue: 0.24))
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .searchable(text: $query, prompt: "搜索章节标题")
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
