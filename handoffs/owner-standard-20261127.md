# Clip · 剪贴板（Mac）：按本人的标准过一遍（2026-11-27 盘点）

> 依据 ~/Apps/docs/owner-standard.md，做法 ~/Apps/docs/list-pages.md。这份是盘点和方案，代码还没动。各款的先后和共用的先做什么，看 ~/Apps/docs/owner-standard-plan.md。

行号一律按提交 586f395（盘点时的 HEAD）。盘点途中另一个会话 `clip-e0`（ListAgents 里 `clip-e0 [cd22d3]`，当时 busy）正在改这款，工作区里 `Sources/ClipbookApp.swift`、`Sources/Native/AppModel.swift`、`ClickCatcher.swift`、`Paster.swift`、`Store.swift`、`build-cloud.sh`、`Localizable.xcstrings` 有未提交改动，另有未跟踪的 `Sources/Shared/QuickPreview.swift`；`~/Dev/tools/dev/lib/tools/macapp/swift-shared/` 下 `QuickPreview.swift`（新）、`vendor-lifecycle.py`（加 `--preview`）、`BatchList.swift` 也在改。这些文件工作区里的行号已经和下面不一样了。

## 结论

要改几处。三栏、多选、批量、设置、命令行都齐；差在系统键和手势（空格、⌫、⌘A、⌘Z、⌘F、拖放）和“取一条贴回去”的下数。其中样板页 `docs/直觉操作-方案.html` 里的五件本人 2026-11-27 已经定了，`clip-e0` 正在做（下面标“在途”）；剩下的是开窗后第一下拿到哪条、复制会挪卡片、右栏草稿、分栏记忆、颜色这些，样板没覆盖。

## 这款有哪些页

| 页 | 本人在这页定什么 | 一次多少条（怎么量的） | 最常做的事现在要几下（按 586f395） | 源文件 |
|---|---|---|---|---|
| 主窗口 · 中栏记录网格（顶部批量条、底部搜索与翻页） | 取哪一条贴回正在用的 App；偶尔删、置顶、合并、归收藏夹。是取用的库，不是要逐条定的队列，最像访达图标视图 / 照片 | 4207 条（`clip status --json` 的 `data.total`，2026-11-27 06:32Z 读数；库还在长）；文本 2923、图片 615、富文本 235、文件 192、链接 191、代码 49、颜色 0，置顶 5（`clip stats --json`）；每页 120 条（`AppModel.swift:38`）共 36 页；默认 1380×760、卡高 150 估一屏约 16 张（估的，没上屏数） | 贴回去，键盘：开窗（本人录的全局 ⌃⇧⌘V）→ 方向键从上次选中的那张挪到目标 → 回车（只复制，`AppModel.swift:209`）→ ⌘W 或 ⌃⇧⌘V 收窗 → 在原 App 按 ⌘V，至少 4 下另加方向键。鼠标：单击卡片 → 右栏底部“粘贴”（或右键 → 粘贴到 X），2 下；但本机 Clip 没有辅助功能授权（`clip status --json` 的 `permissions.accessibility.trusted` 为 false，由运行中的 App 报告），所以只会复制并切回，还得自己按 ⌘V。删一条：右键 → 删除 → 确认框点“删除”，3 下，键盘走不完，撤不回。看一张图的原样：没有办法 | `Sources/Native/GridView.swift`；选择与按键 `AppModel.swift:187–227`、`ClickCatcher.swift` |
| 主窗口 · 左栏筛选（全部 / 置顶 / 类型 / 来源 / 收藏夹） | 看哪一类；建、改、排、删收藏夹 | 固定 2 行 + 类型 6 行（颜色 0 条不显示）+ 来源只列前 12 个（真实 66 个，`SidebarView.swift:20`）+ 收藏夹 0 个 | 换筛选 1 下 | `Sources/Native/SidebarView.swift` |
| 主窗口 · 右栏详情（看、改标题和正文、转换、另存、导出、复制、粘贴） | 这一条改成什么、存不存、贴不贴 | 一次 1 条（多选时只显示“已选 N 条”） | 改一段字再存：改 → 点“保存”或 ⌘S（⌘S 是本人自己录的应用内键，默认没有）；没存就点别的卡片，改的字没了 | `Sources/Native/DetailView.swift` |
| 设置窗口（通用 / iCloud / 快捷键） | 记录规则、忽略哪些 App、复制声音、iCloud 归档、各动作的键 | 通用页 6 节（`SettingsView.swift:38–103`）；忽略名单 0 个；快捷键 12 个动作（`Shortcuts.swift:6`），本人录了 5 个（toggleWindow ⌃⇧⌘V 全局、settings ⌘,、search ⌘F、save ⌘S、closeWindow ⌘W，`clip shortcut list --json`） | 每项就地改、自动保存；快捷键行内点一下录制。没有问题 | `SettingsView.swift`；快捷键页 `Shortcuts.swift:359`；iCloud 页 `MacClipSync.swift:166` |
| 配置与更新窗口（共享） | 配置的 iCloud、导出导入、更新选项、菜单栏面板全局键（默认 ⌃⌥V，已注册） | 共享窗口 | 共享模块，不在这款里评 | `Sources/Shared/AppLifecycleUI.swift`（swift-shared 副本） |
| 新建 / 编辑收藏夹（弹出的表单） | 名字、图标、颜色 | 1 个 | 填名字、点图标、点颜色、点“新建”，4 下；回车不提交，也没有“取消” | `SidebarView.swift:81–128` |
| 菜单栏图标与右键菜单 | 开不开主窗口、暂停记录、退出 | 左键开关主窗口；右键 5 项加共享三项 | 左键 1 下开窗；暂停右键 2 下。没有问题 | `Sources/ClipbookApp.swift:331–372` |

