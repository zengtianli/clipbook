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
            return parseTitle(String(decoding: data, as: UTF8.self))
        } catch { return nil }
    }

    static func parseTitle(_ html: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: #"<title[^>]*>([\s\S]*?)</title>"#, options: .caseInsensitive),
              let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let r = Range(m.range(at: 1), in: html) else { return nil }
        var t = String(html[r])
        // 解出 � 说明页面不是 UTF-8：不要标题，卡片照旧显示网址。
        if t.contains("\u{FFFD}") { return nil }
        t = decodeEntities(t).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return t.isEmpty ? nil : t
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
