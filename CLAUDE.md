# CLAUDE.md — Clip · 剪贴板（组件 clipbook，Mac 版）

原生 Mac 剪贴板库（替代 Deck；公开发行本地版与源码，见 project.yaml `sop.product`），**PastePal 形态**（本人 2026-09-05 否掉第一版的 Maccy 式小面板）：菜单栏常驻，点图标开主窗口——左栏筛（类型 / 来源 app / 收藏夹）、中栏自适应网格多选、右栏直接改。
**全 Swift 原生，无 SPM / 无后端进程。** 默认仅抓链接页面标题（可关）；可选 iCloud 历史归档（XcodeGen 构建）。
正常独立应用（`LSUIElement=false` + `.regular`，有 Dock / ⌘Tab）：启动开主窗口，菜单栏按钮只是附加入口。

## 快捷键必须可配置，默认不绑定（本人纠正）

- `ClipShortcuts.defaultBindings` 必须为空（“不要默认设置”不等于没有快捷键功能）；设置页可录制、清除，每一项都能选应用内/全局。只有用户明确保存的全局绑定才注册，失败不自动换键。系统应用内菜单自带 ⌘F 查找、⌘S 保存，用户录下的组合优先。
- **⌘⇧V 是用户 Keyboard Maestro 的宏，永远别在测试里按。** 主菜单的 ⌘C/⌘V/⌘A/⌘Z 属于系统文本编辑，不注册全局键。
- ⌘C 在 Clip 内复制多条所选（`ClipCopy`：文本选区优先，否则按显示顺序写入全部所选）；可录应用内 ⌘C，不进默认全局绑定。
- 测试用独立 UserDefaults suite 和数据目录，绝不往用户偏好写测试组合。
- 复制提示音（本人 2026-09-07：「所有的复制都有声音……不在 clip 里复制也有声音」）：Clip 运行时任何 App 里的复制都响，与「记录开关 / 忽略应用」无关；`clip copy` 不响。改 Watcher / `CopyFeedback` 时别把外部复制的声音收窄。

## 照苹果的直觉来（本人 2026-11-27 定，五件都按推荐）

依据 `~/Apps/docs/owner-standard.md` 第 6 条；样板 `docs/直觉操作-方案.html`。网格有焦点时的按键只走 `AppModel.gridKey`（自检 `GestureSelfTest` 也驱动它）。
- **空格**快速查看：共享 `Sources/Shared/QuickPreview.swift`（`chapter copies lifecycle --preview`）；看什么在 `AppModel.previewItems(for:)`，面板开着时的键在 `previewKey`。链接不联网加载。
- **回车、双击**贴到前一个 App（`pasteSelection`）；⌘C 只复制。无辅助功能授权时按界面提示复制并切回，手动 ⌘V。开窗在当前筛选内选择最新非置顶条目。
- **⌫ / ⌘⌫ / 向前删除**直接删、不弹框，各入口一样：`ClipStore.moveToTrash` 挪进 `trash` 表；底栏「撤销」和 ⌘Z 都撤（置顶、合并、加入收藏夹、转换也进撤销栈）；下次启动 `purgeTrash()` 清空。`clip delete` 同样进废纸篓（`clip trash` / `clip undelete`）。淘汰、`clear` 直接删；「清空历史」仍先弹确认框（“清空”只能点、不给回车）。
- **⌘A / ⌘Z / ⌘Y** 是编辑菜单标准动作，由 `GridKeyboard.Responder` 接，文本框有焦点时归文本框；**⌘F** 是「查找…」。空格、⌫、回车**不能**放进菜单的按键（会盖过文本框里打字），只在网格 keyDown 里接。用户录的组合键优先。
- **拖出去 / 拖进来**：拖动源 `ClickCatcher.CatcherView`，带的与复制同一份；拖进与 `clip add --file` 都走 `PasteboardWatcher.capture`。卡片拖到左栏收藏夹走同一条加入和撤销路径。
- 只含一个图片文件的记录显示图，仍记文件、不转存。
- 图里的字（2026-12-22）：`ImageText.swift` 在后台子进程 `clip index-images` 里认，常驻进程不加载 Vision；结果在 `image_text` 表，不上传。搜索按空格拆词、都要有。

## 构建 / 装机