## 要改的

按先后排。“在途”是 `clip-e0` 正在按本人 11-27 的决定做的，接手时核对做全没有，不重做。

### 1. 空格快速查看（在途）
根 6（本人 2026-11-27 点名）· 高 · 中栏网格
- 现在：网格按键只认 `[123,124,125,126,115,119,116,121,36,76,53]`（`AppModel.swift:207`），没有空格（49）；按空格落到 `NSView.keyDown`，嘟一声。全仓没有 QLPreviewPanel。看截图原样只能在右栏缩小看（按 1600 像素解码，`DetailView.swift:99`）或“导出…”。
- 改成：空格（和 ⌘Y）开合系统快速查看，预览所选；开着时方向键换一条、预览跟着；再按空格或 Esc 关；多选时全部可翻。图片给 `store.blobURL`（`Store.swift:463`，库里 615 个 `.png`），富文本给 `store.rtfURL`（`:464`，235 个 `.rtf`），文件给 `item.filePaths`，文字/代码/链接写临时页（链接本人定“标题 + 地址”，不联网），颜色一块色；从“照片”复制来的图片文件本人定“仍记文件，卡片显示图、空格看原片”。
- 在途：`clip-e0` 已从 Sift（`~/Apps/sift/Sources/SearchWindowController.swift:1216` 起的 `toggleQuickLook` 与数据源）抽出共享 `swift-shared/QuickPreview.swift`，`vendor-lifecycle.py --preview` 下发，`build-cloud.sh:42` 加了 `--preview`；`AppModel` 里加 `previewItems`、`toggleQuickLook`，主菜单加“快速查看 ⌘Y”。接手核对：自检并入 `QuickPreview.selfTest()`；Sift、CaseSift（`~/Apps/case-tools/casesift/Sources/PreviewPane.swift`、`MainWindowController.swift`）以后换到共享模块。
- 共享模块：`QuickPreview.swift`（新，未提交）· 工作量 中

### 2. 回车、双击 = 贴回原 App（在途，另有两处没覆盖）
根 1 ＋ 功能表“在那一行上直接办” · 高 · 中栏网格 / 右栏
- 现在：回车 = `copySelection()`（`AppModel.swift:209`），双击 = `model.copy(item)`（`GridView.swift:19`），窗口都不收；真正的“粘贴”在右栏最底下（`DetailView.swift:181`）；“粘贴所选记录”默认没键（`Shortcuts.swift:147`），本人也没录；多选时这个动作什么都不做（`ClipbookApp.swift:405` 只认 `model.detail`）。
- 改成（本人 11-27 定）：回车和双击 = 把所选贴到打开 Clip 之前那个 App 并收窗，一条走 `AppModel.paste`（`:268`），几条先按复制的规矩并成一份再贴；⌘C 仍只复制。
- 在途：`AppModel.pasteSelection()` 已写。接手核对还要改的文案：`README.md:39`（“Return 复制所选记录”）、`DetailView.swift:23`（“单击选中，双击复制”）、`ClickCatcher.swift:57` 网格的辅助功能说明（“Return 复制”）、`handoffs/keyboard-memory.md` 第 5 行。
- 这一条没覆盖、要另做：卡片上鼠标移上去出“贴 / 复制 / 置顶”小按钮（一下办完、不用去右栏）——要不要由本人在样板里看过再定。
- 共享模块：无 · 工作量 小

