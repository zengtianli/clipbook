import Foundation

/// 网页标题解析的用例：本地字节，不联网。`--selftest` 和 `tests/test-link-title.sh` 跑同一份。
enum LinkTitleSelfTest {
    /// “中文”的 GBK 字节；“镕”（E946）GBK 有、GB2312 没有；“㐀”（8139EE39）只有 GB18030 有。
    private static let zhongwen: [UInt8] = [0xD6, 0xD0, 0xCE, 0xC4]

    private static func page(_ title: [UInt8], head: String = "", tail: [UInt8] = []) -> Data {
        Data("<html><head>\(head)<title>".utf8) + Data(title) + Data("</title></head>".utf8) + Data(tail)
    }

    static func run() -> [(Bool, String)] {
        func utf8(_ html: String) -> String? { LinkTitle.parseTitle(Data(html.utf8), contentType: nil) }
        func title(_ data: Data, _ type: String? = "text/html") -> String? { LinkTitle.parseTitle(data, contentType: type) }
        let gbkMeta = #"<meta charset="gbk">"#
        return [
            (utf8("<html><head><TITLE>\n  A &amp; B\n</TITLE></head>") == "A & B", "大小写不敏感、解实体、压空白"),
            (utf8("<html>no title</html>") == nil, "没有 title → nil"),
            (utf8("<title>A &#8211; B &#x2014; it&#39;s &amp;lt; &#1114112;</title>") == "A – B — it's &lt; &#1114112;", "数字实体；不重复解；不是字符的留着"),
            (utf8("<title>中文标题</title>") == "中文标题", "没写编码的 UTF-8 页面照旧"),
            (title(page(zhongwen), "text/html; charset=GBK") == "中文", "响应头 charset=GBK"),
            (title(page(zhongwen), #"text/html;charset="gb2312""#) == "中文", "响应头带引号的 gb2312"),
            (title(page(zhongwen, head: gbkMeta)) == "中文", "<meta charset>"),
            (title(page(zhongwen, head: "<META content='text/html; charset=gb2312' http-equiv=Content-Type>")) == "中文", "http-equiv 写法，属性反着写、大小写不限"),
            (title(page([0xE9, 0x46], head: #"<meta charset="gb2312">"#)) == "镕", "写 gb2312、用了 GBK 的字 → 按 GB18030 解"),
            (title(page([0x81, 0x39, 0xEE, 0x39], head: gbkMeta)) == "㐀", "写 gbk、用了四字节的字 → 按 GB18030 解"),
            (title(page([0xC1, 0xAA, 0xCD, 0xA8]), "text/html; charset=gbk") == "联通", "字节碰巧也是合法 UTF-8 时听声明的"),
            (title(page([0xA4, 0xA4, 0xA4, 0xE5]), "text/html; charset=big5") == "中文", "Big5"),
            (title(page(zhongwen, head: gbkMeta), "text/html; charset=utf-8") == "中文", "响应头写错 → 用 meta 的"),
            (title(page(Array("中文".utf8), head: gbkMeta), "text/html; charset=utf-8") == "中文", "响应头和 meta 不一致 → 响应头优先"),
            (title(page(Array("中文".utf8)), "text/html; charset=ISO-8859-1") == "中文", "服务器默认头写 ISO-8859-1、页面是 UTF-8 → 照旧有标题"),
            (title(page(zhongwen, head: gbkMeta), "text/html; charset=ISO-8859-1") == "中文", "服务器默认头写 ISO-8859-1、meta 写 gbk → 用 meta 的"),
            (title(page([0x63, 0x61, 0x66, 0xE9]), "text/html; charset=ISO-8859-1") == "café", "真是 ISO-8859-1 的页面"),
            (title(page(zhongwen, head: gbkMeta, tail: [0xD6])) == "中文", "正文截断在半个字上，标题照样有"),
            (title(page(zhongwen)) == nil, "GBK 页面没写编码 → 没有标题，不存乱码"),
            (title(page(zhongwen), "text/html; charset=no-such-charset") == nil, "不认识的编码名 → 没有标题"),
            (title(page([0xFF, 0xFF], head: gbkMeta)) == nil, "写了 gbk 但字节解不出 → 没有标题"),
            (title(page(zhongwen, head: "<!-- \(gbkMeta) -->")) == nil, "注释里的 meta 不算"),
            (title(page(zhongwen, head: #"<meta name="description" content="about charset=gbk">"#)) == nil, "说明文字里提到 charset 不算"),
            (title(page(zhongwen, head: String(repeating: " ", count: 5000) + gbkMeta)) == nil, "只看正文前 4 KB 的 meta"),
        ]
    }
}
