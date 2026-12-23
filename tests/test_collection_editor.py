from pathlib import Path


def test_collection_editor_keyboard_actions():
    source = (Path(__file__).parents[1] / "Sources/Native/SidebarView.swift").read_text()
    editor = source.split("struct CollectionEditor: View", 1)[1]
    cancel, submit = editor.split("Button(collection == nil", 1)
    assert 'Button("取消") { dismiss() }' in cancel
    assert ".keyboardShortcut(.cancelAction)" in cancel
    assert ".keyboardShortcut(.defaultAction)" in submit
    assert ".disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)" in submit