### 3. ⌫ 删除不弹框、⌘Z 能撤、办完说结果（在途，撤销范围要核）
根 6 ＋ 功能表“办完说结果，能撤销” · 高 · 中栏网格
- 现在：⌫（51）不在键表里（`AppModel.swift:207`）；快捷键设置要求至少带 ⌘⌃⌥（`Shortcuts.swift:90`），所以本人连单按 ⌫ 都录不上。删除只能走右键、批量条或右栏“…”，每次弹确认框，两个按钮的键都被清空（`ClipbookApp.swift:561`），回车、Esc 都不管用；文案写明“无法撤销”（`:559`）；`Store.delete` 直接 DELETE 并删图片和 RTF 文件（`Store.swift:261–271`）。“撤销”只发 `undo:` 给响应链（`ClipbookApp.swift:186–187`），删除、合并、置顶都撤不回。删完不说删了几条（`AppModel.swift:296–301` 不写 notice）。
- 改成（本人 11-27 定“⌫ 直接删、能撤，像访达的废纸篓”）：网格有焦点时 ⌫、⌘⌫、⌦ 删所选，不弹框，底部说“已删除 N 条 · 撤销”，⌘Z 撤回；文本框有焦点时 ⌫、⌘Z 仍归文本框（app 技能 `references/platforms.md:203`：作用于记录的命令只在列表有焦点时生效）。只有设置里的“清空历史”留确认框，并把回车 / Esc 还给它（`ClipbookApp.swift:547`）。
- 在途：`Store` 加了 `trash` 表、`moveToTrash` / `restoreFromTrash` / `purgeTrash`（下次启动清空才真删文件，删后又复制同内容的已处理并入）；`AppModel` 加 `undoSteps`、`undoOffer`、`deleteSelection`。接手核对：置顶、合并、加入收藏夹也进撤销（样板页写了“置顶、加入收藏夹也进撤销”）；`clip delete` 的输出带被删编号、加 `clip undelete <id>…`（样板页定的名字）和看废纸篓的读命令，登记进 `project.yaml` 的 `sop.agent_cli`；`clip delete --help`（`ClipCLI.swift:418`）里“不可撤销”改掉。
- 共享模块：提示条用本款已有的 `notice` 加撤销，或共享 `BatchToast`（swift-shared 原版 `BatchList.swift:230`；Docket 副本里是 186 行）；新命令走 `AppCommands`（见第 19 条）· 工作量 中

### 4. 开窗后第一下回车拿到的不是最新那条（新增）
根 1 · 中（回车改成“贴”以后变要紧）· 中栏网格
- 现在：列表排序是 `ORDER BY pinned DESC, created_at DESC`（`Store.swift:404`），本人有 5 条置顶，“全部”里刚复制的那条排第 6，中栏默认 3 列时在第二行最右。收窗时保留选择（`AppModel.swift:229–237`），重开后选中的还是上次那张（`reload` 只滤掉不在本页的，`:169`），`keyboardID` 也留着，方向键从上次的位置起步。回车改成“贴”以后，开窗直接回车贴进去的是上次选的那条。
- 改成（几版放进样板给本人定）：甲，开窗且没有搜索词时选中最新一条非置顶的，回车就贴它（Paste、PastePal 的做法）；乙，保留上次选择（现状，本人 9-08 那轮为“全局复制用保留的选择”留的，`handoffs/keyboard-memory.md` 第 7 行）。置顶的放法：一直排最前 / 只在“置顶”筛选里 / 顶上一条可收起的窄条。
- 共享模块：无 · 工作量 小

### 5. 自动粘贴没授权时，“粘贴”只是复制 + 切回，而且看不出来（新增）
根 1 · 中 · 右栏 / 中栏
- 现在：本机运行中的 Clip 报 `permissions.accessibility.trusted: false`（`clip status --json`）。`paste` 先 `hideWindow()`（`AppModel.swift:280`）再写提示“授权「辅助功能」后才会自动粘贴”（`:289`），窗口已经收了，本人看不到这句；系统授权框一辈子只弹一次（`:288`）。右栏按钮仍叫“粘贴”，只在鼠标悬停提示里写了要授权（`DetailView.swift:182`）。设置 → 通用 →“其他”里有“去授权…”（`SettingsView.swift:106–110`），但不在取用的路上。
- 改成：没授权时，右栏按钮和右键菜单项写成“复制并切回 X”，旁边一行“自动粘贴没开 · 去授权”；授权后恢复“粘贴”。回车贴的那条路同理。授权本身只有本人能点（见“要本人定的”）。
- 共享模块：无 · 工作量 小

