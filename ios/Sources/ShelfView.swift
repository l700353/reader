import SwiftUI

/// 原生书架
struct ShelfView: View {

    @State private var books: [BookMeta] = []
    @State private var search = ""
    @State private var importing = false
    @State private var showImporter = false
    @State private var pendingDelete: BookMeta?
    @State private var openBook: BookMeta?
    @State private var errorText: String?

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
                ProgressView("正在导入…")
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.plainText, .text],
                      allowsMultipleSelection: true) { result in
            handleImport(result)
        }
        .fullScreenCover(item: $openBook) { book in
            NativeReaderView(book: book) {
                openBook = nil
                reload()
            }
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
        .onAppear(perform: reload)
    }

    private var filtered: [BookMeta] {
        let q = search.trimmingCharacters(in: .whitespaces)
        let list = q.isEmpty ? books : books.filter { $0.title.localizedCaseInsensitiveContains(q) }
        return list.sorted { $0.lastRead > $1.lastRead }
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
            Task {
                for url in urls {
                    let ok = url.startAccessingSecurityScopedResource()
                    defer { if ok { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let data = try Data(contentsOf: url)
                        let text = TextParser.decode(data)
                        let chapters = TextParser.splitChapters(text)
                        guard !chapters.isEmpty else { continue }
                        let title = url.deletingPathExtension().lastPathComponent
                        BookStore.shared.importBook(title: title, chapters: chapters)
                    } catch {
                        errorText = "读取《\(url.lastPathComponent)》失败：\(error.localizedDescription)"
                    }
                }
                await MainActor.run {
                    importing = false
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
