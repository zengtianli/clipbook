import SwiftUI
import AppKit
import QuartzCore

// 离屏截图里设置窗口「被选中的页签没有字」是不是真问题（2026-11-24）。
//
// 结论：离屏绘制的假象，不是产品问题。这个探针把依据重做一遍，系统换了画法时它会变红：
//   1. 页签控件（系统的 SwiftUISegmentedControl）自己的无障碍子项里，被选中的那个页签有标题、value = 1；
//   2. 离屏 cacheDisplay 画出来，被选中那一格里没有字（这就是截图里看到的空白）；
//   3. 页签的图层树里，被选中的标题另有一层画在选中底块上面，没选中的三个标题那一组带一个
//      compositingFilter = destOut 的子层，把选中底块那一块从这一组里挖掉。屏幕上由合成器按组挖，只挖掉这一组里
//      重复的那份标题；离屏的 CPU 绘制不分组，destOut 直接作用在整张画上，把已经画好的选中底块和它上面的标题
//      一起擦掉。只把这个 destOut 子层藏起来、同样的 cacheDisplay 再画一次，被选中的标题就出来了。
//
// 窗口和页签照 Sources/ClipbookApp.swift 的 makeSettingsWindow 与 Sources/Native/SettingsView.swift 的 TabView 写
// （同样的窗口样式、三个 Label 页签、同样的初始页）；页签是系统控件，产品只给标题和图标。窗口从不 order、
// 进程禁止激活，不上屏、不抢焦点、不读写任何产品数据。
//
// 用法：tests/test-offscreen-tab-title.sh [输出目录]

enum Pane: Hashable { case general, cloud, shortcuts }

struct SettingsTabs: View {
    var opening: Pane
    @State private var chosen: Pane?
    var body: some View {
        TabView(selection: Binding(get: { chosen ?? opening }, set: { chosen = $0 })) {
            Form { Section("记录") { Toggle("暂停记录", isOn: .constant(false)) } }.formStyle(.grouped)
                .tabItem { Label("通用", systemImage: "gearshape") }.tag(Pane.general)
            Text("iCloud").tabItem { Label("iCloud", systemImage: "icloud") }.tag(Pane.cloud)
            Text("快捷键").tabItem { Label("快捷键", systemImage: "keyboard") }.tag(Pane.shortcuts)
        }
        .padding(10)
        .frame(minWidth: 560, minHeight: 420)
    }
}

func segmented(_ view: NSView) -> NSSegmentedControl? {
    if let control = view as? NSSegmentedControl { return control }
    for child in view.subviews { if let found = segmented(child) { return found } }
    return nil
}

/// 页签控件自己的无障碍子项：[(标题, 是否选中)]。
func tabButtons(_ element: Any, _ depth: Int = 0) -> [(label: String, selected: Bool)] {
    guard depth < 6, let item = element as? NSAccessibilityProtocol else { return [] }
    if item.accessibilitySubrole()?.rawValue == "AXTabButton" {
        return [(item.accessibilityLabel() ?? "", (item.accessibilityValue() as? NSNumber)?.boolValue ?? false)]
    }
    return (item.accessibilityChildren() ?? []).flatMap { tabButtons($0, depth + 1) }
}

func layerLines(_ layer: CALayer, _ depth: Int = 1) -> [String] {
    var bits = ["\(type(of: layer))", "frame=\(layer.frame)"]
    if layer.contents != nil { bits.append("有内容") }
    if let filter = layer.compositingFilter { bits.append("compositingFilter=\(filter)") }
    return [String(repeating: "  ", count: depth) + bits.joined(separator: " ")] + (layer.sublayers ?? []).flatMap { layerLines($0, depth + 1) }
}

func draw(_ view: NSView, to url: URL) -> NSBitmapImageRep {
    view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
    let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
    view.cacheDisplay(in: view.bounds, to: image)
    try? image.representation(using: .png, properties: [:])?.write(to: url)
    return image
}

/// 这一格里比底色明显深的像素数（字和图标的笔画）。rect 用点、原点在左上。
func ink(_ image: NSBitmapImageRep, _ rect: NSRect) -> Int {
    let scale = CGFloat(image.pixelsWide) / image.size.width
    var count = 0
    for y in Int(rect.minY * scale)..<Int(rect.maxY * scale) {
        for x in Int(rect.minX * scale)..<Int(rect.maxX * scale) {
            guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), color.alphaComponent > 0.5 else { continue }
            if 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent < 0.75 { count += 1 }
        }
    }
    return count
}

