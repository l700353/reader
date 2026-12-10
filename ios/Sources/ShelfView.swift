import SwiftUI

/// 原生书架
struct ShelfView: View {

    @State private var books: [BookMeta] = []
    @State private var search = ""
    @State private var importing = false
    @State private var importingText = ""
    @State private var showImporter = false
    @State private var pendingDelete: BookMeta?
    @State private var openBook: BookMeta?
    @State private var errorText: String?
    @State private var showCleanRules = false
    @ObservedObject private var external = ExternalFile.shared

    var body: some View {
        List {
            ForEach(filtered) { book in
                Button {
                    openBook = book
                } label: {
                    BookRow(book: book)
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
                .listRowSeparator(.visible)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        pendingDelete = book
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }
        }
        .listStyle(.plain)
        .searchable(text: $search, prompt: "搜索书名")
        .navigationTitle("书架")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showImporter = true
                    } label: {
                        Label("添加本地", systemImage: "plus")
                    }
                    Button {
                        showCleanRules = true
                    } label: {
                        Label("替换净化", systemImage: "wand.and.stars")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .semibold))
                }
            }
        }
        .overlay {
            if books.isEmpty && !importing {
                VStack(spacing: 12) {
                    Image(systemName: "books.vertical")
                        .font(.system(size: 46, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text("书架是空的")
                        .font(.headline)
                    Text("点右上角 ⋯ → 添加本地")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .overlay {
            if importing {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(importingText)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: 260)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .sheet(isPresented: $showImporter) {
            DocumentPicker(
                onPick: { urls in
                    showImporter = false
                    handleImport(.success(urls))
                },
                onCancel: {
                    showImporter = false
                }
            )
        }
        .fullScreenCover(item: $openBook) { book in
            NativeReaderView(book: book) {
                openBook = nil
                reload()
            }
        }
        .sheet(isPresented: $showCleanRules) {
            CleanRulesView()
        }
        .confirmationDialog("确定删除？",
                            isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } }),
                            presenting: pendingDelete) { book in
            Button("删除《\(book.title)》", role: .destructive) {
                BookStore.shared.remove(id: book.id)
                pendingDelete = nil
                reload()
            }
            Button("取消", role: .cancel) { pendingDelete = nil }
        }
        .alert("出错了", isPresented: Binding(get: { errorText != nil },
                                            set: { if !$0 { errorText = nil } })) {
            Button("好", role: .cancel) { errorText = nil }
        } message: {
            Text(errorText ?? "")
        }
        .onAppear {
            reload()
            consumeExternalFile()
        }
        .onChange(of: external.pending) { _, _ in
            consumeExternalFile()
        }
    }

    private var filtered: [BookMeta] {
        let q = search.trimmingCharacters(in: .whitespaces)
        let list = q.isEmpty ? books : books.filter { $0.title.localizedCaseInsensitiveContains(q) }
        return list.sorted { $0.lastRead > $1.lastRead }
    }

    /// 处理外部传进来的文件（从「文件」App 用「阅读」打开）
    private func consumeExternalFile() {
        guard let url = external.take() else { return }
        handleImport(.success([url]))
    }

    private func reload() {
        books = BookStore.shared.books()
    }

    // MARK: 导入

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else { return }
            importing = true
            importingText = "正在导入…"

            // 23MB 的 TXT 光分章就要十几秒，必须离开主线程，否则界面会假死
            Task.detached(priority: .userInitiated) {
                var errors: [String] = []

                let existingTitles = Set(BookStore.shared.books().map { $0.title })
                var seenTitles = existingTitles

                for (i, url) in urls.enumerated() {
                    // ① 用户可能选中文件夹（.item 允许），直接跳过
                    guard !url.hasDirectoryPath else { continue }

                    let name = url.deletingPathExtension().lastPathComponent

                    // ② 同名的书不再重复导入
                    if seenTitles.contains(name) {
                        errors.append("《\(name)》已经在书架里了")
                        continue
                    }

                    await MainActor.run {
                        importingText = urls.count > 1
                            ? "正在导入 \(i + 1)/\(urls.count)\n《\(name)》"
                            : "正在导入《\(name)》"
                    }

                    let ok = url.startAccessingSecurityScopedResource()
                    defer { if ok { url.stopAccessingSecurityScopedResource() } }

                    do {
                        // ③ iCloud 里的文件可能还没下载到本地，先确认可读
                        if !FileManager.default.isReadableFile(atPath: url.path) {
                            errors.append("《\(name)》还在 iCloud 里，先在「文件」App 里打开一次让它下载")
                            continue
                        }
                        let data = try Data(contentsOf: url)

                        await MainActor.run {
                            importingText = "正在解析《\(name)》\n\(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))"
                        }

                        let text = TextParser.decode(data)
                        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                            errors.append("《\(name)》里没有文字（可能是编码不支持）")
                            continue
                        }

                        let chapters = TextParser.splitChapters(text)
                        guard !chapters.isEmpty else {
                            errors.append("《\(name)》分不出章节")
                            continue
                        }

                        await MainActor.run {
                            importingText = "正在写入《\(name)》\n\(chapters.count) 章"
                        }

                        _ = BookStore.shared.importBook(title: name, chapters: chapters)
                        seenTitles.insert(name)
                    } catch {
                        errors.append("《\(name)》读取失败：\(error.localizedDescription)")
                    }
                }

                let message = errors.isEmpty ? nil : errors.joined(separator: "\n\n")
                await MainActor.run {
                    importing = false
                    importingText = ""
                    if let message { errorText = message }
                    reload()
                }
            }

        case .failure(let error):
            errorText = error.localizedDescription
        }
    }
}

// MARK: - 列表项

struct BookRow: View {

    let book: BookMeta

    var body: some View {
        HStack(alignment: .top, spacing: 15) {
            // 封面
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 9)
                    .fill(book.coverColor)

                Text(verticalText)
                    .font(.system(size: coverFontSize, weight: .bold))
                    .foregroundStyle(book.coverTextColor)
                    .multilineTextAlignment(.center)
                    .lineSpacing(-1)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 8)
            }
            .frame(width: 78)
            .frame(maxHeight: .infinity)

            // 信息
            VStack(alignment: .leading, spacing: 0) {
                Text(book.title)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(book.statusText)
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
                    .padding(.top, 10)

                Text(book.newestChapterText)
                    .font(.system(size: 13.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .padding(.top, 10)

                Spacer(minLength: 0)
            }
            .padding(.top, 2)
        }
        .frame(minHeight: 108, alignment: .top)
        .contentShape(Rectangle())
    }

    /// 中文逐字换行 = 竖排
    private var verticalText: String {
        book.title.map { String($0) }.joined(separator: "\n")
    }

    private var coverFontSize: CGFloat {
        switch book.title.count {
        case ...2: return 24
        case 3: return 21
        case 4: return 18
        case 5: return 15.5
        case 6: return 13
        case 7: return 11.5
        default: return 10.5
        }
    }
}