### 6. ⌘A 在网格里全选（在途）
根 6 · 中 · 中栏网格
- 现在：编辑菜单“全选”发 `NSText.selectAll(_:)`（`ClipbookApp.swift:193`），网格的 `GridKeyboard.Responder` 不认（`ClickCatcher.swift:61–71`）；快捷键设置拒绝把 ⌘A 录给“全选当前页”（`Shortcuts.swift:92`）；唯一入口是批量条上的“全选本页”，批量条要先选两条才出现（`GridView.swift:12、62`）。
- 改成：文本框有焦点走文本框，网格有焦点全选本页（`AppModel.selectAll`，`:201`）。在途：`AppModel.gridCommand(.selectAll)` 已写。接手核对 `KeyboardMemorySelfTest` 里有这条回放。
- 共享模块：无 · 工作量 小

### 7. ⌘F 默认就有；⌘S 还没说（⌘F 在途）
根 6 ＋ 根 5 · 中 · 主窗口
- 现在：默认绑定是空表（`Shortcuts.swift:147`），“记录”菜单项不带键（`ClipbookApp.swift:198–201`）；本人这台能用是因为他自己录了 ⌘F、⌘S、⌘W。别人装上或换机没带配置就按不动。
- 改成：本人 11-27 定“系统标配、默认就有，不算自定义快捷键”，在途代码给主菜单加了“查找… ⌘F”“快速查看 ⌘Y”。⌘S（保存当前编辑）在不在这一类，代码和样板里都没见到，要问本人一句；定了同样做成菜单项自带的键，用户另录了键以用户的为准。`CLAUDE.md` 第 7–9 行“默认不绑定”要补一句“指全局键和自定义动作，系统标配的应用内键不在此列”。
- 共享模块：无 · 工作量 小

### 8. 搜索：打字进不去，进去了出不来
根 1 · 中 · 中栏底部搜索
- 现在：搜索框在中栏最底下（`GridView.swift:81–93`），没有回车和方向键处理；开窗后焦点在网格，直接打字被当成不认的键嘟一声（`AppModel.swift:207` 只认方向等键）；在框里打完字，↓ 和回车到不了结果，要按 Tab 或点卡片；Esc 只清选择，不清搜索词（`:208`）。
- 改成：网格有焦点时打字就进搜索（带上这个字）；框里 ↓ 把焦点交给第一张卡，回车 = 对第一条做回车的事（贴）；Esc 先清搜索词、再清选择。框留在底部还是挪到工具栏右上，样板里两版并排给本人看（系统 App 多在右上）。
- 共享模块：无 · 工作量 小

### 9. 拖出去、拖进来（在途）
根 6 ＋ 功能表“接住真实的东西” · 中 · 中栏网格 / 左栏收藏夹
- 现在：卡片拖不动，图片拖不进微信、访达，文字拖不进文档；拖到左栏收藏夹也不行；文件、图片、文字拖进窗口不会记一条。586f395 里没有任何拖放代码，`ClickCatcher` 只处理 mouseDown（`ClickCatcher.swift:43–46`）。
- 改成（本人 11-27 定“复制和拖出去给的是同一份东西”）：图片是原图（拖进访达是一个有名字的 png 文件），文件是文件本身，文字是文字，多选一起拖；窗口接住拖进来的东西记一条，和 `clip add` 同一条路，命令加 `clip add --file`。
- 在途：`Paster.objects(_:store:forDrag:)` 与拖出临时文件、`AppModel.dragObjects` / `ingestDropped` 已写，`ClickCatcher.swift` 在改。接手核对：卡片拖到左栏收藏夹行 = 加入（`AppModel.add`，`:379`）有没有做；拖出临时目录（`Paster.dragDirectory`）什么时候清。
- 共享模块：无 · 工作量 中

### 10. 右栏改了没存，点别的卡片就没了
根 1（会办错）＋ 根 6（备忘录自动保存）· 中 · 右栏详情
- 现在：换一条时 `.onChange(of: item.id)` 调 `load(item)`（`DetailView.swift:18`）；`load` 只认同一个 id 的草稿（`:39–43`），否则用新条目盖掉 `draft`（`:44–47`），随后 `rememberDraft` 把草稿记录也换成新那条（`:52–54`）。旧的改动没有提示、找不回。草稿只为“同一条、收窗再开”保留。
- 改成：切到别的卡片前，纯文本类直接自动保存；富文本“保存后变纯文本”这种有损的不自动存，按 id 留着草稿，卡片上标“有未保存的修改”，回来还在。
- 共享模块：无 · 工作量 小

