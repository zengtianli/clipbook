#!/usr/bin/env python3
"""干净环境走一遍（交得出去，本人 2026-11-18）：Clip 公开本地版（CLIP_LOCAL_DISTRIBUTION，GitHub 下载的那种包）在“别人的 Mac”上从装到用。

共享原版 ~/Dev/tools/dev/lib/tools/macapp/clean_env.py 原生模式的一份小配置：包先拷进临时目录、只跑拷贝；空家目录（HOME 与
CFFIXED_USER_HOME 都指过去：没有本人的剪贴板库、没有 Deck、没有本人的 Clip 偏好）、PATH 只有系统目录、不带本人的环境变量；每步套
沙箱：读写本人家目录、经 cfprefsd 读本人偏好、钥匙串、登录项、剪贴板、分布式通知、窗口服务器、launchctl/open 全都挡下（拦到读写
本人家目录即判失败）。前两段不设 CLIPBOOK_HOME / CLIPBOOK_PREFERENCES_SUITE，走的就是别人 Mac 上的默认路径。依次：
  1. 第一次打开、什么都没设：包内 clip 是公开本地版（edition local）；数据目录在她自己的 ~/Library/Application Support/Clipbook、
     还没有库（读命令不建目录、不建库，list 退出码 3 并说“还没有剪贴板库”）；记录偏好是默认值、快捷键一个不绑、没开 iCloud
     （本地版不支持）、没找到 Deck 时导入给原因；Clip 没在跑。
  2. 写入读出（她的库从空开始）：存一条中文、一条链接、一段多行（stdin）、一张图（她文稿里的 PNG）；同样的再存一次去重；列表新的在上、
     搜索、详情；改正文与标题（改成链接后按新内容重识别类型）、置顶在前、转换成单行、合并、收藏夹建与加、导出原图（PNG 4×3 一致）、
     删除（删后查不到）、清空预演（置顶与收藏夹里的保留）；库文件与图片都落在她的数据目录。
  3. 设置与导出导入：设置项改了要跨步留下，偏好改走一次性偏好域（{test_domain} 派生，跑完删）——沙箱挡住 cfprefsd 后进程直写
     偏好文件，实测（macOS 27.3）直写只落一个域的第一次写、更新不了已有的偏好文件，所以每个域只写一次：最多保留 200 条、
     忽略一个 App、给「显示 / 隐藏主窗口」设 ⌃⌥⌘K 各在自己的域里写、另起一步读回；被拒的组合键（⌘⇧V）退出码 2 什么都不写；
     从改过的域导出配置到她的文稿（只带改过的那项；不加 --force 不覆盖），再导入到一个新的域（“换了台 Mac”）：导入那步自己读回
     200 条、原配置备份在她的数据目录（导入先写一次空的，另起一步读回走不通，见 prefs_phase）；不加 --yes、坏文件都拒绝、原配置不变。
  4. 检查更新：读包里写死的公开渠道 GitHub zengtianli/clipbook（与 project.yaml product.source_url 同一个仓）的最新正式发行，
     读到要说清是不是最新、下载地址是 github.com 上的 zip；另在断网的一步（offline）再跑一次，读不到给“检查未完成：原因”、不卡住。
结果写 build/clean-env/report.json；有一步不对退出码 1。

    cd ~/Apps/clip/mac && python3 tests/clean_env.py [--app 路径] [--keep]
不给 --app 时测 build/local-candidate/Clip.app：它的 release.json 记下的源码提交与当前源码（Sources、cloud-project.yml、
release-local.sh、scripts/package-local.py、图标）不一致或包不在，就先按登记的公开本地版构建重出一份
（CLIP_LOCAL_RELEASE_DIR=build/local-candidate bash release-local.sh，约 40 秒，不碰 build/local-release 里已发布的包）；
记录里 notes.candidate 写下被测包的版本、build、源码提交与 zip 摘要。登记的 Chapter 候选（build/candidate/Clipbook.app）是
本人的 CloudKit 版，不是给别人的包，这里不测它。
窗口不在这里：Clip 的离屏自检（--ui-self-test、--l10n-self-test）要一块隔离剪贴板，沙箱整块挡剪贴板服务，自检按设计拒跑；
窗口由 Chapter native_ui 验收（隔离数据目录与偏好域）管。
"""
from __future__ import annotations

