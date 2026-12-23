// SplitPane · 可拖分栏（共享原版：~/Dev/tools/dev/lib/tools/macapp/swift-shared/SplitPane.swift，
// 由 vendor-lifecycle.py --split 分发到各产品；不要在产品里改副本）。
//
// 本人 2026-11-05：“所有产品的界面得要可以拖动……这是最基础的产品的易用性”，参照 Tally 侧栏、Stemma 多栏。
// 一条分隔线做到四件事：
//   1. 拖动改宽度（minWidth…maxWidth，且给另一栏留够 trailingMinWidth）；悬停显示左右箭头光标。
//   2. 双击分隔线收起 / 展开；收起后留一条细边，点它或双击它展开。
//   3. 宽度与收起状态按 key 记在 UserDefaults（"split.<key>.width" / "split.<key>.collapsed"），重开 App 还原。
//   4. 辅助功能：分隔线是可调元素（VoiceOver 增减 = ±24pt），有名称与当前宽度。
// 不要再写 `HStack { list.frame(width: 300); Rectangle().frame(width: 1); detail }` 这种拖不动的假分栏。
//
// 用法：
//   SplitPane(key: "docket.tasks", minWidth: 240, idealWidth: 340, maxWidth: 560) {
//       TaskList()
//   } trailing: {
//       TaskDetail()
//   }
// edge: .trailing 时可拖的是右栏（检查器一类），左栏占满剩余宽度。
import SwiftUI
#if canImport(AppKit)
import AppKit
#endif

public enum SplitPaneEdge { case leading, trailing }

public struct SplitPane<Leading: View, Trailing: View>: View {
    private let key: String
    private let edge: SplitPaneEdge
    private let minWidth: CGFloat
    private let maxWidth: CGFloat
    private let otherMinWidth: CGFloat
    private let collapsible: Bool
    private let lineColor: Color
    private let leading: Leading
    private let trailing: Trailing
    @AppStorage private var storedWidth: Double
    @AppStorage private var collapsed: Bool
    @State private var dragStart: CGFloat?
    @State private var hovering = false

    /// - key: 记忆用的稳定名字（产品.页面），同一产品里不能重复。
    /// - edge: 哪一栏是可拖的定宽栏；另一栏吃满剩余空间。
    /// - otherMinWidth: 另一栏至少留多宽，窗口窄时定宽栏让位。
    public init(key: String, edge: SplitPaneEdge = .leading,
                minWidth: CGFloat, idealWidth: CGFloat, maxWidth: CGFloat,
                otherMinWidth: CGFloat = 320, collapsible: Bool = true,
                lineColor: Color = Color(nsColor: .separatorColor),
                @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.key = key
        self.edge = edge
        self.minWidth = minWidth
        self.maxWidth = max(minWidth, maxWidth)
        self.otherMinWidth = otherMinWidth
        self.collapsible = collapsible
        self.lineColor = lineColor
        self.leading = leading()
        self.trailing = trailing()
        _storedWidth = AppStorage(wrappedValue: Double(idealWidth), "split.\(key).width")
        _collapsed = AppStorage(wrappedValue: false, "split.\(key).collapsed")
    }

    public var body: some View {
        GeometryReader { geo in
            let width = clamp(CGFloat(storedWidth), total: geo.size.width)
            HStack(spacing: 0) {
                if edge == .leading {
                    if !(collapsible && collapsed) { leading.frame(width: width) }
                    handle(total: geo.size.width)
                    trailing.frame(maxWidth: .infinity)
                } else {
                    leading.frame(maxWidth: .infinity)
                    handle(total: geo.size.width)
                    if !(collapsible && collapsed) { trailing.frame(width: width) }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }

    private func clamp(_ value: CGFloat, total: CGFloat) -> CGFloat {
        let ceiling = min(maxWidth, max(minWidth, total - otherMinWidth))
        return min(max(value, minWidth), ceiling)
    }

    @ViewBuilder private func handle(total: CGFloat) -> some View {
        let folded = collapsible && collapsed
        ZStack {
            Rectangle().fill(hovering || dragStart != nil ? Color.accentColor.opacity(0.55) : lineColor)
                .frame(width: hovering || dragStart != nil ? 2 : 1)
            if folded {
                Image(systemName: edge == .leading ? "chevron.compact.right" : "chevron.compact.left")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
        .frame(width: folded ? 10 : 7)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { inside in
            hovering = inside
            #if canImport(AppKit)
            if inside { (folded ? NSCursor.pointingHand : NSCursor.resizeLeftRight).push() } else { NSCursor.pop() }
            #endif
        }
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                let start = dragStart ?? clamp(CGFloat(storedWidth), total: total)
                if dragStart == nil { dragStart = start }
                let delta = edge == .leading ? value.translation.width : -value.translation.width
                storedWidth = Double(clamp(start + delta, total: total))
            }
            .onEnded { _ in dragStart = nil }, including: folded ? .none : .all)
        .onTapGesture(count: 2) { toggle() }
        .onTapGesture(count: 1) { if folded { toggle() } }
        .help(folded ? "点按展开" : (collapsible ? "拖动调整宽度，双击收起" : "拖动调整宽度"))
        .accessibilityElement()
        .accessibilityLabel(folded ? "展开分栏" : "分栏宽度")
        .accessibilityValue(folded ? "已收起" : "\(Int(clamp(CGFloat(storedWidth), total: total))) 点")
        .accessibilityAdjustableAction { direction in
            let step: CGFloat = direction == .increment ? 24 : -24
            storedWidth = Double(clamp(CGFloat(storedWidth) + step, total: total))
        }
        .accessibilityAction(named: folded ? "展开" : "收起") { toggle() }
    }

    private func toggle() {
        guard collapsible else { return }
        withAnimation(.easeOut(duration: 0.16)) { collapsed.toggle() }
    }
}
