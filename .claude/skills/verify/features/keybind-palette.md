# Keybind palette

SUPER+K opens a full-screen palette listing every keybinding: its keys, its
description and what it runs. You can search it. Rows are ranked so the
essentials come first: keybindings, the launcher, the terminal, the browser
and so on. `keybinds-collector` builds the rows by merging `hyprctl binds`
with a replay of `conf/keybindings.lua`. `KeybindsState.qml` ranks and
searches them, using a ranking list that must match the collector's exactly.

## Sub-features

- `palette-collect`: the collector merges live binds with the Lua replay, recovers keycode-only binds, and caches by content hash.
- `palette-rank`: identical ranking lists in `keybinds-collector` and `KeybindsState.qml`; every description matches a rule.
- `palette-search`: searching rows in `KeybindsState`.
- `palette-refresh`: `KeybindsState` skips collector output that is byte-identical to what the current rows came from, and rebuilds after a fallback, a direct write or changed bytes.
- `palette-panel`: the full-screen panel that SUPER+K opens.

## How to get to it (user POV)

- Press SUPER+K.
- Pick `learn.keybindings` in lmenu (the "Keybindings" row under Learn).
- Type to search the palette, and press Escape to close it.

## Driving it with verify

Preconditions:

- `$V launch` printed `ready: run <id>`, and `$V doctor` printed `doctor: ok to drive`.
- `lua` and `python3` are installed. The test treats a missing Lua as a
  failure, not a skip.

- **Run the collector, ranking and cache checks.** Run
  `$V run --label keybinds-collector-test --timeout 120 -- python3 tests/keybinds-collector.test.py`.
  Its stdout must hold, in order:
  - `ok: identical priority ladders rank all 168 repository descriptions`;
  - `ok: all 178 bind keywords use documented flags and retain descriptions`;
  - the cache-miss, cache-hit, hash-move and corrupt-cache `ok:` lines;
  - `--- first 40 prioritized repository-fixture rows ---`, starting with
    `keybindings`, `application launcher`, `terminal`, `browser`.

  Offscreen the last step runs `KeybindsSmoke.qml`, which checks the palette
  state and prints `skip: Quickshell KeybindsPanel needs a desktop backend`
  for the panel window. Report `palette-search` as proven and `palette-panel`
  as unverified.
- **Check the refresh path headless.** Quickshell is not needed: the test runs
  the real `KeybindsState.qml` under Qt's `qml` with stand-in `Quickshell`
  modules. Run `$V run --label keybinds-refresh -- bash tests/keybinds-refresh.test.sh`.
  Expect `ok: KeybindsState skips unchanged collector output (49 checks)`.
  The verdict is the exit status: the smoke exits 42 only after all 49
  assertions pass, so it also passes with Qt's log output muted.
  `skip: qml is not installed` means `palette-refresh` is unverified.
  `KEYBINDS_STATE_QML=<file>` points it at another copy, for an A/B.
- **Show that the collector's dry-run still asks Hyprland.** Run
  `$V run --label collector-dry-run -- hypr/.config/hypr/scripts/keybinds-collector --dry-run --limit 5`.
  Expect FAIL (exit 1). `calls.log` holds `hyprctl binds -j`, and stderr says
  `Command '['hyprctl', 'binds', '-j']' returned non-zero exit status 1.`
  A fixture-safe run needs `--binds-json <file>` and `--keymap-summary <file>`,
  which the test above builds.
- **Check the palette's search state.** Run
  `$V smoke Keybinds --expect 'ok: KeybindsState fixture build and search'`.
  With `QT_QPA_PLATFORM=offscreen` it passes and prints the `skip:` line for
  the panel. The panel itself is unverified headless, because it needs the
  Wayland layer shell. Without offscreen the smoke also loads
  `KeybindsPanel.qml` and fails if it does not compile.

## Gotchas

- `--dry-run` on the collector means "don't write the cache". It doesn't
  mean "don't call Hyprland". Without `--binds-json` it runs `hyprctl binds -j`
  and, for the keymap, `hyprctl devices -j`.
- `qmllint` isn't installed on this machine, so the test prints
  `skip: qmllint is not installed`. The palette QML isn't linted.
- A new keybinding description must match a rule in the ranking list, or it
  sorts last. The ranking check above proves that for every description in
  `conf/keybindings.lua`, replayed through `keybinds-replay.lua`.
