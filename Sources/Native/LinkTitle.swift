import Foundation

/// 抓链接的页面标题（PastePal 同款）。只 GET 前 256KB，5 秒超时，失败静默。
/// 这是本 app **唯一**的网络访问，可在设置里关掉（默认开）。
enum LinkTitle {
    static func fetch(_ urlString: String) async -> String? {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 5)
        req.setValue("bytes=0-262143", forHTTPHeaderField: "Range")
        req.setValue("Mozilla/5.0 (Macintosh) \(ProductIdentity.name)", forHTTPHeaderField: "User-Agent")
        // Range is advisory: many servers ignore it. Stream and cancel at the actual byte cap.
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        do {
            let (bytes, response) = try await session.bytes(for: req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            var data = Data()
            data.reserveCapacity(262_144)
            for try await byte in bytes {
                data.append(byte)
                if data.count == 262_144 { break }
            }
            return parseTitle(data, contentType: http.value(forHTTPHeaderField: "Content-Type"))
        } catch { return nil }
    }

    /// 按网页声明的编码解标题：先响应头的 charset，再正文开头 <meta> 里的，最后 UTF-8；前一个解不出就试下一个，都解不出没有标题。
    /// 只解标题那几个字节：正文在字节上限处截断，末尾常是半个字，整页一起严格解会失败。
    static func parseTitle(_ data: Data, contentType: String?) -> String? {
        // Latin-1 一个字节对一个字符，找到的位置就是字节位置；GB18030、Big5、Shift_JIS 的后续字节都不会是 `<`。
        guard let page = String(data: data, encoding: .isoLatin1),
              let m = titleTag.firstMatch(in: page, range: NSRange(location: 0, length: data.count)),
              let bytes = Range(m.range(at: 1)) else { return nil }
        let title = data.dropFirst(bytes.lowerBound).prefix(bytes.count)
        let declared = [contentType.flatMap { capture(headerCharset, in: $0) }, metaCharset(in: data)]
        let named = declared.compactMap { $0.flatMap(encoding(named:)) }
        // Latin-1 常是服务器的默认头，而且什么字节都能“解出”：放到最后，不抢 meta 和 UTF-8。
        for encoding in named.filter({ $0 != .windowsCP1252 }) + [.utf8] + named.filter({ $0 == .windowsCP1252 }) {
            // 解出 � 说明编码不对：宁可没有标题，卡片照旧显示网址。
            if let text = String(data: title, encoding: encoding), !text.contains("\u{FFFD}") { return clean(text) }
        }
        return nil
    }

    private static func clean(_ title: String) -> String? {
        let t = decodeEntities(title).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return t.isEmpty ? nil : t
    }

    private static let titleTag = try! NSRegularExpression(pattern: #"<title[^>]*>([\s\S]*?)</title>"#, options: .caseInsensitive)
    private static let headerCharset = try! NSRegularExpression(pattern: #";\s*charset\s*=\s*["']?\s*([\w.:-]+)"#, options: .caseInsensitive)
    private static let comment = try! NSRegularExpression(pattern: "<!--[\\s\\S]*?-->")
    /// `<meta charset=…>` 和 `<meta http-equiv="Content-Type" content="…; charset=…">`（属性先后不限）；别的 meta 的 content 里提到 charset 不算。
    private static let metaTag = try! NSRegularExpression(
        pattern: #"<meta\b(?:(?=[^>]*\shttp-equiv\s*=\s*["']?\s*content-type)|(?![^>]*\scontent\s*=))[^>]*?[\s;"']charset\s*=\s*["']?\s*([\w.:-]+)"#,
        options: .caseInsensitive)

    private static func metaCharset(in data: Data) -> String? {
        guard let head = String(data: data.prefix(4096), encoding: .isoLatin1) else { return nil }
        let live = comment.stringByReplacingMatches(in: head, range: NSRange(head.startIndex..., in: head), withTemplate: "")
        return capture(metaTag, in: live)
    }

    private static func capture(_ re: NSRegularExpression, in s: String) -> String? {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)).flatMap { Range($0.range(at: 1), in: s) }.map { String(s[$0]) }
    }

    private static func encoding(named name: String) -> String.Encoding? {
        switch name.lowercased() {
        case "utf-8", "utf8": return .utf8
        // 网页写 GB2312 / GBK，实际常带超出它们的字；GB18030 是两者的超集。
        case "gb2312", "gb_2312", "gb_2312-80", "gbk", "x-gbk", "cp936", "gb18030":
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        // 浏览器把这两个名字都当 Windows-1252。
        case "iso-8859-1", "us-ascii": return .windowsCP1252
        case let other:
            // 标题标签能按单字节找到，页面就不会是 UTF-16 / UTF-32。
            guard !other.hasPrefix("utf-") else { return nil }
            let cf = CFStringConvertIANACharSetNameToEncoding(other as CFString)
            return cf == kCFStringEncodingInvalidId ? nil : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
        }
    }

    private static let entity = try! NSRegularExpression(pattern: "&(?:#([0-9]{1,7})|#[xX]([0-9a-fA-F]{1,6})|(amp|lt|gt|quot|nbsp));")
    private static let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "nbsp": " "]

    /// 常用实体和数字实体（&#8211; / &#x2013;），一遍扫完，不重复解。不是合法字符的原样留着。
    private static func decodeEntities(_ s: String) -> String {
        var out = "", last = s.startIndex
        for m in entity.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let whole = Range(m.range, in: s) else { continue }
            var decoded: String?
            if let r = Range(m.range(at: 3), in: s) {
                decoded = named[String(s[r])]
            } else {
                var code: UInt32?
                if let r = Range(m.range(at: 1), in: s) { code = UInt32(String(s[r])) }
                if let r = Range(m.range(at: 2), in: s) { code = UInt32(String(s[r]), radix: 16) }
                if let code, code != 0, let scalar = Unicode.Scalar(code) { decoded = String(Character(scalar)) }
            }
            out.append(contentsOf: s[last..<whole.lowerBound])
            out.append(contentsOf: decoded ?? String(s[whole]))
            last = whole.upperBound
        }
        out.append(contentsOf: s[last...])
        return out
    }
}
