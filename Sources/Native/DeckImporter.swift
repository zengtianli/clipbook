import AppKit
import SQLite3

/// 一次性把 Deck（deckclip）的历史导进来。**只读** Deck 的库：先拷到临时目录再开，不碰原文件。
///
/// Deck 表 ClipboardHistory（2026-09-05 实测 1.4.5）：
///   item_type ∈ text/image/file/richText/url/code；data = 文本字节 / RTF / 路径按行；
///   图片 data 为空，原图在 Blobs/<blob_path ?? unique_id>（只保留最近的），更早的只剩 preview_data 缩略；timestamp = epoch 秒；
///   app_path 可推 bundle id；custom_title 是用户标题；is_encrypted/is_temporary 跳过。
enum DeckImporter {
    struct Report: CustomStringConvertible {
        var scanned = 0, imported = 0, skipped = 0, failed = 0
        var byKind: [ClipItem.Kind: Int] = [:]
        var description: String {
            let kinds = ClipItem.Kind.allCases.compactMap { k in byKind[k].map { "\(k.label) \($0)" } }.joined(separator: " / ")
            return "扫 \(scanned) 条：导入 \(imported)（\(kinds)），跳过 \(skipped)，失败 \(failed)"
        }
    }

    enum ImportError: Error, CustomStringConvertible {
        case busy
        var description: String { "另一个 Deck 导入正在进行（Clip 设置页或 clip import-deck），请等它结束" }
    }