import json
import os
import plistlib
import struct
import subprocess
import sys
import zlib
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
SHARED = Path.home() / "Dev/tools/dev/lib/tools/macapp"
CANDIDATE_DIR = "build/local-candidate"
CANDIDATE = f"{CANDIDATE_DIR}/Clip.app"
INPUTS = ["Sources", "cloud-project.yml", "release-local.sh", "scripts/package-local.py", "icon/AppIcon.icns"]
DATA = "{home}/Library/Application Support/Clipbook"
CLI = "{bin}/clip"
TEXT = "她的第一条：周五会议纪要"
LINK = "https://example.com/handbook"
MULTI = "多行笔记\n第二行\n"
DEFAULTS = {"maxItems": 50000, "retentionDays": 0, "paused": False, "plainTextOnly": False, "fetchLinkTitles": True,
            "copySound": True, "ignoredBundles": [], "shortcuts": [], "cloudEnabled": False, "launchAtLogin": False}


def clip(name, *args, expect=None, exit=0, **extra):
    return {"name": name, "run": [CLI, *args, "--json"], "expect": expect or {"ok": True}, "exit": exit, **extra}


CONFIG = {
    "name": "clip-local",
    "app": CANDIDATE,
    "commands": [
        # —— 1. 第一次打开，什么都没设（不设任何隔离变量：别人 Mac 上的默认路径） ——
        clip("first_run.version", "version", save="version",
             expect={"ok": True, "name": "Clip", "edition": "local", "version": {"$truthy": True}, "build": {"$truthy": True}}),
        clip("first_run.status", "status", save="status0",
             expect={"ok": True, "app.edition": "local", "app.bundle_id": "{bundle_id}",
                     "app.path": {"$contains": ".app.noindex/Clip.app"}, "data.home": DATA, "data.database_exists": False,
                     "data.total": 0, "gui.running": False, "icloud.supported": False, "icloud.enabled": False,
                     "deck.available": False, "preferences_domain": "{bundle_id}"}),
        clip("first_run.default_settings", "settings", expect={"ok": True, **{f"settings.{k}": {"$eq": v} for k, v in DEFAULTS.items()}}),
        clip("first_run.no_shortcuts", "shortcut", "list", save="shortcuts0",
             expect={"ok": True, "shortcuts": {"$len_ge": 10}, "app_running": False}),
        clip("first_run.config_status", "config", "status",
             expect={"ok": True, "sync_enabled": False, "app_running": False, "keys": {"$contains": "maxItems"}}),
        clip("first_run.cloud_not_in_local_edition", "cloud", "status", expect={"ok": True, "supported": False, "enabled": False}),
        # 还没有库：读命令只读打开、不建库，退出码 3 并说原因
        clip("first_run.list_before_library", "list", exit=3,
             expect={"ok": False, "error": "not_found", "message": {"$contains": "还没有剪贴板库"}}),
        clip("first_run.no_deck", "import-deck", exit=3,
             expect={"ok": False, "error": "not_found", "message": {"$contains": "没找到 Deck"}}),
    ],
}


def png(path: Path, w: int = 4, h: int = 3) -> bytes:
    raw = b"".join(b"\x00" + b"\xd0\x30\x30" * w for _ in range(h))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    data = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
    path.write_bytes(data)
    return data


def png_size(path: Path):
    try:
        head = path.read_bytes()[:24]
    except OSError:
        return None
    return struct.unpack(">II", head[16:24]) if head[:8] == b"\x89PNG\r\n\x1a\n" else None


def ids(got) -> list:
    return [it.get("id") for it in (got or {}).get("items", [])]


