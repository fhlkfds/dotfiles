#!/usr/bin/env python3
"""Fixture tests for the locally collected Neovim and Herdr palettes."""

from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


REPO = Path(__file__).resolve().parent.parent
SCRIPT = REPO / "hypr/.config/hypr/scripts/application-keybinds"


def collect(source: str, environment: dict[str, str]) -> dict:
    result = subprocess.run([str(SCRIPT), source], check=True, text=True,
                            capture_output=True, env=environment)
    return json.loads(result.stdout)


def nvim_home(root: Path, init: str) -> dict[str, str]:
    """A private Neovim home: config, state and data live under root, never the real ones."""
    for name in ("config/nvim", "state", "data", "home"):
        (root / name).mkdir(parents=True, exist_ok=True)
    (root / "config/nvim/init.lua").write_text(init, encoding="utf-8")
    return {"PATH": os.environ["PATH"], "LANG": "C.UTF-8", "HOME": str(root / "home"),
            "XDG_CONFIG_HOME": str(root / "config"), "XDG_STATE_HOME": str(root / "state"),
            "XDG_DATA_HOME": str(root / "data"), "NVIM_LOG_FILE": os.devnull}


def seed_shada(env: dict[str, str]) -> Path:
    """Write a ShaDa file holding a global, a history entry and an old file, the way a real session does."""
    shada = Path(env["XDG_STATE_HOME"]) / "nvim/shada/main.shada"
    shada.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["nvim", "--headless", "-u", "NONE", "-i", str(shada),
                    "+lua vim.g.PERSIST_FLAG = 'yes'; vim.fn.histadd(':', 'seed command')",
                    "+edit /nonexistent-seed-file.txt", "+wshada!", "+qa!"],
                   check=True, env=env, capture_output=True, timeout=30)
    return shada


def snapshot(path: Path) -> tuple[str, int]:
    return hashlib.sha256(path.read_bytes()).hexdigest(), path.stat().st_mtime_ns


def live_neovim_rows(root: Path, env: dict[str, str]) -> set[tuple[str, str]]:
    result = collect("neovim", env)
    assert "error" not in result, result
    return {(item["shortcut"], item["description"]) for item in result["rows"]}


def plain_neovim_rows(root: Path, env: dict[str, str], shada: Path) -> set[tuple[str, str]]:
    """Maps from an ordinary headless Neovim reading a copy of shada: what a user's Neovim sees."""
    copy, out = root / "plain-copy.shada", root / "plain-maps.json"
    shutil.copyfile(shada, copy) if shada.exists() else copy.unlink(missing_ok=True)
    lua = ("local m = {} for _, map in ipairs(vim.api.nvim_get_keymap('n')) do m[#m + 1] = {lhs = map.lhs, desc = map.desc} end "
           f"vim.fn.writefile({{vim.json.encode(m)}}, {json.dumps(str(out))})")
    subprocess.run(["nvim", "--headless", "-i", str(copy), "+lua " + lua, "+qa!"], check=True, env=env,
                   capture_output=True, timeout=30)
    return {(f"Normal  {m['lhs']}", m["desc"]) for m in json.loads(out.read_text()) if m.get("desc")}


