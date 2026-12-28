#!/usr/bin/env bash
# Runs the real hyprland.start handler from autostart.lua against a fake hl and
# checks what login launches: the full inventory, workspace rules, conditional
# services, order and the number of systemctl client starts.
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
autostart="$repo_root/hypr/.config/hypr/conf/autostart.lua"

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

command -v lua >/dev/null 2>&1 || {
  printf 'skip: lua is not installed\n'
  exit 0
}

if command -v luac >/dev/null 2>&1; then
  luac -p "$autostart" || fail 'autostart.lua does not parse'
fi

lua - "$autostart" <<'LUA' || fail 'autostart fixture failed'
local path = assert(arg[1])
local handlers, calls = {}, {}

hl = {
    on = function(event, fn)
        handlers[event] = handlers[event] or {}
        table.insert(handlers[event], fn)
    end,
    exec_cmd = function(command, rules)
        table.insert(calls, { command = command, workspace = rules and rules.workspace })
    end,
}

assert(loadfile(path))()
assert(handlers["hyprland.start"] and #handlers["hyprland.start"] == 1,
    "autostart must register exactly one hyprland.start handler")
assert(next(handlers, next(handlers)) == nil, "autostart registers other events")
assert(#calls == 0, "nothing may launch before the start event")

handlers["hyprland.start"][1]()

local batch = "systemctl --user start --no-block night-light-schedule.timer"
    .. " location-detect.service wallpaper-sync.timer wallpaper-sync.path"
local voice = "systemctl --user -q is-enabled voice-captions.service"
    .. " && systemctl --user start --no-block voice-captions.service"

-- Expected launches in order; w is the workspace rule, nil for no rules.
local expected = {
    { "$HOME/.local/bin/hypr-wallpaper-picker restore" },
    { "wl-paste --type text --watch $HOME/.config/hypr/scripts/clipboard-store.sh" },
    { "wl-paste --type image --watch $HOME/.config/hypr/scripts/clipboard-store.sh" },
    { "quickshell" },
    { "$HOME/.config/hypr/scripts/hypridle-profile daemon" },
    { "$HOME/.local/bin/desktop-mode daemon" },
    { "~/.config/hypr/scripts/spotify-notify.sh" },
    { "$HOME/.config/hypr/scripts/hypr-monitor-watch.py" },
    { "systemctl --user start hyprpolkitagent.service" },
    { batch },
    { voice },
    { "kitty", "1 silent" },
    { "helium-browser", "2 silent" },
    { "spotify", "9 silent" },
    { "virt-manager", "6 silent" },
    { "hermes", "6 silent" },
    { "obsidian", "3 silent" },
    { "t3code", "4 silent" },
    { "udiskie --automount --notify --no-tray" },
    { "cua-driver serve" },
}

local function show(call)
    return call.command .. (call.workspace and (" [" .. call.workspace .. "]") or "")
end

for i, want in ipairs(expected) do
    local got = calls[i]
    assert(got, "missing launch #" .. i .. ": " .. want[1])
    assert(got.command == want[1] and got.workspace == want[2],
        ("launch #%d: want %s, got %s"):format(i, want[1] .. (want[2] and (" [" .. want[2] .. "]") or ""), show(got)))
end
assert(#calls == #expected, ("want %d launches, got %d; extra: %s"):format(
    #expected, #calls, calls[#expected + 1] and show(calls[#expected + 1]) or ""))

local index = {}
for i, call in ipairs(calls) do
    index[call.command] = i
end

-- Security, clipboard and shell services still start before every GUI app.
local first_app = index["kitty"]
for _, name in ipairs({
    "systemctl --user start hyprpolkitagent.service",
    "quickshell",
    "wl-paste --type text --watch $HOME/.config/hypr/scripts/clipboard-store.sh",
    "wl-paste --type image --watch $HOME/.config/hypr/scripts/clipboard-store.sh",
}) do
    assert(index[name] < first_app, name .. " must start before the GUI apps")
end

-- Kitty leads the seven GUI workspace apps, which keep their relative order.
local apps = {}
for _, call in ipairs(calls) do
    if call.workspace then
        table.insert(apps, call.command)
    end
end
assert(#apps == 7, "expected seven workspace apps, got " .. #apps)
assert(table.concat(apps, ",") == "kitty,helium-browser,spotify,virt-manager,hermes,obsidian,t3code",
    "GUI app order changed: " .. table.concat(apps, ","))

-- Only the polkit start, the one batch and the voice-captions guard call
-- systemctl: three clients instead of five.
local systemctl = 0
for _, call in ipairs(calls) do
    if call.command:find("systemctl", 1, true) then
        systemctl = systemctl + 1
    end
end
assert(systemctl == 3, "systemctl client starts: want 3, got " .. systemctl)

-- Polkit stays a separate, blocking request; the batch never waits.
assert(not batch:find("hyprpolkitagent", 1, true), "polkit must not join the batch")
assert(batch:find("--no-block", 1, true), "batched start must not block")

-- Voice captions stay conditional, never part of the unconditional batch.
assert(voice:find("is-enabled voice-captions.service &&", 1, true), "voice captions lost its guard")
assert(not batch:find("voice-captions", 1, true), "voice captions leaked into the batch")

for _, call in ipairs(calls) do
    assert(not call.command:find("sleep", 1, true), "no arbitrary sleeps: " .. call.command)
end
LUA

printf 'ok: autostart fixtures\n'