def data_phase(ce):
    """2. 写入读出：她的库从空开始（默认数据目录，不设隔离变量）。"""
    home = Path(str(ce.vars["home"]))
    data = home / "Library/Application Support/Clipbook"
    ce.check("first_run.reads_create_nothing", not data.exists(), str(data))
    picture = home / "Documents/截图 1.png"
    png(picture)
    t = ce.run(clip("data.add_text", "add", "--text", TEXT, "--no-fetch-title",
                    expect={"ok": True, "kind": "text", "deduplicated": False, "total": 1}))
    ln = ce.run(clip("data.add_link", "add", "--text", LINK, "--no-fetch-title", expect={"ok": True, "kind": "link", "total": 2}))
    ml = ce.run(clip("data.add_stdin", "add", "--stdin", stdin=MULTI, expect={"ok": True, "kind": "text", "total": 3}))
    im = ce.run(clip("data.add_image", "add", "--image", str(picture), expect={"ok": True, "kind": "image", "total": 4}))
    tid, lid, mid, iid = (x.get("id") for x in (t, ln, ml, im))
    ce.run(clip("data.add_same_dedupes", "add", "--text", TEXT, "--no-fetch-title",
                expect={"ok": True, "deduplicated": True, "id": tid, "total": 4}))
    got = ce.run(clip("data.list_newest_first", "list", expect={"ok": True, "total": 4}))
    ce.check("data.list_order", ids(got) == [tid, iid, mid, lid], json.dumps({"got": ids(got), "want": [tid, iid, mid, lid]}))
    got = ce.run(clip("data.search", "search", "会议纪要", expect={"ok": True, "total": 1}))
    ce.check("data.search_hits_text", ids(got) == [tid], json.dumps(ids(got)))
    ce.run(clip("data.show", "show", str(tid), expect={"ok": True, "item.text": TEXT, "item.kind": "text", "item.editable": True}))
    ce.run(clip("data.edit_text_and_title", "edit", str(lid), "--text", "https://example.com/handbook/v2", "--title", "员工手册",
                expect={"ok": True, "text_changed": True, "title_changed": True}))
    ce.run(clip("data.edit_read_back", "show", str(lid),
                expect={"item.text": "https://example.com/handbook/v2", "item.title": "员工手册", "item.kind": "link"}))
    ce.run(clip("data.edit_reclassifies", "edit", str(mid), "--text", "https://example.org/a", expect={"ok": True, "kind": "link"}))
    ce.run(clip("data.edit_back", "edit", str(mid), "--stdin", stdin=MULTI, expect={"ok": True, "kind": "text"}))
    ce.run(clip("data.pin", "pin", str(lid), expect={"ok": True, "pinned": True}))
    got = ce.run(clip("data.pinned_first", "list", expect={"ok": True, "total": 4}))
    ce.check("data.pinned_on_top", ids(got)[:1] == [lid], json.dumps(ids(got)))
    ce.run(clip("data.transform_one_line", "transform", str(mid), "one-line", expect={"ok": True}))
    ce.run(clip("data.transform_read_back", "show", str(mid), expect={"item.text": "多行笔记 第二行"}))
    mg = ce.run(clip("data.merge", "merge", str(tid), str(mid), expect={"ok": True, "id": {"$truthy": True}}))
    ce.run(clip("data.merge_read_back", "show", str(mg.get("id")), expect={"item.text": f"{TEXT}\n\n多行笔记 第二行"}))
    col = ce.run(clip("data.collection_create", "collection", "create", "工作", "--icon", "briefcase", "--color", "#2563eb",
                      expect={"ok": True}))
    ce.run(clip("data.collection_add", "collection", "add", "工作", str(tid), expect={"ok": True}))
    got = ce.run(clip("data.collections", "collections", expect={"ok": True}))
    rows = got.get("collections") or got.get("items") or []
    ce.check("data.collection_has_one", any(r.get("name") == "工作" and r.get("count") == 1 for r in rows),
             json.dumps({"create": col, "collections": rows}, ensure_ascii=False)[:600])
    out = home / "Documents/导出的图.png"
    ce.run(clip("data.export_image", "export", str(iid), "-o", str(out), expect={"ok": True}))
    ce.check("data.export_is_original_png", png_size(out) == (4, 3), f"{out}: {png_size(out)}")
    ce.run(clip("data.export_no_overwrite", "export", str(iid), "-o", str(out), exit=2, expect={"ok": False}))
    ce.run(clip("data.export_text_refused", "export", str(tid), "-o", str(home / "Documents/x.png"), exit=2, expect={"ok": False}))
    ce.run(clip("data.delete_needs_yes", "delete", str(iid), exit=2, expect={"ok": False, "error": "confirmation_required"}))
    ce.run(clip("data.delete", "delete", str(iid), "--yes", expect={"ok": True}))
    ce.run(clip("data.deleted_gone", "show", str(iid), exit=3, expect={"ok": False, "error": "not_found"}))
    # 清空只预演：置顶的链接与收藏夹里的那条保留，只会删合并出来那条和多行那条
    ce.run(clip("data.clear_dry_run", "clear", "--yes", "--dry-run",
                expect={"ok": True, "dry_run": True, "would_delete": 2, "would_keep": 2}))
    ce.run(clip("data.stats", "stats", expect={"ok": True, "total": 4, "pinned": 1, "kinds.link": 1, "kinds.text": 3,
                                               "kinds.image": 0}))
    ce.run(clip("data.status_after", "status", expect={"ok": True, "data.home": DATA, "data.database_exists": True,
                                                       "data.total": 4, "data.collections": 1, "data.pinned": 1}))
    ce.check("data.library_in_her_home", (data / "clipbook.sqlite3").is_file(), str(data / "clipbook.sqlite3"))