    /// One import at a time across processes (the Settings button and `clip import-deck`).
    private static func acquireLock(in home: URL) throws -> Int32 {
        let fd = open(home.appendingPathComponent(".deck-import.lock").path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { throw ClipStore.StoreError.open("无法创建导入锁：\(String(cString: strerror(errno)))") }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); throw ImportError.busy }
        return fd
    }

    static var defaultDeckHome: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Deck", isDirectory: true)
    }

    static func available(at deckHome: URL = defaultDeckHome) -> Bool {
        FileManager.default.fileExists(atPath: deckHome.appendingPathComponent("Deck.sqlite3").path)
    }

    static func run(into store: ClipStore, deckHome: URL = defaultDeckHome) throws -> Report {
        let lock = try acquireLock(in: store.home)
        defer { flock(lock, LOCK_UN); close(lock) }
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("clipbook-deck-import-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        // 几个文件是先后拷的：拷的过程中 Deck 写过库就重拷，免得主库和 wal 对不上。
        func stamp() -> [String] {
            ["Deck.sqlite3", "Deck.sqlite3-wal"].map { name in
                let info = try? fm.attributesOfItem(atPath: deckHome.appendingPathComponent(name).path)
                let size = info?[.size] as? Int ?? -1
                let modified = (info?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                return "\(size) \(modified)"
            }
        }
        var attempts = 0
        while true {
            let before = stamp()
            for name in ["Deck.sqlite3", "Deck.sqlite3-wal", "Deck.sqlite3-shm"] {
                let src = deckHome.appendingPathComponent(name), dest = tmp.appendingPathComponent(name)
                try? fm.removeItem(at: dest)
                if fm.fileExists(atPath: src.path) { try fm.copyItem(at: src, to: dest) }
            }
            if stamp() == before { break }
            attempts += 1
            guard attempts < 3 else { throw ClipStore.StoreError.open("Deck 正在写它的库，请稍后再导") }
        }
        var db: OpaquePointer?
        guard sqlite3_open_v2(tmp.appendingPathComponent("Deck.sqlite3").path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            throw ClipStore.StoreError.open("Deck 库打不开：\(String(cString: sqlite3_errmsg(db)))")
        }
        defer { sqlite3_close(db) }

        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = """
        SELECT unique_id, item_type, data, timestamp, app_path, app_name, custom_title, blob_path, preview_data
        FROM ClipboardHistory WHERE is_encrypted = 0 AND is_temporary = 0 ORDER BY timestamp ASC, id ASC
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw ClipStore.StoreError.sql(String(cString: sqlite3_errmsg(db)))
        }
        var report = Report()
        let blobs = deckHome.appendingPathComponent("Blobs", isDirectory: true)
        var step = sqlite3_step(stmt)
        while step == SQLITE_ROW {
            defer { step = sqlite3_step(stmt) }
            report.scanned += 1
            func str(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
            let uniqueID = str(0), itemType = str(1)
            let n = Int(sqlite3_column_bytes(stmt, 2))
            let data = n > 0 ? Data(bytes: sqlite3_column_blob(stmt, 2), count: n) : Data()
            let ts = Date(timeIntervalSince1970: Double(sqlite3_column_int64(stmt, 3)))
            let appPath = str(4), appName = str(5), title = str(6), blobPath = str(7)
            let pn = Int(sqlite3_column_bytes(stmt, 8))
            let preview = pn > 0 ? Data(bytes: sqlite3_column_blob(stmt, 8), count: pn) : Data()
            let bundle = Bundle(path: appPath)?.bundleIdentifier ?? ""
            do {
                guard let cap = capture(itemType: itemType, data: data, uniqueID: uniqueID, blobPath: blobPath, blobs: blobs,
                                        preview: preview, appName: appName, appBundle: bundle, title: title) else { report.skipped += 1; continue }
                try store.ingest(cap, at: ts, trim: false)
                report.imported += 1
                report.byKind[cap.kind, default: 0] += 1
            } catch {
                report.failed += 1
            }
        }
        guard step == SQLITE_DONE else {
            throw ClipStore.StoreError.sql("Deck 的库没有读完（读到 \(report.scanned) 条，已导入 \(report.imported) 条）：\(String(cString: sqlite3_errmsg(db)))")
        }
        // 有没导进来的就不算导过，下次启动还会补。
        if report.failed == 0 { try store.setMeta("deck_imported", ISO8601DateFormatter().string(from: Date())) }
        return report
    }

    /// 一行 Deck 记录 → Capture（纯函数，SelfTest 直接喂）
    static func capture(itemType: String, data: Data, uniqueID: String, blobPath: String, blobs: URL,
                        preview: Data = Data(), appName: String, appBundle: String, title: String) -> Capture? {
        switch itemType {
        case "text", "url", "code":
            guard let s = String(data: data, encoding: .utf8), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return Capture(kind: Classifier.kind(of: s), text: s, appName: appName, appBundle: appBundle, title: title)
        case "richText":
            guard let attr = NSAttributedString(rtf: data, documentAttributes: nil) else {
                guard let s = String(data: data, encoding: .utf8), !s.isEmpty else { return nil }
                return Capture(kind: Classifier.kind(of: s), text: s, appName: appName, appBundle: appBundle, title: title)
            }
            let plain = attr.string
            guard !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return Capture(kind: .richText, text: plain, rtf: data, appName: appName, appBundle: appBundle, title: title)
        case "file":
            guard let s = String(data: data, encoding: .utf8), !s.isEmpty else { return nil }
            return Capture(kind: .file, text: s, appName: appName, appBundle: appBundle, title: title)
        case "image":
            // Deck 只给最近的图留了原图（Blobs/），更早的只剩 preview_data 缩略 —— 有原图用原图，没有就用缩略，别丢
            let name = blobPath.isEmpty ? uniqueID : blobPath.lastPathComponent
            let png = (try? Data(contentsOf: blobs.appendingPathComponent(name))) ?? (preview.isEmpty ? nil : preview)
            guard let png, let rep = NSBitmapImageRep(data: png) else { return nil }
            let normalized = png.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? png : rep.representation(using: .png, properties: [:])
            guard let normalized else { return nil }
            return Capture(kind: .image, text: "图片 \(rep.pixelsWide)×\(rep.pixelsHigh)", imagePNG: normalized,
                           width: rep.pixelsWide, height: rep.pixelsHigh, appName: appName, appBundle: appBundle, title: title)
        default:
            return nil
        }
    }
}
