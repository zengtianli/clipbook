# Clip · 照苹果的直觉来（2026-11-27）

本人：“例如clip 没有加上 苹果的直觉引用，例如 space就是预览，预览图片啥的”→ 方案样板 `docs/直觉操作-方案.html`（五件要定）→ “都按照 推荐做”。依据 `~/Apps/docs/owner-standard.md` 第 6 条。做法细节在本仓 `CLAUDE.md`「照苹果的直觉来」一节，这里只记做到哪、验到哪、还差什么。

## 定下的五件（都按推荐）

1. 回车、双击 = 贴进开 Clip 之前那个 App；⌘C 只复制。
2. ⌫ / ⌘⌫ / 向前删除直接删、不弹框；底部“已删除 N 条 · 撤销”，⌘Z 也撤；下次启动 Clip 前都能撤。
3. 空格看链接 = 页面标题 + 地址的卡片（不联网），回车在浏览器开。
4. 从「照片」复制的图片文件仍记文件，卡片显示图、空格看原片（不转存 43 MB 的 PNG）。
5. 空格、⌫、⌘A、⌘F、⌘Z 算系统标配，默认就有；自定义快捷键仍默认不绑。

## 做到哪

- 提交 9e1a1fe（build 190）是主体；d1a7736（build 191）收尾：本地化补齐、右栏提示改“空格预览，双击贴回”、`clip delete` 的确认提示不再说不可撤销、清空历史确认框 Esc 取消、藏窗时关快速查看面板（面板开着时开关键也是收起）、共享模块同步。本机装的是 191（`clip status --json` 的 `app.build`）。
- 本地化截图改读装机那份构建（`project.yaml` 的 `sop.localization.shots.executable` → `build/local-install/…`）：原来读 `./build.sh` 的 `.dd-cloud`，流水线不重建它，这一天两次拍到旧包里没译的字。
- 共享模块 `~/Dev/tools/dev/lib/tools/macapp/swift-shared/QuickPreview.swift`（`vendor-lifecycle.py --preview`），能力表登记 `quick_preview`。Clip 是范本。
- 引擎侧：`clip delete` 进废纸篓并给出 `undo`；新增 `clip trash`（读）、`clip undelete <id>...`（写，不在废纸篓里的退出 3）、`clip add --file <路径>...`；`project.yaml` 的 `sop.agent_cli` 已登记。
- Chapter 本地化流水线补了一个缺口（`~/Apps/chapter/engine/l10n_tool.py`）：编译器抽出来的 `%lld`、`⌘Z`、`iCloud` 这类键以前没有中文、也进不了待译清单，`l10n run` 要装机截图完才在最后检查失败；现在和英文一样进 `todo-en.json`（写着 “(translate to Simplified Chinese) …” 的那几行填中文），导入时占位符对不上的拒收。

## 验到哪

- `--self-test` 全过：`GestureSelfTest` 47 项（把每个键喂给同一个分派函数 `AppModel.gridKey`）+ `QuickPreview.selfTest()` 11 项 + 命令行、界面自检。
- 对装好的 191：`tests/test-cli.sh /Applications/Clip.app` 58 项、`tests/test-runtime.sh` 54 项通过。第一遍命令行测试红了两项：一项是“名字应为 Clip”的旧期望（11-24 起名字是双名“Clip · 剪贴板”，原来就红，已改成认双名）；另一项“通用剪贴板未被改动”是本人测试那半分钟里在网易邮箱大师复制了两次（Clip 库里 4219、4220 两条，07:23:11Z、07:23:49Z），重跑全过。
- `chapter l10n run --app clipbook` 通过（中英截图齐、检查过）。
- **没验的**：快速查看面板真弹出来的样子、拖进拖出、回车贴回，都要在真窗口里按，没上屏去按（不抢本人的键盘和焦点）。

## 要本人做的

- 照 `docs/直觉操作-方案.html` 右边那张表在自己的 Clip 里按一遍。
- **回车、双击贴回要辅助功能授权**：本机 Clip 现在没开（`clip status --json` 的 `permissions.accessibility.trusted` 为 false，运行中的 App 自己报的）。没开时回车是复制并切回前一个 App、还得按 ⌘V。系统设置 → 隐私与安全性 → 辅助功能里给 Clip 打开。

## 还差的（不在这五件里）

另一个会话的盘点 `~/Apps/handoffs/archive/批量合并-20261223/owner-standard-20261127.md` 第 4 条起（开窗第一下选中哪条、没授权时“粘贴”看不出只是复制、右栏草稿、分栏记忆、颜色等）没动，那几条要先出样板给本人定。

## Sift、CaseSift 换到共享模块

方案里定的“Clip 先用，Sift、CaseSift 换过来”做了：两款各删掉自己手写的 QLPreviewPanel 数据源和响应链，改调 `QuickPreview.shared`。迁移和独立复核由一个小工作流并行做（4 个 agent），复核找出的问题当场修了：
- 共享原版：面板开着时切到设置之类别的窗口再回来会变成空面板（结束控制时把“要看什么”丢了）→ 回来时按现在的选择重取；多选翻到第几项时后台结果一刷新就跳回第一项 → 还是那几个文件就只刷新当前项；`close()` 现在也忘掉这一回，窗口藏起来时调它。自检多一项 `closeForgets`（共 11 项）。
- CaseSift：时间线视图没接选择变化回调（`TimelineView` 缺 `tableViewSelectionDidChange`，挂在上面的状态栏刷新原来也没跑过），面板开着时 ↑↓ 列表动了面板不跟 → 补上，自检加 `timeline_selection_reaches_quick_look`；`hide()` 先关面板。
- Sift：右键没选中的行点“快速查看”，原来看的是选中的行 → 改成点的那行（和打开、拷贝一样走 `actionRows()`，照访达）。
- 验到哪：Sift 离屏界面自检 64/64、隐私验收全过，装机 0.2.5 (28) 与构建逐字节相同、在跑；CaseSift 离屏界面自检 72 项只挂原来就红的 `settings_groups_and_controls`（上一版构建同样挂），隐私 23/23（功能验收 54/54 是迁移那轮跑的，修完没重跑），装机逐字节相同（它原来就没在跑，没去开）。两款都没上屏真按空格。
- 原来就红、本轮没碰：Sift `lifecycle.sh` 的 `status_writes_nothing`；CaseSift `settings_groups_and_controls`（自检还按设置窗口只有 1 个开关算，共享设置窗口现在多了语言组）、`lifecycle.sh` 的 `help_lines_are_the_shared_layers_own`。CaseSift 10-08 就已归档（`chapter archived`），按规矩本人点名才动；是写方案时没查归档名单就把它列了进去，本人看了说先不用。这两个提交只在本地、装机那份能用，留着不回退，以后不再给它同步共享件。
