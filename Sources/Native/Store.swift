import Foundation
import CryptoKit
import SQLite3

/// SQLite 落盘。单表 items + 收藏夹两表，LIKE 检索；图片 PNG / 富文本 RTF 落 blobs/。
///
/// 去重：同内容再复制 = 旧条目顶到最上（created_at 刷新），不产生第二行。
/// 留存：非置顶、不在收藏夹的条目超过 `maxItems` 或超过 `retentionDays` 时淘汰，blob 一起删。
final class ClipStore {
    enum StoreError: Error, CustomStringConvertible {
        case open(String), sql(String), missing(String), noItem(Int64)
        var description: String {
            switch self {
            case .open(let m): return "打不开数据库：\(m)"
            case .sql(let m):  return "SQL 失败：\(m)"
            case .missing(let m): return "还没有剪贴板库：\(m)"
            case .noItem(let id): return "条目 \(id) 不存在"
            }
        }
        /// SQLITE_BUSY / SQLITE_LOCKED after the busy timeout: another process (the app) holds the write lock.
        var isBusy: Bool {
            if case .sql(let m) = self { return m.contains("database is locked") || m.contains("database table is locked") }
            return false
        }
    }

    struct Filter: Equatable {
        var text = ""
        var kind: ClipItem.Kind? = nil
        var appBundle: String? = nil
        var collection: Int64? = nil
        var pinnedOnly = false
    }

    struct AppCount: Identifiable, Hashable {
        var id: String { bundle }
        let bundle: String
        let name: String
        let count: Int
    }

    let home: URL
    let blobDir: URL
    /// Opened with `readOnly: true`: never creates, migrates or writes (used by `clip` read commands).
    let readOnly: Bool
    var maxItems = RecordingLimits.defaultMaxItems
    /// 0 = 不按时长淘汰
    var retentionDays = 0
    private var db: OpaquePointer?
    /// 只读打开、还没被这一版 Clip 迁移过的库没有 image_text 表。
    private lazy var hasImageText = ((try? scalarInt("SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'image_text'", [])) ?? 0) > 0

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private static let columns = "id, kind, text, blob, rtf, hash, app_name, app_bundle, created_at, pinned, bytes, width, height, title, extra"