### 11. 复制会把卡片顶到最前，而且只有一部分入口这样（新增）
功能表“重画不丢状态” · 中 · 中栏网格
- 现在：`copy(item)` 会 `store.touch`（`AppModel.swift:260`），把 `created_at` 改成现在（`Store.swift:257–259`）再 `reload`；双击、右键“复制”、右栏“复制”和“粘贴”都走它，回车和 ⌘C 走 `copySelection`（`AppModel.swift:243–251`）不顶。结果：在第 2 页以后双击一张，它当场从这一页消失，右栏变回“选一条看看”（`:169` 把不在本页的选择滤掉）；在第 1 页它跳到置顶之后，视图不跟着滚；卡片上的时间变成“刚刚”，原来什么时候复制的看不到了（`GridView.swift:145`）。在途的 `pasteSelection` 一条时走 `paste` → `copy` 顶，几条时走 `copySelection` 不顶，这个不一致还在。
- 改成：先由本人定“用过的要不要顶到最前”。要顶：库里另记一个“用过的时间”排序用，卡片仍显示原复制时间；窗口开着时不当场挪，下次开窗再按新顺序。不顶：`copy` 不再 `touch`，`clip copy` 的说明（“单条同时顶到最上”）一起改。不管哪种，回车、双击、⌘C、右键、命令行做同一件事。
- 共享模块：无 · 工作量 小（要加列则 中）

### 12. 分栏宽度和收起记不住，左栏最宽 280
功能表“分栏能拖能收” · 中 · 主窗口三栏
- 现在：收窗时 `contentView = nil`（`ClipbookApp.swift:469–474`），开窗重建（`:447–451`）；侧栏收没收是视图里的 `@State columns`（`MainView.swift:8`），宽度在 NavigationSplitView 里，重建就回默认；偏好里只有 `NSWindow Frame ClipbookMain`，没有分栏的键。左栏 `max: 280`（`MainView.swift:13`），而界面细则要“拖宽不设上限”（`~/Dev/tools/cc-home/skills/harness/references/interfaces.md:50`，本人 2026-11-21）。`lint-panes.py Sources/Native` 报“分栏检查通过”，它不查上限。
- 改成：三栏宽度和收起状态存进 `AppPreferences`，重建时读回；重建后滚到当前选中那张（`GridView.swift:33` 已有 `proxy.scrollTo`）；放开 280。NavigationSplitView 存不住宽度就换共享 `SplitPane`。
- 共享模块：`SplitPane.swift`（`vendor-lifecycle.py --split`）· 工作量 中

### 13. 整页卡片一个底色，颜色不说“这是哪一组”
根 3 · 中 · 中栏网格
- 现在：卡片统一 `controlBackgroundColor`（`GridView.swift:169`）；带颜色的只有收藏夹小圆点（`:160`）、置顶橙色图钉（`:163`）、选中描边（`:170`）。收藏夹 0 个，所以一页 120 张没有一处颜色在分组；类型只靠左下角小号字的图标（`:155`）。左栏类型行也没颜色。
- 改成：样板里几版并排给本人挑，定了再改：甲，按类型给卡片淡色底（取 Docket `Sources/Views.swift:24` 的 `BlockConfig.tally` 那组淡色），左栏类型行同色——注意真实库文本占约 70%（2923 / 4207），一页大半会是同一个色，正是“一页 70 张全黄”那种退回过的样子，样板里要让本人看到这个；乙，卡片不上色，按天分段（今天 / 昨天 / 更早）加段头；丙，只给少数类型（图片、文件、链接、代码）上色，文本不上。按来源 App 分色不建议：66 个来源分不出。红继续只给出错和“文件已不存在”，取色只留一个函数。现有样板页卡片角上已经有类型色块，可在它上面加这几版。
- 共享模块：要新做：淡色色板（现在只在 Docket `Views.swift` 的 `BlockConfig.tally` 和 Tally `Sources/Views/DesignSystem.swift` 各有一份，没进 swift-shared）——只在本人选了上色的版本时才需要 · 工作量 中

