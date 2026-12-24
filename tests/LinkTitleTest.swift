import Foundation

@main struct LinkTitleTest {
    static func main() async {
        var failed = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "PASS: \(what)" : "FAIL: \(what)"); if !ok { failed += 1 } }
        LinkTitleSelfTest.run().forEach { check($0.0, $0.1) }

        // 生产的 fetch，走本机回环。
        let base = CommandLine.arguments[1]
        let start = Date()
        let title = await LinkTitle.fetch(base)
        check(title == "bounded response" && Date().timeIntervalSince(start) < 10, "ignored Range response returns title before delayed body finishes")
        let header = await LinkTitle.fetch(base + "gbk-header")
        check(header == "中文标题", "fetch 用响应头里的 GBK")
        let meta = await LinkTitle.fetch(base + "gbk-meta")
        check(meta == "中文标题", "fetch 用正文 meta 里的 gb2312")
        exit(failed == 0 ? 0 : 1)
    }
}