    static func defaultHome() -> URL {
        if let env = ProcessInfo.processInfo.environment["CLIPBOOK_HOME"], !env.isEmpty {
            return URL(fileURLWithPath: env)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Clipbook", isDirectory: true)
    }

    static func databaseURL(home: URL) -> URL { home.appendingPathComponent("clipbook.sqlite3") }

    /// `readOnly: true` opens an existing library for reading only: no directory or database is created,
    /// no migration runs, and SQLite refuses writes. A missing library throws `.missing`.
    init(home: URL, readOnly: Bool = false) throws {
        self.home = home
        self.blobDir = home.appendingPathComponent("blobs", isDirectory: true)
        self.readOnly = readOnly
        let path = Self.databaseURL(home: home).path
        if readOnly {
            guard FileManager.default.fileExists(atPath: path) else { throw StoreError.missing(path) }
            guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
                throw StoreError.open(String(cString: sqlite3_errmsg(db)))
            }
            // The app and `clip` may use the library at the same time; wait briefly instead of failing.
            sqlite3_busy_timeout(db, 3000)
            return
        }
        try FileManager.default.createDirectory(at: blobDir, withIntermediateDirectories: true)
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            throw StoreError.open(String(cString: sqlite3_errmsg(db)))
        }
        sqlite3_busy_timeout(db, 3000)
        try exec("PRAGMA journal_mode=WAL")
        try exec("PRAGMA foreign_keys=ON")
        try migrate()
    }

    deinit { sqlite3_close(db) }

    private func migrate() throws {
        try exec("""
        CREATE TABLE IF NOT EXISTS items(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          kind TEXT NOT NULL,
          text TEXT NOT NULL DEFAULT '',
          blob TEXT,
          rtf TEXT,
          hash TEXT NOT NULL UNIQUE,
          app_name TEXT NOT NULL DEFAULT '',
          app_bundle TEXT NOT NULL DEFAULT '',
          created_at REAL NOT NULL,
          pinned INTEGER NOT NULL DEFAULT 0,
          bytes INTEGER NOT NULL DEFAULT 0,
          width INTEGER NOT NULL DEFAULT 0,
          height INTEGER NOT NULL DEFAULT 0,
          title TEXT NOT NULL DEFAULT '',
          extra TEXT NOT NULL DEFAULT ''
        )
        """)
        // v1（2026-09-05 上午的面板版）没有 rtf/title/extra 三列：有旧库就补列
        let cols = try columnNames("items")
        for (c, ddl) in [("rtf", "rtf TEXT"), ("title", "title TEXT NOT NULL DEFAULT ''"), ("extra", "extra TEXT NOT NULL DEFAULT ''")]
        where !cols.contains(c) {
            try exec("ALTER TABLE items ADD COLUMN \(ddl)")
        }
        try exec("CREATE INDEX IF NOT EXISTS idx_items_order ON items(pinned DESC, created_at DESC)")
        try exec("CREATE INDEX IF NOT EXISTS idx_items_kind ON items(kind)")
        try exec("CREATE INDEX IF NOT EXISTS idx_items_app ON items(app_bundle)")
        try exec("""
        CREATE TABLE IF NOT EXISTS collections(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          color TEXT NOT NULL DEFAULT '#2563eb',
          icon TEXT NOT NULL DEFAULT 'folder',
          sort_order INTEGER NOT NULL DEFAULT 0
        )
        """)
        try exec("""
        CREATE TABLE IF NOT EXISTS item_collections(
          item_id INTEGER NOT NULL REFERENCES items(id) ON DELETE CASCADE,
          collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
          PRIMARY KEY(item_id, collection_id)
        )
        """)
        try exec("CREATE TABLE IF NOT EXISTS image_text(hash TEXT PRIMARY KEY, text TEXT NOT NULL, at REAL NOT NULL)")
        try exec("CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT NOT NULL)")
        // 删了能撤（本人 2026-11-27 定：⌫ 直接删、能撤，像访达的废纸篓）：删掉的整行先挪到这里，图片与 RTF 文件留着；
        // 撤销就挪回原 id。下次启动 Clip 时清空（见 purgeTrash），那时才真删文件。
        try exec("""
        CREATE TABLE IF NOT EXISTS trash(
          id INTEGER PRIMARY KEY,
          kind TEXT NOT NULL, text TEXT NOT NULL DEFAULT '', blob TEXT, rtf TEXT, hash TEXT NOT NULL,
          app_name TEXT NOT NULL DEFAULT '', app_bundle TEXT NOT NULL DEFAULT '', created_at REAL NOT NULL,
          pinned INTEGER NOT NULL DEFAULT 0, bytes INTEGER NOT NULL DEFAULT 0, width INTEGER NOT NULL DEFAULT 0,
          height INTEGER NOT NULL DEFAULT 0, title TEXT NOT NULL DEFAULT '', extra TEXT NOT NULL DEFAULT '',
          collections TEXT NOT NULL DEFAULT '', deleted_at REAL NOT NULL
        )
        """)
    }

    private func columnNames(_ table: String) throws -> [String] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table))", -1, &stmt, nil) == SQLITE_OK else { throw err() }
        var out: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW { out.append(String(cString: sqlite3_column_text(stmt, 1))) }
        return out
    }

    // MARK: - meta

    func meta(_ key: String) throws -> String? {
        try scalarText("SELECT value FROM meta WHERE key = ?", [key])
    }

    func setMeta(_ key: String, _ value: String) throws {
        try run("INSERT INTO meta(key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", [key, value])
    }

    /// Which of these meta keys exist, in one query.
    func existingMetaKeys(_ keys: [String]) throws -> Set<String> {
        guard !keys.isEmpty else { return [] }
        let marks = Array(repeating: "?", count: keys.count).joined(separator: ",")
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT key FROM meta WHERE key IN (\(marks))", -1, &stmt, nil) == SQLITE_OK else { throw err() }
        try bind(stmt, keys)
        var out = Set<String>()
        var rc = sqlite3_step(stmt)
        while rc == SQLITE_ROW { out.insert(String(cString: sqlite3_column_text(stmt, 0))); rc = sqlite3_step(stmt) }
        guard rc == SQLITE_DONE else { throw err() }
        return out
    }

    /// Number of meta keys starting with `prefix` (iCloud archive markers per scope).
    func metaCount(prefix: String) throws -> Int {
        try scalarInt("SELECT COUNT(*) FROM meta WHERE substr(key, 1, ?) = ?", [prefix.count, prefix])
    }

    // MARK: - 写

    /// 入库。返回落库后的条目（去重命中时是被顶上来的旧条目）。`now` 早于保留时长、或排在条数上限之外的，
    /// 默认入库后随即淘汰，返回的是淘汰前的样子；要先置顶或写标记的用 `trim: false`，整批写完再 `trim()`。
    @discardableResult
    func ingest(_ c: Capture, at now: Date = Date(), trim: Bool = true) throws -> ClipItem {
        let hash = Self.hash(of: c)
        if let existing = try first("SELECT \(Self.columns) FROM items WHERE hash = ?", [hash]) {
            try run("UPDATE items SET created_at = ?, app_name = ?, app_bundle = ? WHERE id = ?",
                    [max(now.timeIntervalSince1970, existing.createdAt.timeIntervalSince1970), c.appName, c.appBundle, existing.id])
            // 同一段文字换了格式再复制：贴出来要是最近这次的样式。更早的（导入场景）不覆盖。
            if existing.kind == .richText, let rtf = c.rtf, now >= existing.createdAt {
                let name = existing.rtf ?? "\(hash.prefix(24)).rtf"
                try rtf.write(to: blobDir.appendingPathComponent(name), options: .atomic)
                if existing.rtf == nil { try run("UPDATE items SET rtf = ? WHERE id = ?", [name, existing.id]) }
            }
            return try item(id: existing.id)!
        }
        var blobName: String?
        var rtfName: String?
        var bytes = c.text.utf8.count
        if c.kind == .image, let png = c.imagePNG {
            blobName = "\(hash.prefix(24)).png"
            try png.write(to: blobDir.appendingPathComponent(blobName!), options: .atomic)
            bytes = png.count
        }
        if c.kind == .richText, let rtf = c.rtf {
            rtfName = "\(hash.prefix(24)).rtf"
            try rtf.write(to: blobDir.appendingPathComponent(rtfName!), options: .atomic)
        }
        try run("""
        INSERT INTO items(kind, text, blob, rtf, hash, app_name, app_bundle, created_at, pinned, bytes, width, height, title, extra)
        VALUES(?,?,?,?,?,?,?,?,0,?,?,?,?,?)
        """, [c.kind.rawValue, c.text, blobName as Any, rtfName as Any, hash, c.appName, c.appBundle,
              now.timeIntervalSince1970, bytes, c.width, c.height, c.title, c.extra])
        let added = try item(id: sqlite3_last_insert_rowid(db))!
        if trim { try self.trim() }
        return added
    }

    /// 编辑正文后保存（覆盖原条目）。文本家族按新内容重新识别类型；富文本保存后降为纯文本（RTF 删掉）。
    /// 新内容与另一条重复 → 删掉另一条（库里不留两份一样的），它的置顶、收藏夹并过来，本条没有标题的沿用它的。
    @discardableResult
    func updateText(_ id: Int64, text: String) throws -> ClipItem {
        let oldRTF = try writeTransaction { try replaceText(id, text: text) }
        removeBlob(oldRTF)
        return try item(id: id)!
    }

    /// `updateText` 写库的部分，在事务里调用。返回原来的 RTF 文件名：本条不再引用、事务提交之后才能删。
    private func replaceText(_ id: Int64, text: String) throws -> String? {
        guard let old = try item(id: id) else { throw StoreError.noItem(id) }
        let newKind: ClipItem.Kind = old.kind.isTextFamily || old.kind == .richText ? Classifier.kind(of: text) : old.kind
        let hash = Self.hash(of: Capture(kind: newKind, text: text, appName: "", appBundle: ""))
        let dup = try first("SELECT \(Self.columns) FROM items WHERE hash = ? AND id != ?", [hash, id])
        if let dup { try absorb(dup, into: id) }
        // extra 是原网址的页面标题，正文变了就不再对得上。
        let extra = text == old.text ? old.extra : dup?.extra ?? ""
        try run("UPDATE items SET kind = ?, text = ?, rtf = NULL, hash = ?, bytes = ?, pinned = ?, title = ?, extra = ? WHERE id = ?",
                [newKind.rawValue, text, hash, text.utf8.count, (old.pinned || dup?.pinned == true) ? 1 : 0,
                 old.title.isEmpty ? dup?.title ?? "" : old.title, extra, id])
        return old.rtf
    }

    /// 内容相同的另一条并进来：收藏夹跟过来，再删掉它（置顶、标题由调用方合）。
    private func absorb(_ dup: ClipItem, into id: Int64) throws {
        try run("UPDATE OR IGNORE item_collections SET item_id = ? WHERE item_id = ?", [id, dup.id])
        try delete(dup.id)
    }

    /// 存量迁移：规则改之前被记成路径的「图片替身」（`PasteboardWatcher.standInImage`，如微信复制的图片），
    /// 文件还在的原地改成图片；id、时间、来源、置顶、标题、收藏夹不变。文件已不在的救不回来，原样留着；同一张图库里已有的并进那一条。只跑一次。
    @discardableResult
    func adoptStandInImages() throws -> Int {
        guard try meta("standin_images_adopted.v2") == nil else { return 0 }
        var adopted = 0
        for it in try query("SELECT \(Self.columns) FROM items WHERE kind = 'file'", []) {
            let paths = it.filePaths
            guard paths.count == 1,
                  let c = PasteboardWatcher.standInImage([URL(fileURLWithPath: paths[0])], appName: it.appName, appBundle: it.appBundle),
                  let png = c.imagePNG else { continue }
            let hash = Self.hash(of: c)
            if let same = try first("SELECT \(Self.columns) FROM items WHERE hash = ? AND id != ?", [hash, it.id]) {
                // 同一张图库里已经有了：与再复制一次相同——顶上那一条，不留两份；置顶和收藏夹跟过去。
                try run("UPDATE items SET created_at = ?, pinned = ? WHERE id = ?",
                        [max(same.createdAt.timeIntervalSince1970, it.createdAt.timeIntervalSince1970), (same.pinned || it.pinned) ? 1 : 0, same.id])
                try run("UPDATE OR IGNORE item_collections SET item_id = ? WHERE item_id = ?", [same.id, it.id])
                try run("DELETE FROM item_collections WHERE item_id = ?", [it.id])
                try delete(it.id)
                adopted += 1
                continue
            }
            let blob = "\(hash.prefix(24)).png"
            try png.write(to: blobDir.appendingPathComponent(blob), options: .atomic)
            try run("UPDATE items SET kind = 'image', text = ?, blob = ?, hash = ?, bytes = ?, width = ?, height = ? WHERE id = ?",
                    [c.text, blob, hash, png.count, c.width, c.height, it.id])
            adopted += 1
        }
        try setMeta("standin_images_adopted.v2", String(adopted))
        return adopted
    }

    func setTitle(_ id: Int64, _ title: String) throws {
        try run("UPDATE items SET title = ? WHERE id = ?", [title.trimmingCharacters(in: .whitespacesAndNewlines), id])
    }

    func setExtra(_ id: Int64, _ extra: String) throws {
        try run("UPDATE items SET extra = ? WHERE id = ?", [extra, id])
    }

    /// 抓到的页面标题：抓的这段时间里网址已改成别的，就不写。
    func setLinkTitle(_ id: Int64, _ title: String, url: String) throws {
        try run("UPDATE items SET extra = ? WHERE id = ? AND text = ?", [title, id, url])
    }

    func setPinned(_ id: Int64, _ pinned: Bool) throws {
        try run("UPDATE items SET pinned = ? WHERE id = ?", [pinned ? 1 : 0, id])
    }

    func delete(_ id: Int64) throws {
        guard let it = try item(id: id) else { return }
        try run("DELETE FROM items WHERE id = ?", [id])
        removeBlob(it.blob)
        removeBlob(it.rtf)
    }

    // MARK: - 删了能撤

    /// 一条在废纸篓里的记录：原来的样子（id 不变）与什么时候删的。
    struct TrashEntry { let item: ClipItem; let deletedAt: Date; let collections: [Int64] }

    /// 窗口里的删除（⌫、右键、批量条）与 `clip delete`：整行挪进废纸篓，文件留着，撤销时挪回原 id。返回真的挪走的那些 id。
    @discardableResult
    func moveToTrash(_ ids: [Int64], at now: Date = Date()) throws -> [Int64] {
        var moved: [Int64] = []
        try exec("BEGIN")
        do {
            for id in ids {
                guard try item(id: id) != nil else { continue }
                try run("""
                INSERT OR REPLACE INTO trash(id, kind, text, blob, rtf, hash, app_name, app_bundle, created_at, pinned, bytes, width, height, title, extra, collections, deleted_at)
                SELECT id, kind, text, blob, rtf, hash, app_name, app_bundle, created_at, pinned, bytes, width, height, title, extra,
                       COALESCE((SELECT group_concat(collection_id) FROM item_collections WHERE item_id = items.id), ''), ?
                FROM items WHERE id = ?
                """, [now.timeIntervalSince1970, id])
                try run("DELETE FROM items WHERE id = ?", [id])
                moved.append(id)
            }
            try exec("COMMIT")
        } catch { try? exec("ROLLBACK"); throw error }
        return moved
    }

    /// 撤销删除：挪回原 id、原位置（时间、置顶、标题、收藏夹都是原样）。删掉以后又复制了同样内容的，
    /// 与再复制一次相同——留库里那条，置顶和收藏夹并过去，返回它的 id。不在废纸篓里的 id 跳过。
    @discardableResult
    func restoreFromTrash(_ ids: [Int64]) throws -> [Int64] {
        var restored: [Int64] = []
        try exec("BEGIN")
        do {
            for entry in try trash(ids: ids) {
                let it = entry.item
                var target = it.id
                let hash = try scalarText("SELECT hash FROM trash WHERE id = ?", [it.id]) ?? ""
                if let same = try first("SELECT \(Self.columns) FROM items WHERE hash = ?", [hash]) {
                    target = same.id
                    if it.pinned { try setPinned(same.id, true) }
                } else {
                    try run("""
                    INSERT INTO items(id, kind, text, blob, rtf, hash, app_name, app_bundle, created_at, pinned, bytes, width, height, title, extra)
                    SELECT id, kind, text, blob, rtf, hash, app_name, app_bundle, created_at, pinned, bytes, width, height, title, extra FROM trash WHERE id = ?
                    """, [it.id])
                }
                for c in entry.collections {
                    try run("INSERT OR IGNORE INTO item_collections(item_id, collection_id) SELECT ?, id FROM collections WHERE id = ?", [target, c])
                }
                try run("DELETE FROM trash WHERE id = ?", [it.id])
                restored.append(target)
            }
            try exec("COMMIT")
        } catch { try? exec("ROLLBACK"); throw error }
        return restored
    }

    /// 废纸篓里的记录，新删的在前；`ids` 为空 = 全部。
    func trash(ids: [Int64] = []) throws -> [TrashEntry] {
        // 只读打开、还没被这一版 Clip 迁移过的库没有这张表：废纸篓是空的。
        guard try scalarInt("SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'trash'", []) > 0 else { return [] }
        let filter = ids.isEmpty ? "" : "WHERE id IN (\(ids.map { _ in "?" }.joined(separator: ",")))"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT \(Self.columns), deleted_at, collections FROM trash \(filter) ORDER BY deleted_at DESC, id DESC", -1, &stmt, nil) == SQLITE_OK else { throw err() }
        defer { sqlite3_finalize(stmt) }
        try bind(stmt, ids.map { $0 as Any })
        var out: [TrashEntry] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let raw = sqlite3_column_text(stmt, 16).map { String(cString: $0) } ?? ""
            out.append(TrashEntry(item: row(stmt), deletedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 15)),
                                  collections: raw.split(separator: ",").compactMap { Int64($0) }))
        }
        return out
    }

    /// 清空废纸篓（启动时：上次运行删的都不再能撤）。图片与 RTF 文件只在没有别的记录再用它时才删。返回清掉的条数。
    @discardableResult
    func purgeTrash(before cutoff: Date = .distantFuture) throws -> Int {
        let old = try trash().filter { $0.deletedAt < cutoff }
        guard !old.isEmpty else { return 0 }
        for entry in old {
            try run("DELETE FROM trash WHERE id = ?", [entry.item.id])
            removeBlob(entry.item.blob)
            removeBlob(entry.item.rtf)
        }
        try dropOrphanImageText()
        return old.count
    }

    func delete(_ ids: [Int64]) throws {
        try exec("BEGIN")
        do { for id in ids { try delete(id) }; try dropOrphanImageText(); try exec("COMMIT") } catch { try? exec("ROLLBACK"); throw error }
    }

    /// 清空会删掉的条数（不含置顶与收藏夹里的）
    func clearableCount() throws -> Int {
        try scalarInt("SELECT COUNT(*) FROM items WHERE pinned = 0 AND id NOT IN (SELECT item_id FROM item_collections)", [])
    }

    /// 清空：保留置顶和收藏夹里的
    func clear(keepPinned: Bool = true) throws {
        let sql = keepPinned
            ? "SELECT \(Self.columns) FROM items WHERE pinned = 0 AND id NOT IN (SELECT item_id FROM item_collections)"
            : "SELECT \(Self.columns) FROM items"
        let victims = try query(sql, [])
        try delete(victims.map(\.id))
    }

    /// 多条合并成一条新文本（按传入顺序，空行分隔）
    @discardableResult
    func merge(_ ids: [Int64], appName: String = ProductIdentity.name, appBundle: String = "cyou.tianli.clipbook") throws -> ClipItem {
        let parts = try ids.compactMap { try item(id: $0) }.map(\.text)
        let joined = parts.joined(separator: "\n\n")
        return try ingest(Capture(kind: Classifier.kind(of: joined), text: joined, appName: appName, appBundle: appBundle))
    }

    /// The Undo operation must never delete a pre-existing clip or an item evicted by trimming.
    func mergeForUndo(_ ids: [Int64]) throws -> (item: ClipItem, created: Bool) {
        let parts = try ids.map { id in
            guard let item = try item(id: id) else { throw StoreError.noItem(id) }
            return item
        }
        if let refusal = ClipRules.mergeRefusal(parts) { throw StoreError.sql(refusal) }
        let joined = parts.map(\.text).joined(separator: "\n\n")
        let capture = Capture(kind: Classifier.kind(of: joined), text: joined,
                              appName: ProductIdentity.name, appBundle: "cyou.tianli.clipbook")
        return try writeTransaction {
            if let old = try existing(capture) { return (old, false) }
            return (try ingest(capture, trim: false), true)
        }
    }

    func undoMerge(_ merged: ClipItem) throws {
        try writeTransaction {
            guard try item(id: merged.id) == merged, try collectionIDs(of: merged.id).isEmpty else {
                throw StoreError.sql(String(localized: "合并结果已改动，保留该条记录。"))
            }
            try delete(merged.id)
        }
    }

    /// 撤销「转换」：正文、类型放回转换前，富文本连 RTF 一起写回。转换后又改过的不动；期间又复制了同样内容的，与保存同一条规则：并进这一条。
    /// `restoringTitle`：标题也是随转换一起改的，之后没再改过就一起放回。
    func undoTransform(_ original: ClipItem, rtf: Data?, result: ClipItem, restoringTitle: Bool = false) throws {
        try writeTransaction {
            guard let current = try item(id: original.id), current.kind == result.kind, current.text == result.text else {
                throw StoreError.sql(String(localized: "转换结果已改动，保留该条记录。"))
            }
            let capture = Capture(kind: original.kind, text: original.text, appName: "", appBundle: "")
            let hash = Self.hash(of: capture)
            let dup = try existing(capture).flatMap { $0.id == original.id ? nil : $0 }
            if let dup { try absorb(dup, into: original.id) }
            var rtfName: String?
            if original.kind == .richText, let rtf {
                rtfName = "\(hash.prefix(24)).rtf"
                try rtf.write(to: blobDir.appendingPathComponent(rtfName!), options: .atomic)
            }
            try run("UPDATE items SET kind = ?, text = ?, rtf = ?, hash = ?, bytes = ?, pinned = ?, title = ?, extra = ? WHERE id = ?",
                    [original.kind.rawValue, original.text, rtfName as Any, hash, original.text.utf8.count,
                     (current.pinned || dup?.pinned == true) ? 1 : 0,
                     restoringTitle && current.title == result.title ? original.title : current.title, original.extra, original.id])
        }
    }

    func saveDraft(_ original: ClipItem, text: String?, title: String?, automatically: Bool) throws {
        let oldRTF = try writeTransaction { () -> String? in
            var oldRTF: String?
            guard let current = try item(id: original.id) else { throw StoreError.noItem(original.id) }
            if let text {
                guard !ClipRules.isBlank(text) else {
                    throw ClipRules.ActionError.invalid("正文不能为空，草稿已保留。")
                }
                if automatically {
                    let target = Capture(kind: Classifier.kind(of: text), text: text, appName: "", appBundle: "")
                    guard current.kind == original.kind, current.text == original.text,
                          try existing(target).map({ $0.id == original.id }) ?? true else {
                        throw StoreError.sql(String(localized: "正文已变化或与已有记录重复，草稿已保留。"))
                    }
                }
                oldRTF = try replaceText(original.id, text: text)
            }
            if let title {
                if automatically && current.title != original.title {
                    throw StoreError.sql(String(localized: "标题已变化，草稿已保留。"))
                }
                try setTitle(original.id, title)
            }
            return oldRTF
        }
        removeBlob(oldRTF)
    }

    private func writeTransaction<T>(_ operation: () throws -> T) throws -> T {
        try exec("BEGIN IMMEDIATE")
        do {
            let result = try operation()
            try exec("COMMIT")
            return result
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    /// 按条数上限与保留时长淘汰（置顶、收藏夹里的不动）。
    func trim() throws {
        let protectedSQL = "pinned = 0 AND id NOT IN (SELECT item_id FROM item_collections)"
        let over = try query("SELECT \(Self.columns) FROM items WHERE \(protectedSQL) ORDER BY created_at DESC LIMIT -1 OFFSET ?", [maxItems])
        var victims = over.map(\.id)
        if retentionDays > 0 {
            let cutoff = Date().timeIntervalSince1970 - Double(retentionDays) * 86400
            let stale = try query("SELECT \(Self.columns) FROM items WHERE \(protectedSQL) AND created_at < ?", [cutoff])
            victims.append(contentsOf: stale.map(\.id))
        }
        guard !victims.isEmpty else { return }
        try delete(Array(Set(victims)))
    }

    private func removeBlob(_ name: String?) {
        guard let name else { return }
        // 同一个文件可能还被库里另一条、或废纸篓里等着撤销的那条用着（同内容同文件名）：那时不删。
        let users = (try? scalarInt("SELECT (SELECT COUNT(*) FROM items WHERE blob = ?1 OR rtf = ?1) + (SELECT COUNT(*) FROM trash WHERE blob = ?1 OR rtf = ?1)", [name])) ?? 1
        guard users == 0 else { return }
        try? FileManager.default.removeItem(at: blobDir.appendingPathComponent(name))
    }

    // MARK: - 图片里的字（ImageText）

    /// 还没认过字的图，最近复制的在前。
    func nextUnreadImage() throws -> (hash: String, blob: String)? {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT hash, blob FROM items WHERE \(Self.unreadImage) ORDER BY created_at DESC LIMIT 1", -1, &stmt, nil) == SQLITE_OK else { throw err() }
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_DONE { return nil }
        guard rc == SQLITE_ROW else { throw err() }
        return (String(cString: sqlite3_column_text(stmt, 0)), String(cString: sqlite3_column_text(stmt, 1)))
    }

    func unreadImageCount() throws -> Int { try scalarInt("SELECT COUNT(*) FROM items WHERE \(Self.unreadImage)", []) }

    private static let unreadImage = "kind = 'image' AND blob IS NOT NULL AND hash NOT IN (SELECT hash FROM image_text)"

    func setImageText(hash: String, _ text: String) throws {
        try run("INSERT OR REPLACE INTO image_text(hash, text, at) VALUES(?, ?, ?)", [hash, text, Date().timeIntervalSince1970])
    }

    /// nil = 还没认过；空串 = 认过，没有字。
    func imageText(of id: Int64) throws -> String? {
        guard hasImageText else { return nil }
        return try scalarText("SELECT t.text FROM image_text t JOIN items i ON i.hash = t.hash WHERE i.id = ?", [id])
    }

    /// 图真的删掉了（不在库里也不在废纸篓里），认出来的字一起删。
    private func dropOrphanImageText() throws {
        try run("DELETE FROM image_text WHERE hash NOT IN (SELECT hash FROM items) AND hash NOT IN (SELECT hash FROM trash)", [])
    }

    // MARK: - 收藏夹

    func collections() throws -> [Collection] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT id, name, color, icon, sort_order FROM collections ORDER BY sort_order, id", -1, &stmt, nil) == SQLITE_OK else { throw err() }
        var out: [Collection] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(Collection(id: sqlite3_column_int64(stmt, 0),
                                  name: String(cString: sqlite3_column_text(stmt, 1)),
                                  color: String(cString: sqlite3_column_text(stmt, 2)),
                                  icon: String(cString: sqlite3_column_text(stmt, 3)),
                                  sortOrder: Int(sqlite3_column_int64(stmt, 4))))
        }
        return out
    }

    @discardableResult
    func createCollection(name: String, color: String = "#2563eb", icon: String = "folder") throws -> Collection {
        let order = try scalarInt("SELECT COALESCE(MAX(sort_order), 0) + 1 FROM collections", [])
        try run("INSERT INTO collections(name, color, icon, sort_order) VALUES(?,?,?,?)", [name, color, icon, order])
        let id = sqlite3_last_insert_rowid(db)
        return Collection(id: id, name: name, color: color, icon: icon, sortOrder: order)
    }

    func updateCollection(_ c: Collection) throws {
        try run("UPDATE collections SET name = ?, color = ?, icon = ?, sort_order = ? WHERE id = ?", [c.name, c.color, c.icon, c.sortOrder, c.id])
    }

    func deleteCollection(_ id: Int64) throws {
        try run("DELETE FROM collections WHERE id = ?", [id])
    }

    func reorderCollections(_ ids: [Int64]) throws {
        for (i, id) in ids.enumerated() { try run("UPDATE collections SET sort_order = ? WHERE id = ?", [i, id]) }
    }

    func add(_ itemIDs: [Int64], to collection: Int64) throws {
        for id in itemIDs { try run("INSERT OR IGNORE INTO item_collections(item_id, collection_id) VALUES(?, ?)", [id, collection]) }
    }

    func addForUndo(_ itemIDs: Set<Int64>, to collection: Int64) throws -> [Int64] {
        try writeTransaction {
            let added = try itemIDs.sorted().filter { try item(id: $0) != nil && !collectionIDs(of: $0).contains(collection) }
            try add(added, to: collection)
            return added
        }
    }

    func remove(_ itemIDs: [Int64], from collection: Int64) throws {
        try writeTransaction {
            for id in itemIDs { try remove(id, from: collection) }
        }
    }

    func remove(_ itemID: Int64, from collection: Int64) throws {
        try run("DELETE FROM item_collections WHERE item_id = ? AND collection_id = ?", [itemID, collection])
    }

    func collectionIDs(of itemID: Int64) throws -> Set<Int64> {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT collection_id FROM item_collections WHERE item_id = ?", -1, &stmt, nil) == SQLITE_OK else { throw err() }
        sqlite3_bind_int64(stmt, 1, itemID)
        var out = Set<Int64>()
        while sqlite3_step(stmt) == SQLITE_ROW { out.insert(sqlite3_column_int64(stmt, 0)) }
        return out
    }

    /// 每条属于哪些收藏夹（一次查全，给网格画色点用）
    func collectionMap(for itemIDs: [Int64]) throws -> [Int64: [Int64]] {
        guard !itemIDs.isEmpty else { return [:] }
        let marks = Array(repeating: "?", count: itemIDs.count).joined(separator: ",")
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT item_id, collection_id FROM item_collections WHERE item_id IN (\(marks))", -1, &stmt, nil) == SQLITE_OK else { throw err() }
        for (i, id) in itemIDs.enumerated() { sqlite3_bind_int64(stmt, Int32(i + 1), id) }
        var out: [Int64: [Int64]] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW { out[sqlite3_column_int64(stmt, 0), default: []].append(sqlite3_column_int64(stmt, 1)) }
        return out
    }

    // MARK: - 读

    static func terms(_ text: String) -> [String] {
        var out: [String] = [], word = "", quoted = false
        func push() { if !word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(word) }; word = "" }
        // 只有成对的引号才当引号；落单的就是要找的那个字符。
        var quotes = text.filter { $0 == "\"" }.count / 2 * 2
        for c in text {
            if c == "\"", quotes > 0 { quotes -= 1; quoted.toggle(); push() }
            else if c.isWhitespace, !quoted { push() }
            else { word.append(c) }
        }
        push()
        return out
    }

    private func whereClause(_ f: Filter) -> (String, [Any]) {
        var conds: [String] = []
        var args: [Any] = []
        // 几个词都要有，不要求挨着、不管先后；引号里的当一整段。
        for q in Self.terms(f.text) {
            let pat = "%" + q.replacingOccurrences(of: "\\", with: "\\\\")
                              .replacingOccurrences(of: "%", with: "\\%")
                              .replacingOccurrences(of: "_", with: "\\_") + "%"
            conds.append("(text LIKE ? ESCAPE '\\' OR title LIKE ? ESCAPE '\\' OR extra LIKE ? ESCAPE '\\' OR app_name LIKE ? ESCAPE '\\'"
                         + (hasImageText ? " OR (kind = 'image' AND hash IN (SELECT hash FROM image_text WHERE text LIKE ? ESCAPE '\\')))" : ")"))
            args += [pat, pat, pat, pat] + (hasImageText ? [pat] : [])
        }
        if let k = f.kind { conds.append("kind = ?"); args.append(k.rawValue) }
        if let a = f.appBundle { conds.append("app_bundle = ?"); args.append(a) }
        if let c = f.collection { conds.append("id IN (SELECT item_id FROM item_collections WHERE collection_id = ?)"); args.append(c) }
        if f.pinnedOnly { conds.append("pinned = 1") }
        return (conds.isEmpty ? "" : " WHERE " + conds.joined(separator: " AND "), args)
    }

    /// 置顶在前，其余按时间倒序；分页。
    func list(_ f: Filter = Filter(), page: Int = 0, pageSize: Int = 200) throws -> [ClipItem] {
        let (w, args) = whereClause(f)
        return try query("SELECT \(Self.columns) FROM items\(w) ORDER BY pinned DESC, created_at DESC, id DESC LIMIT ? OFFSET ?", args + [pageSize, page * pageSize])
    }

    /// 只按时间倒序，置顶不插队。
    func newest(_ limit: Int) throws -> [ClipItem] {
        try query("SELECT \(Self.columns) FROM items ORDER BY created_at DESC, id DESC LIMIT ?", [limit])
    }

    func count(_ f: Filter = Filter()) throws -> Int {
        let (w, args) = whereClause(f)
        return try scalarInt("SELECT COUNT(*) FROM items\(w)", args)
    }

    func kindCounts() throws -> [ClipItem.Kind: Int] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT kind, COUNT(*) FROM items GROUP BY kind", -1, &stmt, nil) == SQLITE_OK else { throw err() }
        var out: [ClipItem.Kind: Int] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let k = ClipItem.Kind(rawValue: String(cString: sqlite3_column_text(stmt, 0))) { out[k] = Int(sqlite3_column_int64(stmt, 1)) }
        }
        return out
    }

    func appCounts() throws -> [AppCount] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT app_bundle, MAX(app_name), COUNT(*) AS n FROM items WHERE app_bundle != '' GROUP BY app_bundle ORDER BY n DESC", -1, &stmt, nil) == SQLITE_OK else { throw err() }
        var out: [AppCount] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(AppCount(bundle: String(cString: sqlite3_column_text(stmt, 0)),
                                name: String(cString: sqlite3_column_text(stmt, 1)),
                                count: Int(sqlite3_column_int64(stmt, 2))))
        }
        return out
    }

    func collectionCounts() throws -> [Int64: Int] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT collection_id, COUNT(*) FROM item_collections GROUP BY collection_id", -1, &stmt, nil) == SQLITE_OK else { throw err() }
        var out: [Int64: Int] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW { out[sqlite3_column_int64(stmt, 0)] = Int(sqlite3_column_int64(stmt, 1)) }
        return out
    }

    func item(id: Int64) throws -> ClipItem? {
        try first("SELECT \(Self.columns) FROM items WHERE id = ?", [id])
    }

    /// The record that already holds this exact content (ingest would move it to the top instead of adding).
    func existing(_ c: Capture) throws -> ClipItem? {
        try first("SELECT \(Self.columns) FROM items WHERE hash = ?", [Self.hash(of: c)])
    }

    /// Time of the most recent capture (including duplicate captures from outside Clip).
    func newestCreatedAt() throws -> Date? {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT MAX(created_at) FROM items", -1, &stmt, nil) == SQLITE_OK else { throw err() }
        guard sqlite3_step(stmt) == SQLITE_ROW else { throw err() }
        return sqlite3_column_type(stmt, 0) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0))
    }

    func blobURL(_ item: ClipItem) -> URL? { item.blob.map { blobDir.appendingPathComponent($0) } }
    func rtfURL(_ item: ClipItem) -> URL? { item.rtf.map { blobDir.appendingPathComponent($0) } }

    // MARK: - 内部

    static func hash(of c: Capture) -> String {
        var h = SHA256()
        h.update(data: Data(c.kind.rawValue.utf8))
        h.update(data: Data([0]))
        if let png = c.imagePNG, c.kind == .image {
            h.update(data: png)
        } else {
            h.update(data: Data(c.text.utf8))
        }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func err() -> StoreError { .sql(String(cString: sqlite3_errmsg(db))) }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw err() }
    }

    // 正文可以带 NUL（`find -print0`、`git ls-files -z` 的输出）：写和读都按字节数，不按 C 字符串。
    private func bindText(_ stmt: OpaquePointer?, _ idx: Int32, _ v: String) -> Int32 {
        sqlite3_bind_text(stmt, idx, v, Int32(clamping: v.utf8.count), Self.transient)
    }

    private static func columnText(_ stmt: OpaquePointer?, _ i: Int32) -> String? {
        guard let p = sqlite3_column_text(stmt, i) else { return nil }
        return String(decoding: UnsafeBufferPointer(start: p, count: Int(sqlite3_column_bytes(stmt, i))), as: UTF8.self)
    }

    private func bind(_ stmt: OpaquePointer?, _ args: [Any]) throws {
        for (i, a) in args.enumerated() {
            let idx = Int32(i + 1)
            let rc: Int32
            switch a {
            case let v as Int64:  rc = sqlite3_bind_int64(stmt, idx, v)
            case let v as Int:    rc = sqlite3_bind_int64(stmt, idx, Int64(v))
            case let v as Double: rc = sqlite3_bind_double(stmt, idx, v)
            case let v as String: rc = bindText(stmt, idx, v)
            case let v as String?: rc = v.map { bindText(stmt, idx, $0) } ?? sqlite3_bind_null(stmt, idx)
            default:
                if a is NSNull { rc = sqlite3_bind_null(stmt, idx) } else { throw StoreError.sql("不认识的绑定类型 \(type(of: a))") }
            }
            guard rc == SQLITE_OK else { throw err() }
        }
    }

    private func run(_ sql: String, _ args: [Any]) throws {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw err() }
        try bind(stmt, args)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw err() }
    }

    private func scalarInt(_ sql: String, _ args: [Any]) throws -> Int {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw err() }
        try bind(stmt, args)
        guard sqlite3_step(stmt) == SQLITE_ROW else { throw err() }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    private func scalarText(_ sql: String, _ args: [Any]) throws -> String? {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw err() }
        try bind(stmt, args)
        let rc = sqlite3_step(stmt)
        if rc == SQLITE_DONE { return nil }
        guard rc == SQLITE_ROW else { throw err() }
        return Self.columnText(stmt, 0)
    }

    private func first(_ sql: String, _ args: [Any]) throws -> ClipItem? { try query(sql, args).first }

    private func query(_ sql: String, _ args: [Any]) throws -> [ClipItem] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw err() }
        try bind(stmt, args)
        var out: [ClipItem] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw err() }
            out.append(row(stmt))
        }
        return out
    }

    private func row(_ s: OpaquePointer?) -> ClipItem {
        func str(_ i: Int32) -> String { Self.columnText(s, i) ?? "" }
        func optStr(_ i: Int32) -> String? { sqlite3_column_type(s, i) == SQLITE_NULL ? nil : str(i) }
        return ClipItem(
            id: sqlite3_column_int64(s, 0),
            kind: ClipItem.Kind(rawValue: str(1)) ?? .text,
            text: str(2),
            blob: optStr(3),
            rtf: optStr(4),
            appName: str(6),
            appBundle: str(7),
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(s, 8)),
            pinned: sqlite3_column_int64(s, 9) != 0,
            bytes: Int(sqlite3_column_int64(s, 10)),
            width: Int(sqlite3_column_int64(s, 11)),
            height: Int(sqlite3_column_int64(s, 12)),
            title: str(13),
            extra: str(14)
        )
    }
}