### 14. 收藏夹表单：回车不提交，没有“取消”（新增）
根 6 · 低（本人收藏夹 0 个，用得少）· 新建 / 编辑收藏夹
- 现在：表单只有一个“新建 / 保存”按钮，没有 `.keyboardShortcut(.defaultAction)`，也没有“取消”按钮（`SidebarView.swift:112–123`；全仓 `Sources/Native` 没有一处 `keyboardShortcut`）。名字空着时按钮是灰的。表单开着时 `hideWindow` 直接返回（`ClipbookApp.swift:470`），⌘W 收不了窗。读代码看，点了“新建收藏夹”又不想建，可能退不出来（Esc 能不能关没实按）。
- 改成：加“取消”（Esc）和默认按钮（回车）。
- 共享模块：无 · 工作量 小

### 15. 右键菜单不跟多选
根 6（照访达）· 低 · 中栏网格
- 现在：`ItemMenu` 只收一个 item（`GridView.swift:110–132`，删除是 `confirmDelete([item.id])`，`:130`）；右键时 `ClickCatcher.hitTest` 让开（`ClickCatcher.swift:38–41`），不改选择。选了几条再右键，复制、删除、加入收藏夹只办被点的那一条；在没选中的卡片上右键也不先选中它。
- 改成：右键点在已选的卡片上，菜单作用于全部所选（复制 N 条、贴、加入收藏夹、合并、删除 N 条）；点在没选的卡片上，先把选择换成它。样板页写了右键第一项加“快速查看”。
- 共享模块：无 · 工作量 小

### 16. “来源”只列前 12 个
功能表“全量可核对” · 低 · 左栏
- 现在：`model.appCounts.prefix(12)`（`SidebarView.swift:20`），真实 66 个来源，其余 54 个在窗口里筛不到（`clip list --app` 可以）。
- 改成：前 12 个后面一行“其余 54 个…”点开全列，或这一段能折叠、默认全列。
- 共享模块：无 · 工作量 小

### 17. 批量条顶动网格，加入收藏夹办完不说结果
功能表“办完说结果” · 低 · 中栏顶部批量条
- 现在：批量条在网格上方（`GridView.swift:12`、`57–79`），选到第二条时整个网格往下挪；`add(_:to:)` 走 `mutate` 不写 notice（`AppModel.swift:379、382–385`）。删除那半由第 3 条解决。
- 改成：动作条挪到网格底部、浮着出现不顶卡片（和共享 `BatchBar` 位置一致）；加入收藏夹办完说“已加入 N 条”。卡片网格继续用访达式 ⌘ / ⇧ 选择，不改成方框勾选。
- 共享模块：`BatchBar`（swift-shared 原版 `BatchList.swift:201`，`--batch` 下发）可单独拿来用，不必接整个 `BatchList`；或本款自己画 · 工作量 小

### 18. 翻页清选择，跨页选不了
根 6（照访达一路滚到底）· 低 · 中栏网格
- 现在：4207 条分 36 页，底部左右箭头翻（`GridView.swift:96–103`）；`setPage` 清空选择（`AppModel.swift:179–183`）；Home / End 只到本页首尾（`:223`）。
- 改成：滚到底自动接下一页（缩略图缓存上限不变，`AppModel.swift:79–80`；内存用 `tests/test-memory-probe.sh` 复核）；做不到就至少翻页不清选择、给翻页一个键。
- 共享模块：无 · 工作量 中

### 19. 这一轮新加的命令走 AppCommands
根 5 · 低 · 命令行 `clip`（没有界面）
- 现在：命令分发是 2051 行手写的 `ClipCLI.swift`；`build-cloud.sh:42` 下发共享副本没带 `--commands`，`Sources/Shared` 只有 4 份文件。92 项界面功能都有命令（`project.yaml:53–257`）。app 技能 `references/agent-cli.md:16` 规定“新写的命令和设置项一律走共用命令登记层”。
- 改成：`clip undelete`、看废纸篓、`clip add --file` 用 `AppCommands.Command` 声明，旧命令用 `Mount` 原样挂进来，不重写；`sop.agent_cli` 新增几行由 `agent_cli_manifest.py` 生成。不为迁而迁旧命令。
- 共享模块：`AppCommands.swift`（`vendor-lifecycle.py --commands`）· 工作量 小

## 已经对的