let application = NSApplication.shared
application.setActivationPolicy(.prohibited)
application.appearance = NSAppearance(named: .aqua)
let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory(), isDirectory: true)
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
var failures: [String] = []
var report: [String] = []

for (name, pane, title) in [("general", Pane.general, "通用"), ("shortcuts", Pane.shortcuts, "快捷键")] {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 650), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.title = "Clip 设置"; window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: SettingsTabs(opening: pane))
    RunLoop.current.run(until: Date().addingTimeInterval(0.6))
    guard let content = window.contentView, let control = segmented(content.superview ?? content), let root = control.layer else {
        failures.append("\(name)：没找到页签控件（系统换了实现，这份依据要重做）"); continue
    }
    let view = content.superview ?? content
    report.append("== 打开在「\(title)」：窗口 visible=\(window.isVisible) key=\(window.isKeyWindow)，App active=\(NSApp.isActive)")
    if window.isVisible || window.isKeyWindow || NSApp.isActive { failures.append("\(name)：探针不该上屏或激活") }

    // 1. 无障碍：被选中的页签有标题
    let tabs = tabButtons(control)
    report.append("  无障碍页签：" + tabs.map { "\($0.label)\($0.selected ? "（选中）" : "")" }.joined(separator: " | "))
    if tabs.filter({ $0.selected }).map({ $0.label }) != [title] { failures.append("\(name)：无障碍里被选中的页签不是「\(title)」：\(tabs)") }
    if control.label(forSegment: control.selectedSegment) != title { failures.append("\(name)：控件里被选中那一格的标题不是「\(title)」") }

    // 2. 离屏 cacheDisplay：被选中那一格没有字
    let frame = control.convert(control.bounds, to: view)
    let each = frame.width / CGFloat(control.segmentCount)
    func cell(_ index: Int) -> NSRect {
        NSRect(x: frame.minX + CGFloat(index) * each + 4, y: view.bounds.height - frame.maxY + 2, width: each - 8, height: frame.height - 4)
    }
    let plain = draw(view, to: output.appendingPathComponent("\(name)-1-cacheDisplay.png"))

    // 3. 只藏起 destOut 那一层，同样再画一次
    var punched: [CALayer] = []
    func collect(_ layer: CALayer) { if layer.compositingFilter != nil { punched.append(layer) }; (layer.sublayers ?? []).forEach(collect) }
    collect(root)
    report.append("  页签图层：\n" + layerLines(root, 2).joined(separator: "\n"))
    punched.forEach { $0.isHidden = true }
    CATransaction.flush()
    let shown = draw(view, to: output.appendingPathComponent("\(name)-2-cacheDisplay-destOut-hidden.png"))
    punched.forEach { $0.isHidden = false }

    for index in 0..<control.segmentCount {
        let before = ink(plain, cell(index)), after = ink(shown, cell(index)), selected = control.isSelected(forSegment: index)
        report.append("  第 \(index) 格「\(control.label(forSegment: index) ?? "")」\(selected ? "（选中）" : "")：字的像素 离屏原样 \(before) → 藏起 destOut 层 \(after)")
        if selected {
            if before != 0 { report.append("  注意：离屏原样已经画得出被选中的标题了，这个假象在这台系统上不再出现") }
            if after == 0 { failures.append("\(name)：藏起 destOut 层后被选中的标题还是画不出来，依据不成立，要重新查") }
        } else if before == 0 { failures.append("\(name)：没选中的页签「\(control.label(forSegment: index) ?? "")」也画不出字") }
    }
    if punched.count != 1 { failures.append("\(name)：带 compositingFilter 的图层有 \(punched.count) 个（原来是 1 个 destOut），系统换了画法") }
    window.close()
}

report.append(failures.isEmpty ? "结论：被选中的页签有标题（无障碍、控件、图层都有）；离屏截图里的空白是 destOut 没按组合成造成的假象。" : "没通过：\n  " + failures.joined(separator: "\n  "))
let text = report.joined(separator: "\n")
print(text)
try? text.write(to: output.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
exit(failures.isEmpty ? 0 : 1)