def prefs_phase(ce):
    """3. 设置与导出导入：每个一次性偏好域只写一次（直写偏好只能新建，见文件头）。"""
    home = Path(str(ce.vars["home"]))
    base = str(ce.vars["test_domain"])
    dom = {k: {"CLIPBOOK_PREFERENCES_SUITE": f"{base}.{k}"} for k in ("max", "ignore", "keys", "refuse", "moved", "bad")}
    ce.run(clip("prefs.max_items.set", "settings", "set", "maxItems", "200", env=dom["max"],
                expect={"ok": True, "previous": 50000, "value": 200}))
    ce.run(clip("prefs.max_items.persisted", "settings", env=dom["max"], expect={"settings.maxItems": 200, "settings.paused": False}))
    ce.run(clip("prefs.ignore.add", "ignore", "add", "com.example.passwords", env=dom["ignore"],
                expect={"ok": True, "ignored": ["com.example.passwords"]}))
    ce.run(clip("prefs.ignore.persisted", "ignore", "list", env=dom["ignore"], expect={"ignored": ["com.example.passwords"]}))
    ce.run(clip("prefs.shortcut.reserved_refused", "shortcut", "set", "paste", "cmd+shift+v", env=dom["keys"], exit=2,
                expect={"ok": False, "error": "invalid"}))
    ce.run(clip("prefs.shortcut.set", "shortcut", "set", "toggleWindow", "ctrl+opt+cmd+k", env=dom["keys"],
                expect={"ok": True, "set.keys": "⌃⌥⌘K", "set.scope": "application"}))
    got = ce.run(clip("prefs.shortcut.persisted", "shortcut", "list", env=dom["keys"], expect={"ok": True}))
    bound = {r.get("action"): (r.get("keys"), r.get("scope")) for r in got.get("shortcuts", []) if r.get("keys")}
    ce.check("prefs.shortcut.only_that_one", bound == {"toggleWindow": ("⌃⌥⌘K", "application")}, json.dumps(bound, ensure_ascii=False))
    # 导出：从改过的域导出到她的文稿；再导一次不加 --force 不覆盖
    out = home / "Documents/Clip 配置.json"
    ce.run(clip("config.export", "config", "export", "-o", str(out), env=dom["max"], expect={"ok": True, "bytes": {"$gt": 0}}))
    try:
        exported = json.loads(out.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        exported = {}
    # 导出只带改过的项：她只把最多保留改成了 200
    ce.check("config.export_carries_setting", exported.get("product") == "cyou.tianli.clipbook"
             and exported.get("values") == {"defaults.maxItems": 200}, json.dumps(exported, ensure_ascii=False)[:300])
    ce.run(clip("config.export_no_overwrite", "config", "export", "-o", str(out), env=dom["max"], exit=2, expect={"ok": False}))
    # 导入：要 --yes；坏文件拒绝、原配置不变；导进一个新的域（换了台 Mac）后读回 200 条、原配置先备份。
    # 读回在导入那一步自己的输出里（同一进程导完再读）：导入先写一次空的再写导入值，直写偏好只落第一次（见文件头），
    # 另起一步读不到导入值——是这里模拟偏好的限制，真机经 cfprefsd 没有这个问题（生产 --selftest 与 test-runtime.sh 覆盖）。
    ce.run(clip("config.import_needs_yes", "config", "import", str(out), env=dom["refuse"], exit=2,
                expect={"ok": False, "error": "confirmation_required"}))
    bad = home / "Documents/坏的配置.json"
    bad.write_text("{not json", encoding="utf-8")
    ce.run(clip("config.import_bad_refused", "config", "import", str(bad), "--yes", env=dom["bad"], exit=2,
                expect={"ok": False, "error": "invalid", "message": {"$contains": "原配置不变"}}))
    ce.run(clip("config.bad_left_defaults", "settings", env=dom["bad"], expect={"settings.maxItems": 50000}))
    ce.run(clip("config.import", "config", "import", str(out), "--yes", env=dom["moved"],
                expect={"ok": True, "imported": True, "settings.maxItems": 200, "settings.ignoredBundles": {"$eq": []},
                        "settings.shortcuts": {"$eq": []}, "app_running": False}))
    backups = sorted((home / "Library/Application Support/Clipbook/Configuration").glob("*/Backups/*/settings.json"))
    ce.check("config.import_backed_up_in_her_home", bool(backups), str(backups[:2]))

def check_update(ce, name: str, got: dict, expected_repo: str):
    source = (got or {}).get("source") or {}
    ce.check(f"{name}.public_github_channel", source.get("kind") == "github" and source.get("repository") == expected_repo,
             json.dumps({"source": source, "project.yaml": expected_repo}, ensure_ascii=False))
    if got.get("ok"):
        latest = got.get("latest") or {}
        url = str((got.get("upgrade") or {}).get("download_url") or latest.get("download_url") or "")
        ok = got.get("state") in ("up_to_date", "update_available", "ahead_of_channel") and bool(got.get("message")) \
            and bool(latest.get("version")) and url.startswith(f"https://github.com/{expected_repo}/releases/download/") \
            and url.endswith(".zip")
        ce.check(f"{name}.read_release", ok, json.dumps({k: got.get(k) for k in ("state", "message", "current", "latest")},
                                                       ensure_ascii=False, default=str)[:700])
    else:
        message = str(got.get("message") or "")
        reason = message.split("：", 1)[-1].strip()
        ok = got.get("error") == "check_incomplete" and message.startswith("检查未完成") and len(reason) >= 4 \
            and "Traceback" not in message
        ce.check(f"{name}.unreachable_says_why", ok, json.dumps({k: got.get(k) for k in ("error", "message", "exit_code")},
                                                                ensure_ascii=False)[:600])
    ce.notes.setdefault("update", {})[name] = {k: got.get(k) for k in ("ok", "state", "error", "message")}


def update_phase(ce):
    """4. 检查更新：包里写死的公开渠道；在线与断网各一次。"""
    text = (REPO / "project.yaml").read_text(encoding="utf-8")
    url = next((line.split(":", 1)[1].strip().strip("'\"") for line in text.splitlines()
                if line.strip().startswith("source_url:")), "")
    repo = url.removeprefix("https://github.com/").rstrip("/")
    online = ce.run(clip("update.check_ran", "update", "check", exit=[0, 1], timeout=60, expect={"command": "update check"}))
    offline = ce.run(clip("update.offline_ran", "update", "check", offline=True, exit=1, timeout=45,
                          expect={"ok": False, "error": "check_incomplete"}))
    check_update(ce, "update.online", online, repo)
    check_update(ce, "update.offline", offline, repo)


def candidate_note(ce):
    """被测包是公开本地版、与当前源码一致（只在测默认候选时核）。"""
    info = plistlib.loads((ce.app / "Contents/Info.plist").read_bytes())
    ce.check("package.public_local_edition", info.get("ClipDistribution") == "local", str(info.get("ClipDistribution")))
    if Path(str(ce.source)).resolve() != (REPO / CANDIDATE).resolve():
        return
    release = json.loads((REPO / CANDIDATE_DIR / "release.json").read_text())
    stale = stale_reason(release)
    ce.check("package.matches_source", not stale, stale or release["source_commit"])
    ce.notes["candidate"] = {k: release.get(k) for k in ("version", "build", "edition", "signature", "source_commit", "sha256", "filename")}


def steps(ce):
    candidate_note(ce)
    data_phase(ce)
    prefs_phase(ce)
    update_phase(ce)


def git(*args) -> subprocess.CompletedProcess:
    return subprocess.run(["git", *args], cwd=REPO, capture_output=True, text=True)


def stale_reason(release: dict | None) -> str:
    """候选包与当前源码不一致的原因；一致返回空串。"""
    if not release:
        return "没有 build/local-candidate/release.json"
    commit = release.get("source_commit", "")
    if git("cat-file", "-e", f"{commit}^{{commit}}").returncode:
        return f"release.json 的源码提交 {commit} 不在本仓"
    changed = git("diff", "--name-only", commit, "--", *INPUTS).stdout.split()  # 提交之后（含未提交的）源码改动
    return ("构建后源码改过：" + "、".join(changed[:5])) if changed else ""


def ensure_candidate():
    path = REPO / CANDIDATE_DIR / "release.json"
    release = json.loads(path.read_text()) if path.is_file() and (REPO / CANDIDATE).is_dir() else None
    why = stale_reason(release)
    if not why:
        return
    print(f"公开本地版候选要重出（{why}）：CLIP_LOCAL_RELEASE_DIR={CANDIDATE_DIR} bash release-local.sh", file=sys.stderr)
    log = REPO / "build/local-candidate-build.log"
    log.parent.mkdir(parents=True, exist_ok=True)
    with open(log, "w") as fh:
        r = subprocess.run(["bash", "release-local.sh"], cwd=REPO, env={**os.environ, "CLIP_LOCAL_RELEASE_DIR": CANDIDATE_DIR},
                           stdout=fh, stderr=subprocess.STDOUT)
    if r.returncode:
        sys.exit(f"公开本地版候选构建失败（退出码 {r.returncode}），见 {log}")


if __name__ == "__main__":
    if "--app" not in sys.argv:
        ensure_candidate()
    sys.path.insert(0, str(SHARED))
    import clean_env
    sys.exit(clean_env.main([__file__, *sys.argv[1:]]))
