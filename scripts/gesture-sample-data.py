#!/usr/bin/env python3
"""「照苹果的直觉来」样板页（docs/直觉操作-方案.html）要的内容：从本机 Clip 现取一份。

    python3 ~/Apps/clip/mac/scripts/gesture-sample-data.py

只读：跑 `clip stats|list|show --json`，不写库、不动剪贴板。
产出写 `~/Library/Application Support/Clipbook-sample/`（剪贴板历史里有聊天和个人材料，所以不放仓库）：
data.js 给样板页当脚本载入；thumbs/ 是预览图——图片记录用 sips 缩到 1400 像素，
文件记录用系统快速查看自己的渲染器（qlmanage -t）出图，样板页里按空格看到的就是快速查看会给的样子。
像密钥、口令的文字条目不带进来（凭证不落到别的文件里）。
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path.home() / "Dev"))
from tools.systime import stamp  # 系统时间（东八区），不跟终端的 TZ

OUT = Path.home() / "Library/Application Support/Clipbook-sample"
THUMBS = OUT / "thumbs"
CLIP = shutil.which("clip") or str(Path.home() / ".local/bin/clip")
RECENT = 90
PER_KIND = {"image": 10, "file": 10, "link": 10, "richText": 6, "code": 6, "color": 4}
MUST = [4181, 4176, 4174]  # 微信复制的图（刚修好的那条）、Sift 复制的 PDF、照片里复制的原片（还是路径）
SECRET_WORDS = re.compile(r"(sk-|ghp_|gho_|xox[bap]-|AKIA|PRIVATE KEY|BEGIN [A-Z ]+KEY|password|passwd|api[_-]?key|secret|token|bearer |密码|口令|验证码)", re.I)
TOKEN_LIKE = re.compile(r"^[A-Za-z0-9_\-.=+/:]{16,}$")


def clip(*argv, timeout=30):
    done = subprocess.run([CLIP, *argv, "--json"], capture_output=True, text=True, timeout=timeout)
    try:
        data = json.loads(done.stdout)
    except ValueError:
        sys.exit(f"clip {' '.join(argv)} 没有给出 JSON：{done.stderr.strip()[:200]}")
    if not data.get("ok"):
        return None
    return data


def secret_like(text):
    t = (text or "").strip()
    if SECRET_WORDS.search(t):
        return True
    if TOKEN_LIKE.match(t) and re.search(r"\d", t) and re.search(r"[A-Za-z]", t) and not t.startswith(("http://", "https://", "/")):
        return True
    return False


def thumb_image(src, dest):
    if dest.exists():
        return True
    r = subprocess.run(["sips", "-s", "format", "jpeg", "-Z", "1400", src, "--out", str(dest)], capture_output=True, timeout=60)
    return r.returncode == 0 and dest.exists()


def thumb_quicklook(src, dest):
    if dest.exists():
        return True
    with tempfile.TemporaryDirectory() as tmp:
        try:
            subprocess.run(["qlmanage", "-t", "-s", "1400", "-o", tmp, src], capture_output=True, timeout=25)
        except subprocess.TimeoutExpired:
            return False
        made = list(Path(tmp).glob("*.png"))
        if not made:
            return False
        shutil.move(str(made[0]), dest)
    return True


def size_mb(path):
    try:
        return round(os.path.getsize(path) / 1_000_000, 1)
    except OSError:
        return None


def main():
    THUMBS.mkdir(parents=True, exist_ok=True)
    stats = clip("stats")
    ids, seen = [], set()

    def take(rows):
        for row in rows:
            if row["id"] not in seen:
                seen.add(row["id"])
                ids.append(row["id"])

    take(clip("list", "--limit", str(RECENT))["items"])
    for kind, n in PER_KIND.items():
        got = clip("list", "--kind", kind, "--limit", str(n))
        take(got["items"] if got else [])
    take([{"id": i} for i in MUST])

    items, skipped = [], 0
    for i in ids:
        got = clip("show", str(i))
        if not got:
            continue
        it = got["item"]
        text = it.get("text") or ""
        if it["kind"] in ("text", "richText", "code") and secret_like(text):
            skipped += 1
            continue
        row = {
            "id": it["id"], "kind": it["kind"], "title": it.get("display_title") or "",
            "custom_title": it.get("title") or "", "app": it.get("app_name") or "", "bundle": it.get("app_bundle") or "",
            "at": it.get("created_at"), "pinned": bool(it.get("pinned")),
            "text": text[:4000], "chars": it.get("chars") or len(text), "lines": it.get("lines") or 1,
            "collections": it.get("collection_names") or [],
        }
        if it["kind"] == "link":
            row["url"] = it.get("url") or text.strip()
            row["link_title"] = it.get("link_title") or ""
        if it["kind"] == "image":
            row["w"], row["h"], row["bytes"] = it.get("width"), it.get("height"), it.get("bytes")
            src = it.get("image_path")
            if src and it.get("image_exists") and thumb_image(src, THUMBS / f"{i}.jpg"):
                row["thumb"] = f"thumbs/{i}.jpg"
        if it["kind"] == "file":
            files = it.get("files") or []
            row["files"] = [{"path": f["path"], "exists": bool(f.get("exists")), "mb": size_mb(f["path"]) if f.get("exists") else None} for f in files]
            first = next((f for f in files if f.get("exists")), None)
            if first and thumb_quicklook(first["path"], THUMBS / f"{i}.png"):
                row["thumb"] = f"thumbs/{i}.png"
            if first and re.search(r"\.(heic|jpe?g|png|tiff?|webp|gif)$", first["path"], re.I):
                row["is_image_file"] = True
        items.append(row)

    items.sort(key=lambda r: (not r["pinned"], r["at"] or ""), reverse=False)
    pinned = [r for r in items if r["pinned"]]
    rest = sorted((r for r in items if not r["pinned"]), key=lambda r: r["at"] or "", reverse=True)
    status = clip("status") or {}
    data = {
        "generated": stamp(),
        "version": (status.get("app") or {}).get("version"), "build": (status.get("app") or {}).get("build"),
        "total": stats["total"], "kinds": stats["kinds"], "pinned_total": stats.get("pinned"),
        "apps": stats["apps"][:9], "items": pinned + rest, "skipped_secret_like": skipped,
        "base": "file://" + str(OUT).replace(" ", "%20") + "/",
    }
    (OUT / "data.js").write_text("window.CLIP_SAMPLE = " + json.dumps(data, ensure_ascii=False) + ";\n", encoding="utf-8")
    print(json.dumps({"ok": True, "out": str(OUT / "data.js"), "items": len(items), "skipped_secret_like": skipped,
                      "thumbs": len(list(THUMBS.iterdir()))}, ensure_ascii=False))


if __name__ == "__main__":
    main()