```bash
cd ~/Apps/clip/mac
git commit …      # 先提交（CFBundleVersion = commit 数）
./build.sh        # → build-cloud.sh → XcodeGen/Release → --selftest → 签名等级检查 → 装 /Applications/Clip.app
open -a "Clip"
```

- 签名只有一种：`Developer ID Application: tianli Zeng (B9LJH93LA4)` + hardened runtime + 安全时间戳（本人 2026-10-09 纠正；CloudKit 也要它）。不用 Apple Development、不用 adhoc，`build-cloud.sh` 没有别的签法可退；判据共享的 `macapp/distribution_grade.py`。
- 本机直接装这份签名构建、不公证（本人 2026-10-20）。给别人的包（dmg、brew、更新源、TestFlight）由 appship 对副本公证装订，`spctl` 读到 `Notarized Developer ID` 才发：`appship ship --app clipbook --channels dmg,brew,feed`。
- 描述文件用 Developer ID 直接分发那种（`Clip Developer ID`，无设备清单，推送环境 `production`），`scripts/developer-id-profile.py` 构建前放到本机。**带设备清单的 “Mac Team Provisioning Profile” 已废弃，不是修法。**
- 证书在 Mini 的登录钥匙串，签名、公证、装机都在 Mini 本机登录会话里做，不派 Air（纯 SSH 里 codesign 报 errSecInternalComponent）。`./build.sh --build-only` 出已签名、未公证的包，`--install-only` 把同一提交的包装机。经过见 `handoffs/mini-device-profile-20261009.md`。

## iOS / iCloud（2026-09-09）

- iOS 客户端 `/Users/tianli/Apps/clip/ios`，容器 `iCloud.cyou.tianli.clip`。`Sources/Native/PocketLibrary.swift` 是指向 iOS `Shared/ClipLibrary.swift` 的相对软链，构建 Mac 须同时检出家族 iOS 源树。
- `MacClipSync` 按需初始化，未开启不建 store、不做云请求。ClipStore 仍是主库；归档在 Clipbook/CloudLibrary-Production（旧的 Clipbook/CloudLibrary 原样保留）。
- 文件路径不上传、富文本降纯文本；不声称编辑/删除/收藏完整双向镜像。保持 bundle ID、可执行名、数据路径与用户快捷键不变。

## 一条数据的路

`PasteboardWatcher`（0.25s 轮询）→ `extract()` 纯函数（**文件 > 文本(带 RTF) > 图片**，跳过 Concealed/Transient 与忽略名单）
→ `Classifier.kind(of:)`（link / color / code / text，**抓取、编辑保存、Deck 导入共用的唯一判据**）
→ `ClipStore.ingest`（SHA256 去重：命中 = 顶上不新增；PNG/RTF 落 blobs/）→ `AppModel.reload` → 三栏。
- 例外（本人 2026-11-27：“微信里复制的是一个路径，不是图片”）：只有一个图片文件且在 app 自己的临时地盘的，按图片入库（`PasteboardWatcher.standInImage` / `isAppPrivate`）；其余（访达复制的、多个文件、照片图库的等）仍是文件。
- 粘贴：写剪贴板 → 收窗口 → `yieldActivation` + `activate(from:)` 切回上一个前台 app → 授权了辅助功能才 CGEvent ⌘V。

## 硬约束

- 网格方向键与 Shift 扩选由 `GridKeyboard.Responder` 接，不让会被 LazyVGrid 回收的卡片持有焦点；不用全局监视器抢方向键。
- 隐藏主窗口走 `hideWindow()`。图片用 ImageIO 按预览尺寸解码 + 有界缓存。
- 卡片点选走 AppKit `ClickCatcher`，不用 SwiftUI TapGesture。agent 不用 osascript 驱动界面，走 `clip` 命令行。
- 手搓 NSApplication **必须装主菜单**，否则文本框 ⌘V 不工作。
- Deck 更早的图只剩 preview_data 缩略，导入器回退用缩略，别丢。首次启动自动导 Deck（只读，拷到临时目录再开）。
- 密码管理器条目（`org.nspasteboard.ConcealedType`）永不入库。
- 数据在 `~/Library/Application Support/Clipbook/`（`CLIPBOOK_HOME` 覆盖）。

## 命令行 `clip`（给 agent）

