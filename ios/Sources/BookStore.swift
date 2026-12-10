import Foundation
import SQLite3

/// 书库存储层：原生 SQLite。
///
/// 为什么换掉 IndexedDB：网页存储按 origin 分区，origin 里带端口；
/// 本地服务器端口一旦变化，数据就「看不见」了。SQLite 文件跟着 App 走，
/// 跟网页 origin 无关，卸载 App 之前不会丢。
final class BookStore {

    static let shared = BookStore()

    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "com.reader.bookstore")

    private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private init() {
        open()
    }

    // MARK: 打开 / 建表

    func open() {
        queue.sync {
            guard db == nil else { return }
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let url = dir.appendingPathComponent("library.sqlite")
            if sqlite3_open(url.path, &db) != SQLITE_OK {
                db = nil
                return
            }
            exec("PRAGMA journal_mode=WAL;")
            exec("PRAGMA synchronous=NORMAL;")
            exec("""
            CREATE TABLE IF NOT EXISTS books(
              id TEXT PRIMARY KEY,
              title TEXT NOT NULL,
              chapter INTEGER DEFAULT 0,
              offset INTEGER DEFAULT 0,
              percent INTEGER DEFAULT 0,
              last_read REAL DEFAULT 0,
              marks TEXT DEFAULT '[]',
              chapter_count INTEGER DEFAULT 0,
              last_chapter_title TEXT DEFAULT '',
              last_chapter_of_book TEXT DEFAULT ''
            );
            """)
            exec("""
            CREATE TABLE IF NOT EXISTS chapters(
              book_id TEXT NOT NULL,
              idx INTEGER NOT NULL,
              title TEXT,
              content TEXT,
              PRIMARY KEY(book_id, idx)
            );
            """)
            exec("CREATE INDEX IF NOT EXISTS idx_chap ON chapters(book_id);")
            // 旧库升级：加列失败（已存在）时 exec 会静默忽略
            exec("ALTER TABLE books ADD COLUMN last_chapter_title TEXT DEFAULT '';")
            exec("ALTER TABLE books ADD COLUMN last_chapter_of_book TEXT DEFAULT '';")
        }
    }

    private func exec(_ sql: String) {
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    // MARK: 分发

    func handle(method: String, payload: Any?) -> Any? {
        switch method {
        case "list":   return listBooks()
        case "get":    return getBook(id: payload as? String ?? "")
        case "save":   return saveBook(payload as? [String: Any] ?? [:])
        case "delete": return deleteBook(id: payload as? String ?? "")
        case "count":  return chapterCountOfAll()
        default:       return ["error": "unknown method \(method)"]
        }
    }

    // MARK: 查询

    private func listBooks() -> [[String: Any]] {
        queue.sync {
            var out: [[String: Any]] = []
            let sql = """
            SELECT id, title, chapter, offset, percent, last_read, marks, chapter_count, last_chapter_title, last_chapter_of_book
            FROM books ORDER BY last_read DESC
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(stmt) }

            while sqlite3_step(stmt) == SQLITE_ROW {
                out.append([
                    "id": text(stmt, 0),
                    "title": text(stmt, 1),
                    "chapter": int(stmt, 2),
                    "offset": int(stmt, 3),
                    "percent": int(stmt, 4),
                    "lastRead": double(stmt, 5),
                    "marks": parseMarks(text(stmt, 6)),
                    "chapterCount": int(stmt, 7),
                    "lastChapterTitle": text(stmt, 8),
                    "lastChapterOfBook": text(stmt, 9),
                ])
            }
            return out
        }
    }

    private func chapterCountOfAll() -> [String: Int] {
        queue.sync {
            var out: [String: Int] = [:]
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT book_id, COUNT(*) FROM chapters GROUP BY book_id", -1, &stmt, nil) == SQLITE_OK else { return [:] }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                out[text(stmt, 0)] = int(stmt, 1)
            }
            return out
        }
    }

    private func getBook(id: String) -> [String: Any]? {
        guard !id.isEmpty else { return nil }
        return queue.sync {
            var meta: [String: Any]?
            var stmt: OpaquePointer?
            let sql = """
            SELECT id, title, chapter, offset, percent, last_read, marks, chapter_count, last_chapter_title, last_chapter_of_book
            FROM books WHERE id = ?
            """
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_text(stmt, 1, id, -1, SQLITE_TRANSIENT)
                if sqlite3_step(stmt) == SQLITE_ROW {
                    meta = [
                        "id": text(stmt, 0),
                        "title": text(stmt, 1),
                        "chapter": int(stmt, 2),
                        "offset": int(stmt, 3),
                        "percent": int(stmt, 4),
                        "lastRead": double(stmt, 5),
                        "marks": parseMarks(text(stmt, 6)),
                        "chapterCount": int(stmt, 7),
                        "lastChapterTitle": text(stmt, 8),
                        "lastChapterOfBook": text(stmt, 9),
                    ]
                }
            }
            sqlite3_finalize(stmt)
            guard var book = meta else { return nil }

            var chapters: [[String: Any]] = []
            var cs: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT title, content FROM chapters WHERE book_id = ? ORDER BY idx", -1, &cs, nil) == SQLITE_OK {
                sqlite3_bind_text(cs, 1, id, -1, SQLITE_TRANSIENT)
                while sqlite3_step(cs) == SQLITE_ROW {
                    chapters.append(["title": text(cs, 0), "content": text(cs, 1)])
                }
            }
            sqlite3_finalize(cs)

            book["chapters"] = chapters
            return book
        }
    }

    // MARK: 写入

    /// payload 里带 chapters 就整本写；不带就只更新元数据（存进度时走这条）
    private func saveBook(_ payload: [String: Any]) -> Any? {
        let id = payload["id"] as? String ?? ""
        guard !id.isEmpty else { return ["error": "missing id"] }

        queue.sync {
            let chapters = payload["chapters"] as? [[String: Any]]

            exec("BEGIN IMMEDIATE;")

            if let chapters {
                // 整本替换章节
                var del: OpaquePointer?
                if sqlite3_prepare_v2(db, "DELETE FROM chapters WHERE book_id = ?", -1, &del, nil) == SQLITE_OK {
                    sqlite3_bind_text(del, 1, id, -1, SQLITE_TRANSIENT)
                    sqlite3_step(del)
                }
                sqlite3_finalize(del)

                var ins: OpaquePointer?
                if sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO chapters(book_id, idx, title, content) VALUES(?,?,?,?)", -1, &ins, nil) == SQLITE_OK {
                    for (i, ch) in chapters.enumerated() {
                        sqlite3_reset(ins)
                        sqlite3_bind_text(ins, 1, id, -1, SQLITE_TRANSIENT)
                        sqlite3_bind_int(ins, 2, Int32(i))
                        sqlite3_bind_text(ins, 3, ch["title"] as? String ?? "", -1, SQLITE_TRANSIENT)
                        sqlite3_bind_text(ins, 4, ch["content"] as? String ?? "", -1, SQLITE_TRANSIENT)
                        sqlite3_step(ins)
                    }
                }
                sqlite3_finalize(ins)
            }

            // 元数据 upsert（不会覆盖掉已有进度，除非 payload 里给了）
            let marksJSON: String = {
                if let m = payload["marks"] {
                    if let data = try? JSONSerialization.data(withJSONObject: m, options: [.fragmentsAllowed]),
                       let s = String(data: data, encoding: .utf8) { return s }
                }
                return "[]"
            }()

            let sql = """
            INSERT INTO books(id, title, chapter, offset, percent, last_read, marks, chapter_count, last_chapter_title, last_chapter_of_book)
            VALUES(?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET
              title=excluded.title,
              chapter=excluded.chapter,
              offset=excluded.offset,
              percent=excluded.percent,
              last_read=excluded.last_read,
              marks=excluded.marks,
              chapter_count=excluded.chapter_count,
              last_chapter_title=excluded.last_chapter_title,
              last_chapter_of_book=excluded.last_chapter_of_book
            """
            var up: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &up, nil) == SQLITE_OK {
                sqlite3_bind_text(up, 1, id, -1, SQLITE_TRANSIENT)
                sqlite3_bind_text(up, 2, payload["title"] as? String ?? "", -1, SQLITE_TRANSIENT)
                sqlite3_bind_int(up, 3, Int32(payload["chapter"] as? Int ?? 0))
                sqlite3_bind_int(up, 4, Int32(payload["offset"] as? Int ?? 0))
                sqlite3_bind_int(up, 5, Int32(payload["percent"] as? Int ?? 0))
                sqlite3_bind_double(up, 6, (payload["lastRead"] as? Double) ?? Date().timeIntervalSince1970)
                sqlite3_bind_text(up, 7, marksJSON, -1, SQLITE_TRANSIENT)
                sqlite3_bind_int(up, 8, Int32(payload["chapterCount"] as? Int ?? (chapters?.count ?? 0)))
                sqlite3_bind_text(up, 9, payload["lastChapterTitle"] as? String ?? "", -1, SQLITE_TRANSIENT)
                sqlite3_bind_text(up, 10, payload["lastChapterOfBook"] as? String ?? "", -1, SQLITE_TRANSIENT)
                sqlite3_step(up)
            }
            sqlite3_finalize(up)

            exec("COMMIT;")
        }
        return ["ok": true]
    }

    private func deleteBook(id: String) -> Any? {
        guard !id.isEmpty else { return ["error": "missing id"] }
        queue.sync {
            exec("BEGIN IMMEDIATE;")
            for sql in ["DELETE FROM chapters WHERE book_id = ?", "DELETE FROM books WHERE id = ?"] {
                var s: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK {
                    sqlite3_bind_text(s, 1, id, -1, SQLITE_TRANSIENT)
                    sqlite3_step(s)
                }
                sqlite3_finalize(s)
            }
            exec("COMMIT;")
        }
        return ["ok": true]
    }

    // MARK: 取值小工具

    private func text(_ s: OpaquePointer?, _ i: Int32) -> String {
        guard let c = sqlite3_column_text(s, i) else { return "" }
        return String(cString: c)
    }
    private func int(_ s: OpaquePointer?, _ i: Int32) -> Int {
        Int(sqlite3_column_int(s, i))
    }
    private func double(_ s: OpaquePointer?, _ i: Int32) -> Double {
        sqlite3_column_double(s, i)
    }
    private func parseMarks(_ json: String) -> [Any] {
        guard let d = json.data(using: .utf8),
              let a = try? JSONSerialization.jsonObject(with: d) as? [Any] else { return [] }
        return a
    }

    // MARK: 强类型接口（原生 UI 用）

    /// 书架列表
    func books() -> [BookMeta] {
        open()
        return listBooks().compactMap { d in
            guard let id = d["id"] as? String, !id.isEmpty else { return nil }
            return BookMeta(
                id: id,
                title: d["title"] as? String ?? "未命名",
                chapter: d["chapter"] as? Int ?? 0,
                offset: d["offset"] as? Int ?? 0,
                percent: d["percent"] as? Int ?? 0,
                lastRead: d["lastRead"] as? Double ?? 0,
                chapterCount: d["chapterCount"] as? Int ?? 0,
                lastChapterTitle: d["lastChapterTitle"] as? String ?? "",
                lastChapterOfBook: d["lastChapterOfBook"] as? String ?? ""
            )
        }
    }

    /// 某本书的全部章节
    func chapters(of id: String) -> [Chapter] {
        open()
        guard let d = getBook(id: id),
              let raw = d["chapters"] as? [[String: Any]] else { return [] }
        return raw.map {
            Chapter(title: $0["title"] as? String ?? "",
                    content: $0["content"] as? String ?? "")
        }
    }

    /// 导入一本新书
    @discardableResult
    func importBook(title: String, chapters: [Chapter]) -> String {
        open()
        let id = "b" + String(Int(Date().timeIntervalSince1970 * 1000), radix: 36)
            + String(UUID().uuidString.prefix(4))
        saveBook([
            "id": id,
            "title": title,
            "chapters": chapters.map { ["title": $0.title, "content": $0.content] },
            "chapter": 0,
            "offset": 0,
            "percent": 0,
            "lastRead": 0,
            "marks": [],
            "chapterCount": chapters.count,
            "lastChapterTitle": "",
            "lastChapterOfBook": chapters.last?.title ?? ""
        ])
        return id
    }

    /// 删除一本书（对外接口）
    func remove(id: String) {
        open()
        _ = deleteBook(id: id)
    }

    /// 只更新阅读进度
    func updateProgress(id: String, chapter: Int, offset: Int, percent: Int) {
        open()
        guard let book = books().first(where: { $0.id == id }) else { return }
        saveBook([
            "id": book.id,
            "title": book.title,
            "chapter": chapter,
            "offset": offset,
            "percent": percent,
            "lastRead": Date().timeIntervalSince1970,
            "marks": [],
            "chapterCount": book.chapterCount,
            "lastChapterTitle": book.lastChapterTitle,
            "lastChapterOfBook": book.lastChapterOfBook
        ])
    }

}