新会话不用重做（行号按 586f395）：
- ⌘, 开设置、菜单栏菜单的设置三项、界面语言都走共享模块：`ClipbookApp.swift:259–261、370`，`SettingsView.swift:38`；商店版用 `StoreSettingsEntry`（`ClipbookApp.swift:170`）。中英两套界面（`project.yaml:35–37` 附近的 `localization`）。
- 网格的访达式多选和键盘移动：单击、⌘ 点、⇧ 连选、⇧ 方向键扩选、Home/End、PageUp/PageDown、Esc 清选择、选中项滚入视野（`AppModel.swift:187–227`，`GridView.swift:33–35`）；键盘焦点由稳定的 `GridKeyboard.Responder` 接，不随卡片回收丢（`ClickCatcher.swift:51–78`）；开窗焦点落在网格（`ClipbookApp.swift:461–466`）。
- ⌘C 复制多条所选，文本框有选区时先复制文字（本人定过）：`ClipCopy.swift:7–19`，`ClipbookApp.swift:378–384`。
- 批量动作齐：复制、全选本页、加入收藏夹、合并成一条、删除、取消选择（`GridView.swift:57–79`）。卡片和收藏夹都有右键菜单（`GridView.swift:110–132`，`SidebarView.swift:39–45`）。
- 界面每个动作都有命令，92 项对照、暂缺 0（`project.yaml:53–257`）；写命令后开着的窗口会跟着变（`ClipbookApp.swift:300–311`）。
- 收藏夹颜色只有一个取法，左栏、卡片、详情同色（`SidebarView.swift:33`，`GridView.swift:160`，`DetailView.swift:85–87`）；红只给出错和“已不存在”（`DetailView.swift:113`），绿只给“已授权”（`SettingsView.swift:110`）。
- 三栏 NavigationSplitView，最小宽小于最大宽、不锁可见性，`lint-panes.py Sources/Native` 通过（`MainView.swift:11–21`）。
- 收窗再开，筛选、搜索词、页码、选择、同一条的未保存草稿都还在（`AppModel.swift:35–49、229–237`，`DetailView.swift:27–29`）。
- 复制、保存、合并、导出办完工具栏有一句结果，3 秒后收（`MainView.swift:29–31、37–40`）。
- 轻：纯原生、无第三方依赖，收窗卸载界面，缩略图按尺寸解码、缓存有上限（`AppModel.swift:79–80、229–235、408–426`）。
- 设置就地改、自动保存，忽略名单行内移出，快捷键行内录制（`SettingsView.swift:41–58`，`Shortcuts.swift:382–424`）。空状态有说明（`GridView.swift:36–42`）。
- 微信这类 App 复制图片按图片入库（提交 b912355、ef80096、8aced83、c1087cb）；显示名中英双名（9966374）。
- 没有对外发送；iCloud 写操作命令行要 `--yes`（`CLAUDE.md` 命令行一节）。
- 已有一份能点的样板：`docs/直觉操作-方案.html`（586f395，最近 102 条真实记录，取数 `scripts/gesture-sample-data.py`，数据写在仓库外 `~/Library/Application Support/Clipbook-sample/`，无头 Chrome 点过 42 项），里面和访达逐键对照的 14 行表、五件决定本人 11-27 已定。

## 先做哪一步

1. **先看在途。** `ListAgents` 看 `clip-e0` 还在不在，`git -C ~/Apps/clip/mac status`、`git -C ~/Dev/tools/dev status` 看那几份文件提交了没有。它还在改：不碰它在改的文件（见开头），可以把本文件路径发给它，让它把第 1、2、3、6、7、9 条的“接手核对”一起做掉。它已经停了、改动没提交：先读 diff，从那份接着做，不另写一套。
2. **在途那几件做完后按清单核对**：空格 / ⌘Y 开合、方向键跟随、Esc 关；⌫ / ⌘⌫ / ⌦ 不弹框、底部“已删除 N 条 · 撤销”、⌘Z，撤销覆盖置顶、合并、加入收藏夹；`clip delete` 输出编号、`clip undelete`、废纸篓读命令、`sop.agent_cli` 登记；⌘A；⌘F；拖出拖进与 `clip add --file`、拖到收藏夹行；回车双击贴回去，以及 `README.md:39`、`DetailView.swift:23`、`ClickCatcher.swift:57` 的文案。
3. **样板只补没覆盖的几件，用同一份页面**（不另起）：在 `docs/直觉操作-方案.html` 加第 4 条（开窗默认选中、置顶放法）、第 5 条（没授权时按钮怎么写）、第 8 条（搜索流、框的位置两版）、第 11 条（用过要不要顶上）、第 13 条（颜色甲乙丙，带真实的类型比例）、第 2 条的卡片悬停按钮、第 7 条的 ⌘S。数据照旧由 `scripts/gesture-sample-data.py` 现取、写在仓库外；无头浏览器点一遍再给本人。
4. **不用等本人的直接做**（标准写死、没有可选的样子）：第 10 条草稿、第 12 条分栏记忆与放开 280、第 14 条收藏夹表单、第 15 条右键跟多选、第 16 条来源全列、第 17 条批量条位置与结果、第 19 条新命令走 AppCommands。
5. **引擎先行**：要用的命令是 `clip undelete <id>…`、废纸篓读命令、`clip add --file`；本人若定“用过的顶上但显示原时间”，库里要加“用过的时间”一列，`clip list` 的排序和 `clip copy` 的说明跟着改。

