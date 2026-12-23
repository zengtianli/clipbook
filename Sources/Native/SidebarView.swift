import SwiftUI

struct SidebarView: View {
    @ObservedObject var model: AppModel
    @State private var newCollection = false
    @State private var editing: Collection?

    var body: some View {
        List(selection: Binding(get: { Optional(model.sidebar) }, set: { if let v = $0 { model.sidebar = v } })) {
            Section {
                row(String(localized: "全部"), "tray.full", model.totalAll, .all)
                row(String(localized: "置顶"), "pin", model.kindCounts.values.reduce(0, +) > 0 ? (try? model.store.count(.init(pinnedOnly: true))) ?? 0 : 0, .pinned)
            }
            Section("类型") {
                ForEach(ClipItem.Kind.allCases) { k in
                    if let n = model.kindCounts[k], n > 0 { row(L10n.display(k.label), k.symbol, n, .kind(k)) }
                }
            }
            Section("来源") {
                ForEach(model.appCounts) { a in
                    HStack(spacing: 6) {
                        Image(nsImage: model.appIcon(bundle: a.bundle)).resizable().frame(width: 16, height: 16)
                        Text(a.name).lineLimit(1)
                        Spacer()
                        Text("\(a.count)").foregroundStyle(.secondary).font(.caption).monospacedDigit()
                    }
                    .tag(SidebarSelection.app(a.bundle))
                }
            }
            Section {
                ForEach(model.collections) { c in
                    HStack(spacing: 6) {
                        Image(systemName: c.icon).foregroundStyle(Color(hex: c.color)).frame(width: 16)
                        Text(c.name).lineLimit(1)
                        Spacer()
                        Text("\(model.collectionCounts[c.id] ?? 0)").foregroundStyle(.secondary).font(.caption).monospacedDigit()
                    }
                    .tag(SidebarSelection.collection(c.id))
                    .onDrop(of: ClipDrop.types, delegate: CollectionDrop(model: model, collectionID: c.id))
                    .contextMenu {
                        Button("编辑…") { editing = c }
                        Button("上移") { model.moveCollection(c.id, by: -1) }
                        Button("下移") { model.moveCollection(c.id, by: 1) }
                        Divider()
                        Button("删除收藏夹", role: .destructive) { model.deleteCollection(c.id) }
                    }
                }
                Button { newCollection = true } label: { Label("新建收藏夹", systemImage: "plus") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityIdentifier("newCollection")
            } header: { Text("收藏夹") }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                Button { AppDelegate.shared.showSettings() } label: {
                    Label("设置…", systemImage: "gearshape")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("sidebarSettings")
            }
            .background(.bar)
        }
        .sheet(isPresented: $newCollection) { CollectionEditor(model: model, collection: nil) }
        .sheet(item: $editing) { c in CollectionEditor(model: model, collection: c) }
    }

    private func kindColor(_ selection: SidebarSelection) -> Color {
        if case .kind(let kind) = selection, kind.groupColor != .clear { return kind.groupColor }
        return .primary
    }

    private func row(_ label: String, _ symbol: String, _ count: Int, _ sel: SidebarSelection) -> some View {
        HStack {
            Label { Text(label) } icon: { Image(systemName: symbol).foregroundStyle(kindColor(sel)) }
            Spacer()
            Text("\(count)").foregroundStyle(.secondary).font(.caption).monospacedDigit()
        }
        .tag(sel)
    }
}

/// 新建 / 编辑收藏夹：名字、图标、颜色
struct CollectionEditor: View {
    @ObservedObject var model: AppModel
    let collection: Collection?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var icon = "folder"
    @State private var color = "#2563eb"

    static let icons = CollectionStyle.icons
    static let colors = CollectionStyle.colors

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(collection == nil ? String(localized: "新建收藏夹") : String(localized: "编辑收藏夹")).font(.headline)
            TextField("名字", text: $name).accessibilityIdentifier("collectionName")
            // 16 个图标一行放不下 440 宽；HStack 会撑破 frame 再被居中裁掉（2026-09-05 实测左边被切）—— 用自适应网格换行
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 30), spacing: 6)], spacing: 6) {
                ForEach(Self.icons, id: \.self) { i in
                    Button { icon = i } label: { Image(systemName: i).frame(width: 30, height: 26) }
                        .buttonStyle(.plain).accessibilityLabel("图标 \(i)")
                        .background(i == icon ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                }
            }
            HStack(spacing: 8) {
                ForEach(Self.colors, id: \.self) { c in
                    Button { color = c } label: { Circle().fill(Color(hex: c)).frame(width: 18, height: 18) }
                        .buttonStyle(.plain).accessibilityLabel("颜色 \(c)")
                        .overlay(Circle().stroke(Color.primary, lineWidth: c == color ? 2 : 0))
                }
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("cancelCollection")
                Button(collection == nil ? String(localized: "新建") : String(localized: "保存")) {
                    let n = name.trimmingCharacters(in: .whitespaces)
                    guard !n.isEmpty else { return }
                    if var c = collection { c.name = n; c.icon = icon; c.color = color; model.updateCollection(c) }
                    else { _ = model.createCollection(name: n, color: color, icon: icon) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("createCollection")
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(18).frame(width: 460)
        .onAppear { if let c = collection { name = c.name; icon = c.icon; color = c.color } }
    }
}

private struct CollectionDrop: DropDelegate {
    let model: AppModel
    let collectionID: Int64

    func validateDrop(info: DropInfo) -> Bool { model.draggingOut }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .copy) }
    func performDrop(info: DropInfo) -> Bool { model.addDraggedItems(to: collectionID) }
}
