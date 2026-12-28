#!/usr/bin/env python3
"""build.py OUTDIR -- build an offscreen harness around the REAL carousel files in this checkout.

Real and unmodified: ThemeSlice, ThemeState, WallpaperState. Mechanical, asserted edits:
  ThemePicker.qml  PanelWindow -> Item (no layer shell offscreen), Quickshell.Wayland parts dropped
  ThemePreview.qml instrumentation lines on the wallpaper Image (Bench.*), nothing else
Stand-ins: Theme (the real cover* constants are read from Theme.qml), and a fake `Quickshell` /
`Quickshell.Io` module under support/imports so the real controllers run against a fake process backend.
"""
import os, pathlib, re, shutil, sys

HERE = pathlib.Path(__file__).resolve().parent
# THEME_PICKER_SRC points at another copy of the five QML files, e.g. `git show` output of an older commit.
SRC = pathlib.Path(os.environ.get("THEME_PICKER_SRC") or HERE.parents[1] / "quickshell/.config/quickshell")


def sub1(text, old, new):
    assert text.count(old) == 1, old
    return text.replace(old, new)


def build(out):
    out = pathlib.Path(out)
    out.mkdir(parents=True, exist_ok=True)
    p = (SRC / "ThemePicker.qml").read_text()
    p = sub1(p, "import Quickshell\nimport Quickshell.Wayland\n", "")
    p = sub1(p, "PanelWindow {\n  id: panel", "Item {\n  id: panel")
    p = sub1(p, "  anchors { top: true; bottom: true; left: true; right: true }\n"
                "  exclusionMode: ExclusionMode.Ignore\n"
                "  color: \"transparent\"\n", "  anchors.fill: parent\n")
    p = sub1(p, "  WlrLayershell.layer: WlrLayer.Overlay\n"
                "  WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive\n"
                "  WlrLayershell.namespace: panel.layerNamespace\n", "")
    (out / "ThemePicker.qml").write_text(p)

    v = (SRC / "ThemePreview.qml").read_text()
    inst = ("    property int _prev: 0\n"
            "    onStatusChanged: { Bench.img(wall, wall._prev); wall._prev = wall.status }\n"
            "    onSourceChanged: Bench.src(wall)\n"
            "    onOpacityChanged: if (opacity === 1) Bench.opaque(wall)\n"
            "    Component.onCompleted: Bench.reg(wall)\n"
            "    Component.onDestruction: Bench.unreg(wall)\n")
    v = sub1(v, "  Image {\n    id: wall\n", "  Image {\n    id: wall\n" + inst)
    (out / "ThemePreview.qml").write_text(v)
    for name in ("ThemeSlice.qml", "ThemeState.qml", "WallpaperState.qml"):
        shutil.copy(SRC / name, out / name)

    logic = SRC / "wallpaper/WallpaperLogic.js"
    if logic.exists():  # Older THEME_PICKER_SRC checkouts used the object index.
        (out / "wallpaper").mkdir(exist_ok=True)
        shutil.copy(logic, out / "wallpaper")

    t = (SRC / "Theme.qml").read_text()

    def prop(name, typ="real"):
        m = re.search(r"readonly property %s %s:\s*([^\n/]+?)\s*(//.*)?\n" % (typ, name), t)
        assert m, name
        return m.group(1).strip()

    cov = {n: prop(n) for n in ["coverSelectedW", "coverSelectedH", "coverSliceW", "coverSliceH", "coverSliceSpacing",
           "coverSkew", "coverSelectedBorder", "coverSliceBorder", "coverSideDim", "coverTopMargin",
           "coverLabelGap", "coverLabelFont", "coverFilterFont", "coverLabelH", "coverFilterH"]}
    cov["coverVisibleRadius"] = prop("coverVisibleRadius", "int")
    cov["coverLoadRadius"] = prop("coverLoadRadius", "int")
    theme = ["pragma Singleton", "import QtQuick", "QtObject {", "  id: root"]
    for n, val in cov.items():
        typ = "int" if n in ("coverVisibleRadius", "coverLoadRadius") else "real"
        theme.append(f"  readonly property {typ} {n}: {val}")
    theme += [
        "  readonly property real coverItemStep: root.coverSliceW + root.coverSliceSpacing",
        "  readonly property real coverScrimOpacity: 0.94",
        f"  readonly property int animFast: {prop('animFast', 'int')}",
        '  readonly property color bg: "#1e1e2e"', '  readonly property color bgDeep: "#11111b"',
        '  readonly property color borderActive1: "#89b4fa"', '  readonly property color text: "#cdd6f4"',
        '  readonly property color textDim: "#a6adc8"', '  readonly property color error: "#f38ba8"',
        '  readonly property string uiFamily: "sans-serif"', '  readonly property string glyphFamily: "sans-serif"',
        "}",
    ]
    (out / "Theme.qml").write_text("\n".join(theme) + "\n")
    shutil.copytree(HERE / "support/imports", out / "imports", dirs_exist_ok=True)
    shutil.copy(HERE / "support/Bench.qml", out / "Bench.qml")
    shutil.copy(HERE / "support/main.qml", out / "main.qml")
    (out / "qmldir").write_text(
        "singleton Theme Theme.qml\nsingleton ThemeState ThemeState.qml\nsingleton WallpaperState WallpaperState.qml\n"
        "singleton Bench Bench.qml\nThemePicker ThemePicker.qml\nThemeSlice ThemeSlice.qml\nThemePreview ThemePreview.qml\n")


if __name__ == "__main__":
    build(sys.argv[1])
