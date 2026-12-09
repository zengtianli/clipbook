# Clip Mac · 共享 LaneSignal 与控件命名（2026-12-02）

- 接上共享验收车道契约 LaneSignal（`16a3317`；首帧布局结束后才把窗口交给辅助功能 `df98595`）。候选包 0.413 秒报首屏就绪，离屏截图 2760 × 1520 能看到样本记录、搜索框和右侧编辑器，窗口全程离屏、焦点不变。回执 `build/accept/clip-lane-run.json`，截图 `build/accept/clip-lane.png`（build/ 不入库）。
- 详情编辑、翻页、清除搜索、设置里的图标按钮补了标识。共享副本与原版逐字节一致。
- `ax_names`：12-02 当轮 Mini 锁屏（`CGSSessionScreenIsLocked=Yes`）读到 0 个控件、返回 `no_acceptor`；12-03 09:45 解锁后复验 `passed`，1 个窗口、24 个可操作控件都有标识或名字（`perf/acceptance/ax_names.json`）。本项结案。（会话落地时核对补记）
- 复验命令：`cd /Users/tianli/Apps/clip/mac && ~/Dev/.venv/bin/python ~/Apps/chapter/engine/app_sop.py accept --app clipbook --check ax_names --json`。这轮只验候选包，没装机。
