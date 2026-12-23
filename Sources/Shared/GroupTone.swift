// GroupTone —— 组色板：一组一个淡色整块，颜色说的是“这是哪一组、这是谁”。共享原版，产品里是逐字节副本，不手改。
//
// 取值照本人认过的 Docket `BlockConfig.tally`（起点是 Tally 配色 B），深色一值取自 Tally，Tally 没有的五个按同一淡度补。
// 规矩（~/Apps/docs/owner-standard.md“好看”）：淡色整块、不描边、不投影；同一个项目在各页同一个颜色；
// 好坏只用绿、橙、红、灰（GroupStatus）；红和灰不拿来分组：红只给逾期和出错，灰给办完的和没归类的。
//
//   Text(name).foregroundStyle(tone.ink)            // 标题色
//   section.groupBlock(tone)                        // 整块淡底
//   GroupTone.named(project, order: projects)       // 有固定次序的：第几个用第几个颜色，前十个不撞色
//   GroupTone.named(project)                        // 没有次序的：按名字算，到哪都一样，名字多了会撞色
//
// 网页同一份取值和算法：../web-shared/grouptone.css + grouptone.js；test_group_tone.py 对拍。
import SwiftUI

enum GroupTone: String, CaseIterable, Sendable {
    case blue, green, yellow, violet, cyan, orange, pink, teal, lime, indigo
    /// 只给逾期、出错。
    case red
    /// 只给办完的、没归类的。
    case gray

    /// 没有含义、只为分得开的十个，按这个次序轮。
    static let rotation: [GroupTone] = [.blue, .green, .yellow, .violet, .cyan, .orange, .pink, .teal, .lime, .indigo]

    /// 名字空的是灰。给了次序且在里面：排第几用第几个；没给或不在里面：按名字算。
    static func named(_ name: String, order: [String] = []) -> GroupTone {
        guard !name.isEmpty else { return .gray }
        if let index = order.firstIndex(of: name) { return rotation[index % rotation.count] }
        // FNV-1a：Swift 的 hashValue 每次启动都变，不能用
        var hash: UInt32 = 2_166_136_261
        for byte in name.utf8 { hash = (hash ^ UInt32(byte)) &* 16_777_619 }
        return rotation[Int(hash % UInt32(rotation.count))]
    }

    /// (浅底, 浅字, 深底, 深字)，sRGB。
    var hex: (fill: UInt32, ink: UInt32, darkFill: UInt32, darkInk: UInt32) {
        switch self {
        case .blue: return (0xEAF3FF, 0x1F5FCC, 0x1D2735, 0x8CB9FF)
        case .green: return (0xE8F8F0, 0x0E7F57, 0x1D2F26, 0x6FE0AA)
        case .yellow: return (0xFFF8DC, 0x8F6A00, 0x302B19, 0xEBCB5E)
        case .violet: return (0xF2EEFF, 0x6246D9, 0x29253A, 0xB9A8FF)
        case .cyan: return (0xE3F4F9, 0x0B6E8C, 0x1A2B33, 0x6CCFEA)
        case .orange: return (0xFFF1E8, 0xB8532F, 0x33261F, 0xF5A987)
        case .pink: return (0xFDEEF6, 0xB03A7A, 0x33212B, 0xF29BC8)
        case .teal: return (0xE0F5F1, 0x0F766E, 0x182E2B, 0x67D8CB)
        case .lime: return (0xF1F8DF, 0x55731A, 0x282E1A, 0xBFDD78)
        case .indigo: return (0xECEEFF, 0x3F4BC0, 0x22263B, 0xA5AFFF)
        case .red: return (0xFFECEC, 0xC0392F, 0x371F1F, 0xFF9C94)
        case .gray: return (0xF3F1EE, 0x57534E, 0x2A2826, 0xCBC5BE)
        }
    }
    /// 整块的底色，浅深自动换。
    var fill: Color { Self.dynamic(hex.fill, hex.darkFill) }
    /// 块里标题的颜色，浅深自动换。
    var ink: Color { Self.dynamic(hex.ink, hex.darkInk) }

    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        func part(_ v: UInt32, _ shift: UInt32) -> CGFloat { CGFloat((v >> shift) & 0xFF) / 255 }
        #if os(watchOS)
        return Color(.sRGB, red: part(dark, 16), green: part(dark, 8), blue: part(dark, 0))
        #elseif os(macOS)
        return Color(nsColor: NSColor(name: nil) { look in
            let v = look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: part(v, 16), green: part(v, 8), blue: part(v, 0), alpha: 1)
        })
        #else
        return Color(uiColor: UIColor { traits in
            let v = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: part(v, 16), green: part(v, 8), blue: part(v, 0), alpha: 1)
        })
        #endif
    }
}

/// 好不好：只有这四档，各页同一个意思。`solid` 画圆点和进度条，`ink` 写字，`fill` 垫底。
enum GroupStatus: String, CaseIterable, Sendable {
    case good, warn, bad, idle
    private var tone: GroupTone {
        switch self { case .good: return .green; case .warn: return .orange; case .bad: return .red; case .idle: return .gray }
    }
    var fill: Color { tone.fill }
    var ink: Color { tone.ink }
    /// 实色，取值同 GlassKit 的 GKPalette（ok / low / wait / idle）。
    var solidHex: (light: UInt32, dark: UInt32) {
        switch self {
        case .good: return (0x30D159, 0x45E07A)
        case .warn: return (0xFFB300, 0xFFCC4D)
        case .bad: return (0xFF453B, 0xFF6B66)
        case .idle: return (0xB9B9BD, 0x6E6E73)
        }
    }
    var solid: Color { GroupTone.dynamic(solidHex.light, solidHex.dark) }
}

extension View {
    /// 一组一整块淡色：不描边、不投影。
    func groupBlock(_ tone: GroupTone, radius: CGFloat = 14) -> some View {
        background(tone.fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
    /// 状态胶囊：淡底加同色系的字。
    func groupStatusChip(_ status: GroupStatus) -> some View {
        foregroundStyle(status.ink).padding(.horizontal, 7).padding(.vertical, 2).background(status.fill, in: Capsule())
    }
}
