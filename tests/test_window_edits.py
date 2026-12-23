"""窗口里各个写入动作的接线：iCloud 归档、认字、抓标题只有运行中的 App 能走到，这里核对源码里都接上了。"""
from pathlib import Path

import pytest

SOURCE = (Path(__file__).parents[1] / "Sources/Native/AppModel.swift").read_text()


def body(signature: str) -> str:
    return SOURCE.split(signature, 1)[1].split("\n    }\n", 1)[0]


@pytest.mark.parametrize("signature", ["func saveDraft(for", "func saveAsNew(from", "func apply(_ t: Transform", "func merge(_ ids"])
def test_edits_in_the_window_are_archived(signature):
    assert "archive(" in body(signature)


@pytest.mark.parametrize("signature", ["func ingest(_ cap: Capture)", "func ingestDropped("])
def test_copy_and_drop_share_the_follow_up(signature):
    assert "recorded(" in body(signature)


def test_follow_up_archives_reads_images_and_fetches_titles():
    follow_up = body("private func recorded(")
    assert "archive(it)" in follow_up
    assert "readImages()" in follow_up
    assert "LinkTitle.fetch" in follow_up
