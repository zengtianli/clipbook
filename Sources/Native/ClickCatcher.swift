import AppKit
import SwiftUI

/// 卡片点选用 AppKit 收鼠标事件：拿得到修饰键与连击数，且 acceptsFirstMouse —— 窗口不在前台时第一下点击也算选中，
/// 不像 SwiftUI TapGesture 那样第一下只激活窗口。右键在取菜单前更新卡片选择。
struct ClickCatcher: NSViewRepresentable {
    let onClick: (NSEvent.ModifierFlags, Int) -> Void
    var onKey: ((NSEvent) -> Bool)? = nil
    /// 从这张卡片拖出去时带走的东西（nil = 拖不了）；拖动开始、结束时告诉网格。
    var dragObjects: (() -> [NSPasteboardWriting]?)? = nil
    var onDrag: ((Bool) -> Void)? = nil
    var isSelected: (() -> Bool)? = nil
    var contextMenu: (() -> NSMenu)? = nil
    var accessibilityLabel: String = String(localized: "选择记录")

    func makeNSView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.onClick = onClick
        v.onKey = onKey
        v.dragObjects = dragObjects; v.onDrag = onDrag
        v.isSelected = isSelected; v.contextMenu = contextMenu
        v.setAccessibilityElement(true)
        v.setAccessibilityRole(.button)
        v.setAccessibilityLabel(accessibilityLabel)
        return v
    }

    func updateNSView(_ v: CatcherView, context: Context) {
        v.onClick = onClick; v.onKey = onKey
        v.dragObjects = dragObjects; v.onDrag = onDrag
        v.isSelected = isSelected; v.contextMenu = contextMenu
        v.setAccessibilityLabel(accessibilityLabel)
    }

    final class CatcherView: NSView, NSDraggingSource {
        var onClick: ((NSEvent.ModifierFlags, Int) -> Void)?
        var onKey: ((NSEvent) -> Bool)?
        var dragObjects: (() -> [NSPasteboardWriting]?)?
        var onDrag: ((Bool) -> Void)?
        var isSelected: (() -> Bool)?
        var contextMenu: (() -> NSMenu)?
        private var deferredClick = false
        private var downAt: NSPoint?
        private var dragging = false
        override func keyDown(with event: NSEvent) {
            if onKey?(event) != true { super.keyDown(with: event) }
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var acceptsFirstResponder: Bool { true }
        override func accessibilityPerformPress() -> Bool {
            onClick?([], 1)
            return onClick != nil
        }
        override func menu(for event: NSEvent) -> NSMenu? {
            window?.makeFirstResponder(GridKeyboard.Responder.find(in: window?.contentView) ?? self)
            return contextMenu?()
        }

        override func rightMouseDown(with event: NSEvent) {
            if let menu = menu(for: event) { NSMenu.popUpContextMenu(menu, with: event, for: self) }
            else { super.rightMouseDown(with: event) }
        }

        override func mouseDown(with event: NSEvent) {
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if flags == [.control], let menu = menu(for: event) {
                NSMenu.popUpContextMenu(menu, with: event, for: self)
                return
            }
            downAt = event.locationInWindow
            window?.makeFirstResponder(GridKeyboard.Responder.find(in: window?.contentView) ?? self)
            deferredClick = event.clickCount == 1 && flags.isEmpty && isSelected?() == true
            if !deferredClick { onClick?(flags, event.clickCount) }
        }

        /// 拖出去（本人 2026-11-27 定）：按住卡片挪过 4 点就开始拖，带走的东西和复制同一份；所选几条一起拖。
        override func mouseDragged(with event: NSEvent) {
            guard !dragging, let start = downAt, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4,
                  let objects = dragObjects?(), !objects.isEmpty else { return }
            dragging = true
            let origin = convert(event.locationInWindow, from: nil)
            let items = objects.enumerated().map { index, object -> NSDraggingItem in
                let item = NSDraggingItem(pasteboardWriter: object)
                let image = Self.dragImage(object)
                item.setDraggingFrame(NSRect(x: origin.x - image.size.width / 2 + CGFloat(index * 6), y: origin.y - image.size.height / 2 - CGFloat(index * 6),
                                             width: image.size.width, height: image.size.height), contents: image)
                return item
            }
            onDrag?(true)
            beginDraggingSession(with: items, event: event, source: self)
        }

        override func mouseUp(with event: NSEvent) {
            if deferredClick && !dragging { onClick?([], 1) }
            downAt = nil; deferredClick = false
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            .copy
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            dragging = false; downAt = nil; deferredClick = false
            onDrag?(false)
        }

        /// 拖动时手指下面那张小图：图片是缩略图，文件是它的图标，文字是一张写着开头几个字的小卡片。
        static func dragImage(_ object: NSPasteboardWriting) -> NSImage {
            if let url = object as? NSURL, let path = url.path {
                let icon = NSWorkspace.shared.icon(forFile: path); icon.size = NSSize(width: 48, height: 48); return icon
            }
            if let entry = object as? NSPasteboardItem {
                if let data = entry.data(forType: .png), let image = NSImage(data: data), image.size.width > 0 {
                    let scale = min(1, 120 / max(image.size.width, image.size.height))
                    image.size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
                    return image
                }
                if let text = entry.string(forType: .string) { return snippet(text) }
            }
            return NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil) ?? NSImage()
        }

        static func snippet(_ text: String) -> NSImage {
            let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
            let shown = line.count > 28 ? String(line.prefix(28)) + "…" : line
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor]
            let width = min(240, (shown as NSString).size(withAttributes: attrs).width + 20)
            return NSImage(size: NSSize(width: width, height: 30), flipped: false) { rect in
                NSColor.controlBackgroundColor.setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7).fill()
                NSColor.separatorColor.setStroke()
                NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7).stroke()
                (shown as NSString).draw(at: NSPoint(x: 10, y: 8), withAttributes: attrs)
                return true
            }
        }
    }
}