def test_live_neovim(root: Path) -> None:
    """Real headless Neovim over private synthetic config and state."""
    keep = "vim.keymap.set('n', '<leader>aa', function() end, { desc = 'first map' })\n"
    env = nvim_home(root, keep)
    rows = live_neovim_rows(root, env)
    assert ("Normal  \\aa", "first map") in rows, rows

    # Freshness: nothing is cached, so an edited config shows up on the very next call.
    (root / "config/nvim/init.lua").write_text(
        "vim.keymap.set('n', '<leader>bb', function() end, { desc = 'second map' })\n", encoding="utf-8")
    rows = live_neovim_rows(root, env)
    assert ("Normal  \\bb", "second map") in rows and ("Normal  \\aa", "first map") not in rows, rows

    # The probe must not rewrite the user's ShaDa (history, marks, registers) on exit,
    # and a damaged file cannot break it or leave temp files behind.
    shada = seed_shada(env)
    before = snapshot(shada)
    live_neovim_rows(root, env)
    live_neovim_rows(root, env)
    assert snapshot(shada) == before, "probe rewrote the ShaDa file"
    shada.write_bytes(b"not a shada file")
    damaged = snapshot(shada)
    assert ("Normal  \\bb", "second map") in live_neovim_rows(root, env)
    assert snapshot(shada) == damaged
    assert sorted(path.name for path in shada.parent.iterdir()) == ["main.shada"], "probe left ShaDa temp files"
    shada.unlink()

    # ShaDa is still read, so a config that loads it (:rshada) and maps on a persisted
    # global gets the same maps as a plain Neovim. The seed is proven first: Neovim run
    # directly on a copy of the state must see it, and must not without the file.
    rshada = ("vim.cmd('silent! rshada')\n"
              "if vim.g.PERSIST_FLAG == 'yes' then vim.keymap.set('n', '<leader>pp', function() end,"
              " { desc = 'persisted global' }) end\n")
    (root / "config/nvim/init.lua").write_text(rshada, encoding="utf-8")
    shada = seed_shada(env)
    sees = ("Normal  \\pp", "persisted global")
    assert sees in plain_neovim_rows(root, env, shada), "baseline Neovim does not see the seeded global"
    assert sees not in plain_neovim_rows(root, env, root / "absent.shada"), "control: seed leaked without the file"
    before = snapshot(shada)
    assert sees in live_neovim_rows(root, env)
    assert snapshot(shada) == before
    shada.unlink()
    assert sees not in live_neovim_rows(root, env)

    # A config that pins its own 'shadafile' is read from there and that file is left alone.
    pinned = root / "pinned.shada"
    seed_shada(env).rename(pinned)
    (root / "config/nvim/init.lua").write_text(
        f"vim.o.shadafile = {json.dumps(str(pinned))}\n" + rshada, encoding="utf-8")
    before = snapshot(pinned)
    assert sees in live_neovim_rows(root, env)
    assert snapshot(pinned) == before, "probe rewrote the config's own ShaDa file"

    # A config that errors partway still yields the maps defined before the error.
    (root / "config/nvim/init.lua").write_text(
        "vim.keymap.set('n', '<leader>ee', function() end, { desc = 'before error' })\n"
        "error('broken config')\n"
        "vim.keymap.set('n', '<leader>ff', function() end, { desc = 'after error' })\n", encoding="utf-8")
    rows = live_neovim_rows(root, env)
    assert ("Normal  \\ee", "before error") in rows and ("Normal  \\ff", "after error") not in rows, rows


def test_neovim_failure_recovery(root: Path) -> None:
    """A failing Neovim reports an error row; the next call with a working one succeeds."""
    stub = root / "stub-bin"
    stub.mkdir()
    (stub / "nvim").write_text("#!/bin/sh\necho 'E: simulated crash' >&2\nexit 3\n", encoding="utf-8")
    (stub / "nvim").chmod(0o755)
    env = nvim_home(root, "vim.keymap.set('n', '<leader>aa', function() end, { desc = 'first map' })\n")
    broken = collect("neovim", dict(env, PATH=f"{stub}:{env['PATH']}"))
    assert broken["rows"] == [] and "Could not read local Neovim maps" in broken["error"], broken
    assert ("Normal  \\aa", "first map") in live_neovim_rows(root, env)


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="application-keybinds-test.") as directory:
        root = Path(directory)
        nvim = root / "nvim.json"
        nvim.write_text(json.dumps([
            {"mode": "n", "lhs": "<leader>ff", "desc": "Find files"},
            {"mode": "i", "lhs": "<C-s>", "rhs": "<Cmd>write<CR>"},
            {"mode": "n", "lhs": "<leader>ff", "desc": "Find files"},
        ]), encoding="utf-8")
        env = dict(os.environ, APPLICATION_KEYBINDS_NVIM_JSON=str(nvim))
        result = collect("neovim", env)
        assert result["title"] == "Neovim keybindings"
        assert [(item["shortcut"], item["description"]) for item in result["rows"]] == [
            ("Insert  <C-s>", "<Cmd>write<CR>"),
            ("Normal  <leader>ff", "Find files"),
        ]

        defaults = root / "defaults.toml"
        defaults.write_text("""[keys]
prefix = "ctrl+b"
next_tab = "prefix+n"
focus_pane_left = "prefix+h"
""", encoding="utf-8")
        config = root / "config.toml"
        config.write_text("""[keys]
next_tab = "ctrl+alt+]"

[[keys.command]]
key = "prefix+g"
description = "open git status"
""", encoding="utf-8")
        env = dict(os.environ, APPLICATION_KEYBINDS_HERDR_DEFAULT_CONFIG=str(defaults),
                   HERDR_CONFIG=str(config))
        result = collect("herdr", env)
        assert result["title"] == "Herdr keybindings"
        assert {(item["shortcut"], item["description"]) for item in result["rows"]} == {
            ("ctrl+b", "prefix"), ("ctrl+alt+]", "next tab"),
            ("prefix+h", "focus pane left"), ("prefix+g", "open git status"),
        }
    print("ok: application keybinding collectors use only local fixture data")

    if shutil.which("nvim"):
        for test in (test_live_neovim, test_neovim_failure_recovery):
            with tempfile.TemporaryDirectory(prefix="application-keybinds-nvim.") as directory:
                test(Path(directory))
        print("ok: live Neovim probe is fresh, still reads ShaDa, never rewrites it and recovers from failure")
    else:
        print("skip: nvim not installed")


if __name__ == "__main__":
    main()
