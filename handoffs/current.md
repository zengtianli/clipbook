# Clip（Mac）· 交接
更新：2026-12-25

## 现状

**12-25 改了三处，源码已提交，没装机**（本机装的仍是旧包）：

- 链接标题按网页声明的编码解：响应头 charset → 正文前 4 KB 的 meta（含 http-equiv）→ UTF-8；GB2312 / GBK 都按 GB18030。没多发请求，仍只取前 256 KB。用例 `Sources/Native/LinkTitleSelfTest.swift`，`bash tests/test-link-title.sh` 27 条过（旧代码 12 条红）。旧记录不会重抓标题。
- `sop.shareable.import` 登记为不适用，原因在 project.yaml；依据固化在 `tests/test-cli.sh`（逐种试文件夹、Finder 包、GBK 名 ZIP、文本、别的 App 的 JSON），60 项过。
- 整包还没编：01:04–01:22 六次 `./build.sh --compile-only` 都因构建槽占满、swap 快满退出 75。改过的文件在整个模块里做过类型检查，过。
- 已排进成章原队列：`accept / gestures`，任务 `6e71080560f14aa195cde1b733d8d7e5`，会按当前源码编候选包再跑 `--selftest`。结果看 `perf/acceptance/gestures.json`，日志在 `~/Library/Application Support/app-sop/workbench/logs/`。

接着做：上面那一项绿了，按本人需要装机（`./build.sh`）；红了先看日志里的 🔴 行。没有等本人定的。

**12-23 15:49 已装 1.2.1 (221)**，可执行 SHA-256 `cce7bc664e42…`，和签名构建一致，回执 `build/accept/ui-improvements.json` 核对通过。同一个包装机前验过：`--selftest` 326、离屏界面 28、恢复 18、隐私 17 加静态 6；装机后运行态 54。提交只在本地，公开仓没推。2026-12-22 改了三处（Sources/Native）：

1. **历史上限 5,000 → 50,000**（`RecordingLimits.defaultMaxItems`）。原默认当天正好到顶（5,005 条、其中 5 条置顶），之后每复制一条就悄悄丢最早一条。没存过这个键的偏好跟随新默认；设置里仍可调，步长改为 1,000。合成 4.3 万条时搜索 0.04–0.06 秒。
2. **图里的字搜得到**（`ImageText.swift`，表 `image_text`，按图片 hash 记）。760 张图里 735 张有字。运行中的 Clip 复制新图、开窗口、启动 30 秒后，起后台子进程 `clip index-images --limit 25`，认完就退（每批约 6 秒、占用峰值约 310 MB，不留在常驻进程里）。右栏图片下面显示字，能选能复制；`clip show` 给 `image_text`。图删掉字跟着删；不进 iCloud。
3. **几个词一起搜**（`ClipStore.terms`）：按空格拆、都要有、不分先后，引号里的当一整段。原来整串当一段找，两个不挨着的词必然 0 条。

表结构只加了一张新表；加之前的库备份在数据目录 `clipbook.sqlite3.bak-20261222`，确认没问题后可删。

## 怎么接着做

- 验：`./build.sh` 自带 `--selftest`（“几个词一起搜 / 图里的字”一组）；装机后 `bash tests/test-cli.sh /Applications/Clip.app`；看界面 `Clipbook --l10n-self-test <目录>`（隔离变量见 `L10nShots.swift`），`main-image.png` 是带字的图。
- 认字进度：`clip index-images --limit 1 --json` 的 `left`。认字出错的批次不连着重试，等下一次复制图片、开窗口或重启。
- 商店版（APP_STORE）不起子进程，只有手动命令；要给手机或商店版做另说。
- 没做：手机端按图里的字搜（字不上传）；跨行断开的一句话要拆成词搜。
- 发版、推送公开仓：等本人说发。

## 按本人标准还没做的（11-27 盘点，12-23 从 owner-standard-20261127.md 并入）

原盘点和行号用 `git show dc90aa4:handoffs/owner-standard-20261127.md`。本轮源码提交 `830f4b9`、`75990ec`。下列划线表示代码已核或已补。最终的新包验收和装机见下。