/// A stable grid responder survives lazy card recycling when keyboard navigation scrolls.
struct GridKeyboard: NSViewRepresentable {
    let onKey: (NSEvent) -> Bool
    /// 菜单里交给网格的几件（全选、撤销、快速查看）：网格有焦点时才接，文本框有焦点时照旧归文本框。
    var onCommand: ((AppModel.GridCommand, NSWindow?) -> Void)? = nil
    var canCommand: ((AppModel.GridCommand) -> Bool)? = nil
    func makeNSView(context: Context) -> Responder {
        let view = Responder(); view.onKey = onKey; view.onCommand = onCommand; view.canCommand = canCommand
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.setAccessibilityLabel(String(localized: "剪贴板网格，方向键选择，Shift 扩选，空格快速查看，Return 粘贴"))
        return view
    }
    func updateNSView(_ view: Responder, context: Context) { view.onKey = onKey; view.onCommand = onCommand; view.canCommand = canCommand }
    final class Responder: NSView, NSMenuItemValidation {
        var onKey: ((NSEvent) -> Bool)?
        var onCommand: ((AppModel.GridCommand, NSWindow?) -> Void)?
        var canCommand: ((AppModel.GridCommand) -> Bool)?
        override var acceptsFirstResponder: Bool { true }
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 48, event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
                if event.modifierFlags.contains(.shift) { window?.selectPreviousKeyView(nil) }
                else { window?.selectNextKeyView(nil) }
                return
            }
            if onKey?(event) != true { super.keyDown(with: event) }
        }
        override func selectAll(_ sender: Any?) { onCommand?(.selectAll, window) }
        @objc func undo(_ sender: Any?) { onCommand?(.undo, window) }
        @objc func toggleQuickLook(_ sender: Any?) { onCommand?(.quickLook, window) }
        func validateMenuItem(_ item: NSMenuItem) -> Bool {
            switch item.action {
            case #selector(selectAll(_:)): return canCommand?(.selectAll) ?? false
            case #selector(undo(_:)): return canCommand?(.undo) ?? false
            case #selector(toggleQuickLook(_:)): return canCommand?(.quickLook) ?? false
            default: return true
            }
        }
        static func find(in view: NSView?) -> Responder? {
            guard let view else { return nil }
            if let target = view as? Responder { return target }
            return view.subviews.lazy.compactMap { find(in: $0) }.first
        }
    }
}
