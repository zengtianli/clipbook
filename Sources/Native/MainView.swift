import SwiftUI

/// 三栏：左筛 / 中挑 / 右改
struct MainView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var settings = AppSettings.shared
    let hideWindow: () -> Void
    @AppStorage("split.clip.library.detail.collapsed", store: AppPreferences.defaults) private var detailCollapsed = false
    var body: some View {
        SplitPane(key: "clip.library.sidebar", minWidth: 180, idealWidth: 210,
                  maxWidth: .greatestFiniteMagnitude, otherMinWidth: detailCollapsed ? 450 : 767) {
            SidebarView(model: model)
        } trailing: {
            SplitPane(key: "clip.library.detail", edge: .trailing, minWidth: 320, idealWidth: 400,
                      maxWidth: .greatestFiniteMagnitude, otherMinWidth: 447) {
                GridPane(model: model, hideWindow: hideWindow)
            } trailing: {
                DetailPane(model: model, hideWindow: hideWindow)
            }
        }
        .defaultAppStorage(AppPreferences.defaults)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.updateAccessibility()
        }
        .task { LaneSignal.applyWindowFrame() }
        .task(id: model.items.isEmpty) {
            guard !model.items.isEmpty else { return }
            // Exposing the window to AX can trigger layout. Finish SwiftUI's first pass before ordering it.
            await Task.yield()
            guard !Task.isCancelled else { return }
            LaneSignal.ready("library")
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                if ProductIdentity.backgroundPreview { Text("演示数据").font(.caption).foregroundStyle(.secondary) }
            }
            ToolbarItem(placement: .automatic) {
                if settingsPaused { Label("已暂停记录", systemImage: "pause.circle").foregroundStyle(.orange) }
            }
            ToolbarItem(placement: .automatic) {
                if let n = model.notice { Text(L10n.display(n)).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
            }
            ToolbarItem(placement: .automatic) {
                Button { AppDelegate.shared.showSettings() } label: { Label("设置", systemImage: "gearshape") }
                    .help("设置").accessibilityIdentifier("toolbarSettings")
            }
        }
        .onChange(of: model.notice) { _, n in
            guard n != nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if model.notice == n { model.notice = nil } }
        }
    }

    private var settingsPaused: Bool { settings.paused }
}