`clip` 是同一个已签名可执行文件的命令模式（`Contents/Resources/bin/clip → ../../MacOS/Clipbook`），`Boot.main` 在创建 NSApplication 前分流到 `ClipCLI`。`scripts/install-cli.py` 建 `~/.local/bin/clip`，build.sh 装机后自动调。
- 业务只有一份：校验在 `ClipActions.swift`，不在 ClipCLI 里另写规则。界面功能 ↔ 命令登记在 `project.yaml` 的 `sop.agent_cli`，加界面功能时补一行；`human` 只给真人才能做的，命令够不到的一律 `missing`。
- 读命令用 `ClipStore(home:readOnly:true)`：不建库、不迁移、不写偏好。`cloud status/list/show` 经 `ClipLibrary.openReadOnly(home:)`，列表用手机端同一个 `ClipLibrary.list`，**绝不再开一个同步容器、不在 Mac 端另写列表规则**。
- 只有运行中的 App 能做的，命令只发请求、App 用窗口同一段代码执行、结果回读：`cloud push|on|off`（要 `--yes`，未运行退出 4）、`cloud favorite|unfavorite|delete`（只改同步历史）、`config sync`、全局键注册。`settings set launchAtLogin`、`update install --yes` 在隔离运行里退出 4，测试只走 `--dry-run` 与拒绝路径。
- 写命令后发 `ClipSignal`，运行中的 App reload；`Paster.write` 带 `org.nspasteboard.source`，Watcher 见到就跳过。
- 退出码 0/1/2/3/4/5（成功/运行错误/参数或缺 --yes/不存在/需运行中或已安装的 App/被占用）；删除、清空、删收藏夹要 `--yes`。`copy` 改写用户剪贴板，验证只在 `CLIPBOOK_BACKGROUND=1` + 隔离 home/suite 的命名剪贴板上做。
- `clip shortcut list|set|scope|clear`：只有明确给出动作和组合键才写入，没有任何命令替用户挑键；写明 `--scope global` 才是全局键。「弹出菜单栏面板」全局键是 `ClipPanelKey`（默认 ⌃⌥V，名字 `menuBarPanel`），不属于 `ClipAction`，默认不绑定与 `clear --all` 都不涉及它。
- 辅助功能是否授权、全局键是否注册成功、iCloud 实时状态由运行中的 App 写进数据目录 `runtime-state.json`（`ClipRuntimePublisher`），命令只读它，不要改成在命令里直接查（查到的是终端的授权）。窗口控件不要用只在 `onAppear` 读一次的 `@State` 存设置值。
- `add`、`trash`、`undelete` 由 `AppCommands` 登记，`clip manifest --json` 可查看，参数和响应继续用 Clip 的现有格式。
- `Sources/Shared/` 是 `swift-shared` 的逐字节副本（`chapter copies lifecycle --platform mac --target-source-dir Sources/Shared [--check]`），不手改。更新渠道只有 `ClipUpdates.source`，配置键清单只有 `ClipPortableConfiguration.keys`；`clip config` 保留自己的实现。
- `clip start` 后台启动（不出窗、不抢焦点）；`clip quit` 只退用这个数据目录的实例。隔离后台实例不进 Dock、不上屏。

## 怎么验

- `--selftest`：只驱动生产函数，含 `CLISelfTest`、快捷键与记录偏好；Deck 导入用 Deck 表结构的夹具库。
- `bash tests/test-cli.sh <App>`：包内真实入口，核对通用剪贴板未变。
- `bash tests/test-runtime.sh <App>`：运行中的 App 一侧（约 45 秒，手动跑，会真的向系统注册全局键），装机后对 `/Applications/Clip.app` 跑一遍。
- `bash tests/test-start.sh <App>`：`clip start` / `quit`；只对装好的 `/Applications/Clip.app` 跑，已有 Clip 在运行时退出 75。

## 自动化入口

`clipbook://show[?q=关键词]` · `hide` · `toggle` · `settings`。外部 URL 经 `application(_:open:)` 接收，窗口就绪前排队，不能等到 `didFinishLaunching` 才注册。改后用已打包 .app 验冷启动 `show?q`、运行中 show/settings、hide→toggle，经 CUA 核对（selftest 不覆盖 LaunchServices；`handoffs/url-open-fix.md`）。
UI 自动化验收：按钮有 `accessibilityIdentifier`（save、copy、paste 等，清单见 notes）。

产品家族入口：/Users/tianli/Apps/clip/README.md。

历史经过、事故与长例子见 docs/notes-agent.md，动某一块之前先 grep 它。
