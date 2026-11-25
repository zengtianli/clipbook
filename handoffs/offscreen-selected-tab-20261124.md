# 离屏截图里被选中的页签没有字：离屏绘制的假象，不是产品问题（2026-11-24）

第四轮核对时看到：`tests/test-runtime.sh` 留下的 `settings-shortcuts-global.png`、`settings-general-after.png` 里，设置窗口被选中的那个页签（快捷键 / 通用）上没有字，另外两个有。当时没查是离屏绘制的现象还是真问题。

## 结论

假象。被选中的页签有标题，屏幕上看得到；离屏的 CPU 绘制（`cacheDisplay`，产品自检出图都用它）把它擦掉了。产品代码没有要改的地方：页签是系统的 `TabView`，产品只给标题和图标（`Sources/Native/SettingsView.swift`）。

## 依据

探针 `tests/OffscreenTabTitleProbe.swift`（`tests/test-offscreen-tab-title.sh` 编译并运行）照 `makeSettingsWindow` 和 `SettingsView` 的页签原样搭一个窗口：同样的窗口样式、三个 `Label` 页签、分别打开在「通用」和「快捷键」。窗口从不 order，进程禁止激活，不上屏、不抢焦点、不碰产品数据。macOS 27.3、Xcode 27.2 上跑出来：

1. **无障碍里有标题。** 页签控件（系统的 `SwiftUISegmentedControl`）自己的无障碍子项是三个 `AXRadioButton / AXTabButton`，被选中的那个 label 是「快捷键」（或「通用」）、value = 1；`label(forSegment:)` 读到的也是这个标题。
2. **离屏原样画，被选中那一格没有字。** 和产品截图一样：选中格里字的像素是 0，另外两格 106、107 / 107、165。
3. **图层树说明了为什么。** 页签下面的图层是：
   - 选中底块（一层，位置就是被选中那一格）；
   - 被选中的标题，单独一层，画在底块上面；
   - 三个标题一组，这一组里带一个 `compositingFilter = destOut` 的子层，形状是选中底块那一块。

   屏幕上由合成器按组处理：destOut 只在这一组里挖洞，挖掉的是组里重复的那份标题，底下单独那层标题从洞里露出来。离屏的 CPU 绘制不分组，destOut 直接作用在整张画上，把已经画好的选中底块和它上面的标题一起擦掉，所以那一格是空的。
4. **只把 destOut 那一层藏起来，同样的 `cacheDisplay` 再画一次，标题就出来了。** 选中格字的像素 0 → 320（快捷键）、0 → 189（通用），另外两格不变。

图和原始输出在 [offscreen-selected-tab-20261124/](offscreen-selected-tab-20261124/)：`*-1-cacheDisplay.png` 是离屏原样（选中格空白），`*-2-cacheDisplay-destOut-hidden.png` 是藏起 destOut 层之后（选中格有字），`report.txt` 是探针的输出（含图层树）。这个仓不收 `*.png`（`.git/info/exclude`），四张图只在本机这个目录里，入库的是 `report.txt`；重跑 `tests/test-offscreen-tab-title.sh` 会在 `build/offscreen-tab-title/` 再生成一套。

## 没做到的

- 没有上屏截真实窗口：上屏会抢本人的屏幕，截别的进程的窗口还要屏幕录制授权。依据是无障碍、控件、图层树和上面那个对照实验，不是一张屏幕截图。
- 探针搭的是和产品同样结构的窗口，不是产品进程里的那个窗口（进产品进程要起整套隔离环境）。两者的页签是同一个系统控件，产品不参与它的绘制。
- 试过让 Core Animation 自己的渲染器（`CARenderer` + Metal）离屏合成这棵图层树，窗口的图层挪不进去，出来是空画面，不算依据，探针里没留。

## 以后

- 产品自检的截图（`--ui-self-test`、`--runtime-self-test`、`--l10n-self-test`）里被选中的页签都会是空白，侧栏选中行是黑块，同一个原因（`Sources/Native/UISelfTest.swift` 的 `notCovered` 里早就写了“离屏 cacheDisplay 不绘制选中高亮/强调材质”）。这些截图只验收布局、内容非空白和前后是否变化，不看选中态长什么样。
- 系统换了画法（没有 destOut 层了、或离屏也画得出选中的标题了），`tests/test-offscreen-tab-title.sh` 会变红或打出“这个假象在这台系统上不再出现”，到时这份说明跟着改。