第一步具体做：查 `clip-e0` 在不在、它的改动提交了没有，再决定是把本文件交给它，还是自己接着它的 diff 做。

## 登记

这款主窗口是取用剪贴历史的库（搜、看、贴回去），没有要逐条定的队列，不接 `BatchList`。本人 11-27 看过并定了 `docs/直觉操作-方案.html` 里的五件，建议在 `clip-e0` 的改动落地后写：

```yaml
sop:
  interaction: {sample: docs/直觉操作-方案.html, decided: 2026-11-27}
```

不写 `kit`（`lint-lists.py` 里 kit 是可选的，只在接了 `BatchList.swift` 时写）。先看 `project.yaml` 是不是 `clip-e0` 已经登记了。若本人认为这款不算列表页、不想挂样板，改用 `{not_applicable: 主窗口是取用剪贴历史的库，没有要逐条定的列表；多选和批量条已有，卡片网格用访达式选择，不接 BatchList}`。现在 `lint-lists.py status` 里 Mac 版是“还没过”。

## 要本人定的

- **给 Clip 开辅助功能**（只有本人能点）：系统设置 → 隐私与安全性 → 辅助功能 → 打开 Clip。现在运行中的 Clip 报没授权，回车 / “粘贴”只会复制并切回原 App，还要自己按 ⌘V。
- 开窗时选中哪条：最新一条非置顶的（开窗直接回车就贴它），还是保留上次的选择；5 条置顶要不要一直排在“全部”最前（第 4 条）。
- 复制 / 贴过的要不要顶到最前；顶的话卡片上显示原复制时间还是用过的时间（第 11 条）。
- 卡片颜色：按类型淡色 / 按天分段 / 只给少数类型上色 / 不变（第 13 条）。
- 搜索框留在中栏底部还是挪到工具栏右上（第 8 条）。
- 卡片悬停出“贴 / 复制 / 置顶”小按钮要不要（第 2 条）。
- ⌘S 保存是不是和 ⌘F 一样算系统标配、默认就有（第 7 条）；`CLAUDE.md` 第 7–9 行“默认不绑定”照此补一句。

## 没查到的

- 按约束没启动 App、没上屏按键：空格、⌫、⌘A、⌘Z、⌘F 没反应，右键不跟多选，收藏夹表单 Esc 关不关得了，全是读 586f395 的代码得出的，没实按。⌘A 时 SwiftUI 的宿主视图会不会接 `selectAll:` 也没核。
- 收窗后焦点会不会自动回原 App：共享 `MenuBarResident.update()`（`Sources/Shared/AppLifecycleUI.swift:1000–1007`）在没有主窗口时把 Clip 切成 `.accessory`，系统多半会把前一个 App 提到前台，没实测；所以键盘贴回去的下数写的是“至少 4 下另加方向键”。
- 三栏宽度系统会不会自己记：偏好里没见分栏的键，没上屏拖过再重开验证。
- `clip-e0` 改到哪一步、会不会把本文件里没列的也改了：盘点时它还在写，以它提交后的为准。样板页上本人点的选择没有回写到文件，五件已定是从在途代码的注释里读到的（“本人 2026-11-27 定”），没有本人原话的出处。
- 本人日常从哪个入口取用：全局 ⌃⇧⌘V 开关主窗口、⌃⌥V 菜单栏面板（`clip shortcut list --json`），另有 Keyboard Maestro 的 ⌘⇧V 宏（用途不明，不碰）。
- `clip status --json` 的 `launch_at_login` 是 `not_found`：开机后 Clip 自不自启、重启后有没有漏记，没查。
- 一屏约 16 张是按默认窗口估的；要不要一行一条的密集视图没人提过，没列。
- iOS 端（`~/Apps/clip/ios`）和 `docs/PRD-capture-ocr-clipboard.md`（并入截图、OCR）不在这次范围。
- 日期：环境给的今天是 2026-11-26（本机时区美西），库里最新一条是 2026-11-27T06:32Z，北京时间已是 11-27；文件名照任务用 20261127。