- ~~1. 空格快速查看~~：早已有，走 `AppModel.toggleQuickLook` 和共享 `QuickPreview`。
- ~~2. 回车、双击贴回原 App~~：早已有 `pasteSelection`。补卡片悬停的贴、复制、置顶；原样板也增加三按钮，Chrome 无头点验通过。
- ~~3. 直接删除和撤销~~：`deleteSelection`、`togglePin`、`add` 已有；补 `mergeForUndo` / `undoMerge`。新合并能撤，撞到已有同内容时沿用该条，撤销不会删除已有内容。收藏夹撤销只移除本次新增成员。
- ~~4. 开窗选择~~：`selectOnOpen` 选当前筛选下最新非置顶项，即使它落在后面的页。置顶仍排在前；“置顶”筛选选最新置顶项，保留已有搜索时沿用结果选择。
- ~~5. 无权限时明说~~：网格底部提示回车后需手动 ⌘V，详情和右键用“复制并切回”，带“去授权…”。应用自行刷新读数，授权由本人在系统设置操作。
- ~~6. ⌘A 全选~~：早已有，`GridKeyboard.Responder` 接到网格的全选本页，文本框走系统编辑。
- ~~7. ⌘F、⌘S~~：⌘F 早已有；按任务书采用菜单内建 ⌘S 保存，自定义绑定仍为空，已录的键优先。
- ~~8. 搜索键盘~~：保留底部搜索框，输入首键送给 AppKit 输入法。↓ 选首条并回网格，回车贴首条，Esc 清搜索并回网格。
- ~~9. 拖放~~：原有拖出和拖进网格保留，补多选拖到左侧收藏夹和撤销。图片拖出按进程放临时目录，正常退出清理。
- ~~10. 换卡草稿~~：文本类自动存正文和标题；富文本、与存量冲突或失败的修改留在对应条目，并在卡片显示草稿标记。
- ~~11. 复制排序~~：窗口复制、粘贴和 `clip copy` 保留顺序、原时间；外部再次复制仍按原有去重规则更新入库时间。
- ~~12. 分栏记忆~~：主窗接共享 `SplitPane`，双击折叠，保存两侧宽度与收起状态，移除左侧 280 pt 上限。
- ~~13. 卡片颜色~~：38b5bd7 用 vendor-lifecycle --tone 下发 GroupTone。ClipItem.Kind.groupTone 供卡片 fill 和左栏 ink 共用，图片、文件、链接、代码上色，文字和颜色保持原底。GestureSelfTest 新断言已在签名包里跑过。
- ~~14. 收藏夹表单~~：3b53fa6 在 CollectionEditor 加回车提交和 Esc 取消，空名禁用。test_collection_editor.py 源码检查通过，未实按。
- ~~15. 右键多选~~：点已选卡作用于已有多选，点未选卡先单选。复制、粘贴、收藏、合并和删除按同一组选择执行。
- ~~16. 来源全量~~：左侧“来源”列全部应用。
- ~~17. 批量条~~：浮在网格底部，出现时不推动网格。加入收藏夹反馈实际新增数量。
- ~~18. 跨页选择~~：采用任务书允许的分页方案，⌥←／⌥→ 翻页保留选择，跨页可一起复制、收藏、合并、删除。
- ~~19. 命令登记~~：`add`（含 `--file`）、`trash`、`undelete` 用共享 `AppCommands.Command` 声明，`clip manifest --json` 可查看。旧命令及既有 JSON、退出码沿用原分发。

### 验证与接续

- `/Users/tianli/Dev/.venv/bin/python -m pytest -n auto -q tests` 共 55 通过、6 跳过（需单独的 Store 测试包）。HTML 样板用无头 Chrome 验了隐藏、悬停、复制、粘贴、置顶，5/5，页面错误 0。
- 前置未签名构建中过离屏 `--keyboard-window-test` 9/9。该次 `--selftest` 有 1 条废纸篓断言失败，原因是新增草稿测试复用了废纸篓夹具并改变了它的分类。已改成独立夹具；最终签名包尚未复验。
- （已过去：15:49 构建、验收、装机都已完成，见开头）Developer ID 确认本机有匹配证书和现有描述文件。本轮 38b5bd7 的签名构建在共享 `BuildSlot` 等模拟器开机 / 测量的安静窗口 120 秒，退出 **75**，无新包也无本轮构建回执。日志 build/ui-improvements-signed-xcodebuild.log，等待 19363-1798011340801231000。本轮回读已装仍为上述 211，未启动新包验收，未留后台测试。原队列按 `next_attempt_at` 接续。不要覆盖其他会话在 `perf/acceptance/` 和 `perf/build-receipt.json` 的修改。
- 带权限粘贴到真实前台 App 需要实际授权与切换焦点，不在本轮离屏验证内。系统授权保持本人掌控。

复用新一轮派发身份核对 claims 后，执行下面独立回执构建。返回 75 交原队列，成功才继续。

<!-- clip-build-start -->
```bash
cd /Users/tianli/Apps/clip/mac || exit 1
export CLIP_DERIVED_DATA="$PWD/build/ui-improvements-signed" CLIP_CLOUD_BUILD_LOG="$PWD/build/ui-improvements-signed-xcodebuild.log"
export SOP_INSTALLED_APP="$CLIP_DERIVED_DATA/Build/Products/Release/Clipbook.app" SOP_OUT_DIR="$PWD/build/ui-improvements-evidence"
mkdir -p "$SOP_OUT_DIR"
PYTHONPATH=/Users/tianli/Apps/chapter/engine ~/Dev/.venv/bin/python - <<'PY'
from pathlib import Path
import app_sop as s,os,json
try:
 s.build_receipt(s.load_apps('clipbook')[0],Path(os.environ['SOP_INSTALLED_APP']),json.load(open('perf/build-receipt.json'))['source']['input_globs'],'./build.sh --build-only > build/ui-improvements-evidence/build.log 2>&1',output_path=Path('build/accept/ui-improvements.json'))
except s.BuildCommandError as e:
 print(e);raise SystemExit(e.returncode)
PY
```
<!-- clip-build-end -->

构建成功后，用该候选包跑验收，确认通过再装机：

```bash
export SOP_INSTALLED_APP="$CLIP_DERIVED_DATA/Build/Products/Release/Clipbook.app"
export SOP_OUT_DIR="$PWD/build/ui-improvements-evidence"
mkdir -p "$SOP_OUT_DIR"
bash scripts/accept/functionality.sh
bash scripts/accept/native_ui.sh
bash scripts/accept/recovery.sh
bash scripts/accept/privacy.sh
./build.sh --install-only
chapter sop verify-build-receipt --app clipbook --artifact /Applications/Clip.app --receipt-in build/accept/ui-improvements.json --json
bash tests/test-runtime.sh /Applications/Clip.app
/Applications/Clip.app/Contents/Resources/bin/clip version --json
```

再对新签名包跑一遍隔离的 `--keyboard-window-test`（设置 `CLIPBOOK_HOME`、`CLIPBOOK_PREFERENCES_SUITE` 和 `CLIPBOOK_BACKGROUND=1`），并记录装机包版本、独立回执源码、测试计数与未覆盖项。`test-start.sh` 在本人 Clip 已运行时会退出 75，保留该实例。
