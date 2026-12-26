#!/usr/bin/env python3
"""Fixture checks for the layout14 lock-screen label commands and their helper scripts.

Hyprlock runs each `cmd[update:1000]` label as `/bin/sh -c <command>` once per second,
so every process a label starts is paid ten times a second. This test pins two things:

* the output of every label (bytes and exit status) is the one the old
  `echo "$(...)"` wrappers produced, and
* the labels and scripts do not start processes they do not need.

Everything runs against stand-ins. PATH holds only stubs and links to harmless real
tools, so a real pkill, curl, magick or playerctl cannot be reached, and the cover-art
paths and battery path are pointed into the scratch directory.
"""

from __future__ import annotations

import datetime as dt
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LAYOUT = ROOT / "hyprlock/.config/hyprlock/layouts/layout14.conf"
HYPRLOCK_CONF = ROOT / "hypr/.config/hypr/hyprlock.conf"
SCRIPTS = ROOT / "hyprlock/.config/hyprlock/scripts"

failures = 0


def check(name: str, ok: bool, detail: str = "") -> None:
    global failures
    if ok:
        print(f"ok   {name}")
    else:
        failures += 1
        print(f"FAIL {name}" + (f": {detail}" if detail else ""))


# The commands the layout ran before the trim: each wrapped its command in echo "$(...)".
LEGACY = [
    'echo "<span>$(date +"%I")</span>"',
    'echo "<span>$(date +":%M")</span>"',
    'echo -e "$(date +"%A, %B %d")"',
    'echo "$($HOME/.config/hyprlock/scripts/playerctlock.sh --source)"',
    'echo "$($HOME/.config/hyprlock/scripts/playerctlock.sh --title)"',
    'echo "$($HOME/.config/hyprlock/scripts/playerctlock.sh --artist)"',
    'echo "$($HOME/.config/hyprlock/scripts/playerctlock.sh --status)"',
    'echo -e "$($HOME/.config/hyprlock/scripts/battery.sh)"',
    'echo "$($HOME/.config/hyprlock/scripts/weather.sh)"',
    'echo "$($HOME/.config/hyprlock/scripts/location.sh)"',
]
HOUR, MINUTE, DAY, SOURCE, TITLE, ARTIST, STATUS, BATTERY, WEATHER, LOCATION = range(10)
DIRECT = (HOUR, MINUTE, DAY, BATTERY, WEATHER, LOCATION)
BATTERY_ICONS = ["󰂃", "󰁺", "󰁻", "󰁼", "󰁽", "󰁾", "󰁿", "󰂀", "󰂁", "󰁹"]


def expand_labels() -> list[tuple[int, str]]:
    """Return (update_ms, command) for each cmd label, with hyprlang $variables expanded."""
    defs = dict(re.findall(r"^\s*\$([A-Za-z0-9_]+)\s*=\s*(.*?)\s*$", HYPRLOCK_CONF.read_text(), re.M))
    labels = []
    for line in LAYOUT.read_text().splitlines():
        match = re.match(r"^\s*text\s*=\s*cmd\[update:(\d+)\]\s?(.*)$", line)
        if not match:
            continue
        command = match.group(2)
        for _ in range(3):
            for name in sorted(defs, key=len, reverse=True):
                command = re.sub(r"\$" + re.escape(name) + r"(?![A-Za-z0-9_])", lambda _m, n=name: defs[n], command)
        labels.append((int(match.group(1)), command))
    return labels


STUB_PRELUDE = '#!/bin/bash\n[[ -n ${STUB_LOG:-} ]] && printf "%s %s %s %s\\n" "${0##*/}" "$$" "$PPID" "$*" >>"$STUB_LOG"\n'
STUBS = {
    "pkill": "exit 0\n",
    # The cover refresh checks that the files it builds are not empty, so the stand-in writes bytes.
    "magick": 'for a; do last=$a; done; printf PNG >"$last"; exit 0\n',
    "curl": r"""
out=; url=
while (($#)); do case $1 in
  -o|-so|-fso) out=$2; shift 2;;
  --url) url=$2; shift 2;;
  --connect-timeout|--max-time|--proto|--proto-redir) shift 2;;
  http*) url=$1; shift;;
  *) shift;;
esac; done
[[ ${CURL_MODE:-ok} == offline ]] && { echo "curl: (6) Could not resolve host" >&2; exit 6; }
case $url in
  *ipinfo.io*) printf '%s' "${CURL_LOCATION_JSON:-{\"city\":\"Springfield\",\"country\":\"US\"\}}";;
  *wttr.in*) printf '%s\n' "${CURL_WEATHER:-Sunny +21C}";;
  *) [[ -n $out ]] && printf PNG >"$out";;
esac
""",
    "playerctl": r"""
mode=${PLAYERCTL_MODE:-none}
[[ $mode == none ]] && { echo "No players found" >&2; exit 1; }
[[ $1 == -p ]] && shift 2
case $1 in
  -l) printf '%b\n' "${PLAYERCTL_PLAYERS-spotify.instance42}";;
  status) [[ $mode == playing ]] && echo Playing || echo Paused;;
  metadata)
    key=${3#\{\{}; key=${key%\}\}}; key=${key// /}
    case $key in
      xesam:title) printf '%s\n' "${PLAYERCTL_TITLE-A Fixture Title Longer Than Fifteen}";;
      xesam:artist) printf '%s\n' "${PLAYERCTL_ARTIST-A Fixture Artist Longer Than Twenty}";;
      mpris:trackid) printf '%s\n' "${PLAYERCTL_TRACKID-/org/mpris/MediaPlayer2/spotify/track/abc}";;
      mpris:artUrl) printf '%s\n' "https://example.invalid/art";;
    esac;;
esac
exit 0
""",
}


class Fixture:
    def __init__(self, root: Path) -> None:
        self.root = root
        self.bin = root / "bin"
        self.home = root / "home"
        self.log = root / "stub.log"
        self.power = root / "power_supply/BAT0"
        self.bin.mkdir()
        self.power.mkdir(parents=True)
        # `sh` as bash, the way Arch ships /bin/sh.
        (root / "sh").mkdir()
        (root / "sh/sh").symlink_to(shutil.which("bash") or "/usr/bin/bash")
        for tool in ("bash", "jq", "dirname", "mkdir", "mv", "rm", "sleep"):
            found = shutil.which(tool)
            assert found, f"{tool} is required by this test"
            (self.bin / tool).symlink_to(found)
        real = {tool: shutil.which(tool) for tool in ("date", "stat", "cat", "grep")}
        assert all(real.values()), real
        for name, body in STUBS.items():
            self.write_stub(name, body)
        # Logging passthroughs: they record the call, then run the real tool.
        self.write_stub("stat", f'exec {shlex.quote(real["stat"])} "$@"\n')
        self.write_stub("cat", f'exec {shlex.quote(real["cat"])} "$@"\n')
        self.write_stub("grep", f'exec {shlex.quote(real["grep"])} "$@"\n')
        self.write_stub(
            "date",
            f'[[ -n ${{FIXTURE_EPOCH:-}} ]] && exec {shlex.quote(real["date"])} -d "@$FIXTURE_EPOCH" "$@"\nexec {shlex.quote(real["date"])} "$@"\n',
        )
        # Scripts under test, copied so their fixed paths can point into the scratch tree.
        target = self.home / ".config/hyprlock/scripts"
        target.mkdir(parents=True)
        for name in ("playerctlock.sh", "battery.sh", "weather.sh", "location.sh"):
            shutil.copy2(SCRIPTS / name, target / name)
        # Cover art. Builds with HYDE_MPRIS_THUMB take it from the environment; older ones hard-code
        # /tmp/hyde-mpris, so rewrite those two assignments (the count guards against drift).
        self.thumb_env = "HYDE_MPRIS_THUMB" in (target / "playerctlock.sh").read_text()
        if not self.thumb_env:
            self.redirect(
                target / "playerctlock.sh", r"^(THUMB(?:_BLURRED)?=)/tmp/(\S*)$",
                lambda m: m.group(1) + shlex.quote(f"{root}/{m.group(2)}"), 2,
            )
        self.redirect(
            target / "battery.sh", r"/sys/class/power_supply/(BAT0/\w+)",
            lambda m: shlex.quote(f"{root}/power_supply/{m.group(1)}"), 2,
        )
        self.set_battery(77, "Discharging")

    def write_stub(self, name: str, body: str) -> None:
        path = self.bin / name
        path.write_text(STUB_PRELUDE + body)
        path.chmod(0o755)

    @staticmethod
    def redirect(path: Path, pattern: str, replacement, expected: int) -> None:
        """Point a script's fixed absolute paths at the scratch tree; the count guards against drift."""
        text, count = re.subn(pattern, replacement, path.read_text(), flags=re.M)
        assert count == expected, f"{path.name}: expected {expected} path rewrites, got {count}"
        path.write_text(text)

    def set_battery(self, capacity: int | None, status: str = "Discharging") -> None:
        for name in ("capacity", "status"):
            (self.power / name).unlink(missing_ok=True)
        if capacity is not None:
            (self.power / "capacity").write_text(f"{capacity}\n")
            (self.power / "status").write_text(f"{status}\n")

    def env(self, **extra: str) -> dict[str, str]:
        # The layout writes $HOME unquoted, so a scratch path with spaces would split. HOME is "." and
        # every run starts in the scratch home, so the commands stay exactly as the layout spells them.
        base = {
            "PATH": str(self.bin),
            "HOME": ".",
            "LC_ALL": "C",
            "TZ": "UTC",
            "STUB_LOG": str(self.log),
        }
        if self.thumb_env:
            base["HYDE_MPRIS_THUMB"] = str(self.root / "hyde-mpris")
        base.update(extra)
        return base

    def popen(self, argv: list[str], **extra: str) -> subprocess.Popen[bytes]:
        return subprocess.Popen(
            argv, env=self.env(**extra), cwd=self.home, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
        )

    def run(self, command: str, **extra: str) -> subprocess.CompletedProcess[bytes]:
        return subprocess.run(
            [str(self.root / "sh/sh"), "-c", command],
            env=self.env(**extra),
            cwd=self.home,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            timeout=30,
        )

    def calls(self, tool: str) -> list[list[str]]:
        if not self.log.exists():
            return []
        rows = [line.split(" ", 3) for line in self.log.read_text().splitlines()]
        return [row for row in rows if row[0] == tool]

    def reset_log(self) -> None:
        self.log.unlink(missing_ok=True)


def both(fx: Fixture, index: int, label: str, **extra: str) -> tuple[subprocess.CompletedProcess[bytes], subprocess.CompletedProcess[bytes]]:
    return fx.run(label, **extra), fx.run(LEGACY[index], **extra)


def main() -> int:
    labels = expand_labels()

    # -- Static wiring: frequency and shape of the ten labels.
    check("ten command labels", len(labels) == 10, str(len(labels)))
    check("every label still updates every second", all(ms == 1000 for ms, _ in labels), str([ms for ms, _ in labels]))
    commands = [command for _, command in labels]
    for index in DIRECT:
        check(
            f"label {index} is a single command with no echo wrapper",
            not re.search(r"\$\(|\||;|&|\becho\b", commands[index]),
            commands[index],
        )
    for index in (SOURCE, TITLE, ARTIST, STATUS):
        # playerctlock.sh exits 1 when Spotify is absent, so these keep the wrapper whose status is always 0.
        check(f"music label {index} keeps its wrapper", commands[index] == LEGACY[index], commands[index])
    check("date labels name no extra shell", all(commands[i].startswith("date '+") for i in (HOUR, MINUTE, DAY)))

    with tempfile.TemporaryDirectory(prefix="hyprlock-labels-test.") as scratch:
        fx = Fixture(Path(scratch))

        # -- Dates: edges of hour, midnight, month, leap day and year, against Python as the oracle.
        epochs = [
            dt.datetime(2024, 2, 29, 23, 59, 59, tzinfo=dt.timezone.utc),
            dt.datetime(2024, 3, 1, 0, 0, 0, tzinfo=dt.timezone.utc),
            dt.datetime(2026, 12, 31, 23, 59, 59, tzinfo=dt.timezone.utc),
            dt.datetime(2027, 1, 1, 0, 0, 0, tzinfo=dt.timezone.utc),
            dt.datetime(2026, 12, 26, 12, 0, 0, tzinfo=dt.timezone.utc),
            dt.datetime(2026, 12, 26, 0, 5, 9, tzinfo=dt.timezone.utc),
            dt.datetime(2026, 12, 26, 13, 7, 0, tzinfo=dt.timezone.utc),
            dt.datetime(2026, 1, 5, 9, 4, 0, tzinfo=dt.timezone.utc),
        ]
        date_ok = True
        detail = ""
        for moment in epochs:
            want = [
                f"<span>{moment:%I}</span>\n",
                f"<span>:{moment:%M}</span>\n",
                f"{moment:%A, %B %d}\n",
            ]
            for index, expected in zip((HOUR, MINUTE, DAY), want):
                new, old = both(fx, index, commands[index], FIXTURE_EPOCH=str(int(moment.timestamp())))
                if not (new.stdout == old.stdout == expected.encode() and new.returncode == old.returncode == 0):
                    date_ok = False
                    detail = f"{moment} label {index}: new={new.stdout!r} old={old.stdout!r} want={expected!r}"
        check("date labels match the old output at hour, midnight, month, leap-day and year edges", date_ok, detail)
        new, old = both(fx, HOUR, commands[HOUR], FIXTURE_EPOCH=str(int(epochs[0].timestamp())), TZ="Pacific/Auckland")
        check("date labels follow TZ", new.stdout == old.stdout == b"<span>12</span>\n", f"{new.stdout!r} {old.stdout!r}")

        fx.reset_log()
        proc = fx.popen([str(fx.root / "sh/sh"), "-c", commands[HOUR]])
        proc.communicate()
        logged = fx.calls("date")
        check("hour label runs date in the shell's own process", len(logged) == 1 and logged[0][1] == str(proc.pid), f"{logged} pid={proc.pid}")

        # -- Battery.
        battery_ok = True
        detail = ""
        for capacity in (0, 5, 9, 10, 55, 77, 99, 100):
            for status in ("Charging", "Discharging", "Full", "Not charging"):
                fx.set_battery(capacity, status)
                new, old = both(fx, BATTERY, commands[BATTERY])
                # 100% is index 10, past the ten icons: the percentage prints with no icon, as before.
                icon = "󰂄" if status == "Charging" else (BATTERY_ICONS[capacity // 10] if capacity < 100 else "")
                want = f"{capacity}% {icon}\n".encode()
                if not (new.stdout == old.stdout == want and new.returncode == old.returncode == 0):
                    battery_ok = False
                    detail = f"{capacity} {status}: new={new.stdout!r} old={old.stdout!r} want={want!r}"
        check("battery label matches the old output across levels and statuses", battery_ok, detail)
        fx.set_battery(77, "Discharging")
        fx.reset_log()
        fx.run(commands[BATTERY])
        check("battery script reads sysfs without cat", not fx.calls("cat"), str(fx.calls("cat")))
        fx.set_battery(None)
        new, old = both(fx, BATTERY, commands[BATTERY])
        check("battery label with no battery matches the old output", new.stdout == old.stdout and new.returncode == old.returncode == 0, f"{new.stdout!r} {old.stdout!r}")

        # -- Weather and location: disabled, online, cached, stale, offline, corrupt.
        for index, enable, cache, fresh, default in (
            (WEATHER, "HYPRLOCK_ENABLE_WEATHER", "wttr_cache.txt", "Sunny +21C\n", "Weather unavailable\n"),
            (LOCATION, "HYPRLOCK_ENABLE_LOCATION", "ip_cache.txt", "US, Springfield\n", "Location unavailable\n"),
        ):
            name = "weather" if index == WEATHER else "location"
            cache_file = fx.home / ".cache" / cache
            shutil.rmtree(fx.home / ".cache", ignore_errors=True)
            fx.reset_log()
            new, old = both(fx, index, commands[index])
            check(f"{name} label is neutral and offline by default", new.stdout == old.stdout == default.encode() and not fx.calls("curl"), f"{new.stdout!r}")
            fx.reset_log()
            new = fx.run(commands[index], **{enable: "1"})
            check(f"{name} label fetches once when enabled", new.stdout == fresh.encode() and len(fx.calls("curl")) == 1, f"{new.stdout!r} {fx.calls('curl')}")
            fx.reset_log()
            new, old = both(fx, index, commands[index], **{enable: "1"})
            check(f"{name} label serves a fresh cache without curl or date", new.stdout == old.stdout == fresh.encode() and not fx.calls("curl") and not fx.calls("date"), f"{new.stdout!r} {fx.calls('curl')} {fx.calls('date')}")
            fx.reset_log()
            proc = fx.popen([str(fx.root / "sh/sh"), "-c", commands[index]], **{enable: "1"})
            proc.communicate()
            statted = fx.calls("stat")
            check(f"{name} label runs its script in the shell's own process", len(statted) == 1 and statted[0][2] == str(proc.pid), f"{statted} pid={proc.pid}")
            past = time.time() - 90000
            os.utime(cache_file, (past, past))
            fx.reset_log()
            new = fx.run(commands[index], **{enable: "1", "CURL_WEATHER": "Rain +3C", "CURL_LOCATION_JSON": '{"city":"Shelbyville","country":"US"}'})
            stale_want = ("Rain +3C\n" if index == WEATHER else "US, Shelbyville\n").encode()
            check(f"{name} label refetches a cache older than a day", new.stdout == stale_want and len(fx.calls("curl")) == 1, f"{new.stdout!r}")
            fx.reset_log()
            new, old = both(fx, index, commands[index], **{enable: "1", "CURL_MODE": "offline"})
            check(f"{name} label keeps the fresh cache while offline", new.stdout == old.stdout == stale_want and not fx.calls("curl"))
            os.utime(cache_file, (past, past))
            new, old = both(fx, index, commands[index], **{enable: "1", "CURL_MODE": "offline"})
            check(f"{name} label falls back to its neutral text when stale and offline", new.stdout == old.stdout == default.encode(), f"{new.stdout!r} {old.stdout!r}")
            cache_file.write_text("x" * 500 + "\n")
            new, old = both(fx, index, commands[index], **{enable: "1", "CURL_MODE": "offline"})
            check(f"{name} label rejects a corrupt cache", new.stdout == old.stdout == default.encode(), f"{new.stdout!r} {old.stdout!r}")

        # -- The two known differences from the old wrappers: neither changes what a real lock screen shows.
        # 1. Text that is exactly an echo option: the old wrapper swallowed it, the direct command shows it.
        shutil.rmtree(fx.home / ".cache", ignore_errors=True)
        new = fx.run(commands[WEATHER], HYPRLOCK_ENABLE_WEATHER="1", CURL_WEATHER="-n")
        check("weather text that looks like an echo option is shown as text", new.stdout == b"-n\n", f"{new.stdout!r}")
        # 2. A script that cannot run: the old wrapper printed a blank line with status 0, the direct command prints
        #    nothing with status 126/127. Hyprlock trims the text and ignores the status, so the label looks the same.
        script_path = fx.home / ".config/hyprlock/scripts/battery.sh"
        moved = script_path.with_name("battery.sh.off")
        script_path.rename(moved)
        try:
            new, old = both(fx, BATTERY, commands[BATTERY])
        finally:
            moved.rename(script_path)
        check("a missing script leaves the same blank label once trimmed", new.stdout.strip() == old.stdout.strip() == b"" and new.returncode in (126, 127), f"{new.stdout!r} {new.returncode} {old.stdout!r}")

        # -- Music: no player, playing, paused, odd names, odd titles.
        MUSIC = (SOURCE, TITLE, ARTIST, STATUS)
        fx.reset_log()
        for index in MUSIC:
            new, old = both(fx, index, commands[index])
            check(f"music label {index} with no player matches the old output", new.stdout == old.stdout == b"Not playing on Spotify\n" and new.returncode == old.returncode == 0, f"{new.stdout!r}")
        check("no player run starts no grep", not fx.calls("grep"), str(fx.calls("grep")))
        # Title is cut to 15 characters plus "...", artist to 20.
        expected = {
            "playing": {SOURCE: "Spotify \uf1bc\n", TITLE: "A Fixture Title...\n", ARTIST: "A Fixture Artist Lon\n", STATUS: "⏸\n"},
            "paused": {SOURCE: "Spotify \uf1bc\n", TITLE: "A Fixture Title...\n", ARTIST: "A Fixture Artist Lon\n", STATUS: "▶\n"},
        }
        for mode, wants in expected.items():
            ok = True
            detail = ""
            for index, want in wants.items():
                fx.reset_log()
                new, old = both(fx, index, commands[index], PLAYERCTL_MODE=mode)
                if not (new.stdout == old.stdout == want.encode() and new.returncode == old.returncode == 0):
                    ok = False
                    detail = f"{mode} label {index}: new={new.stdout!r} old={old.stdout!r} want={want!r}"
            check(f"music labels match the old output while {mode}", ok, detail)
        odd_titles = [
            'He said "hi" $HOME `id` \\n',
            "*** glob [a-z] ? ***",
            "-n -e leading dashes",
            "日本語のタイトル🎵 with emoji",
            "",
            "tab\there and  double  space",
        ]
        ok = True
        detail = ""
        for title in odd_titles:
            new, old = both(fx, TITLE, commands[TITLE], PLAYERCTL_MODE="playing", PLAYERCTL_TITLE=title)
            # bash counts bytes under LC_ALL=C, so cut the bytes the same way.
            want = (title.encode()[:15] + b"...\n") if title else b"\n"
            if not (new.stdout == old.stdout == want):
                ok = False
                detail = f"{title!r}: new={new.stdout!r} old={old.stdout!r} want={want!r}"
        check("title label prints quotes, globs, dashes, emoji and blanks unchanged", ok, detail)
        for players, want in (
            ("spotify", True), ("spotify.instance9", True), ("vlc\\nspotify.instance3", True), ("notspotify", True),
            ("SPOTIFY", False), ("vlc\\nfirefox.instance1", False), ("", False),
        ):
            new, old = both(fx, STATUS, commands[STATUS], PLAYERCTL_MODE="playing", PLAYERCTL_PLAYERS=players)
            wanted = b"\xe2\x8f\xb8\n" if want else b"Not playing on Spotify\n"
            check(f"Spotify detection for players {players!r}", new.stdout == old.stdout == wanted, f"{new.stdout!r} {old.stdout!r}")
        fx.reset_log()
        fx.run(commands[STATUS], PLAYERCTL_MODE="playing")
        check("a playing run starts no grep", not fx.calls("grep"), str(fx.calls("grep")))
        check("playing label asks playerctl for the player list once", sum(1 for row in fx.calls("playerctl") if row[3] == "-l") == 1, str(fx.calls("playerctl")))
        script = str(fx.home / ".config/hyprlock/scripts/playerctlock.sh")
        for option in ("--source", "--title", "--artist", "--status"):
            fx.reset_log()
            proc = fx.popen([script, option], PLAYERCTL_MODE="playing")
            proc.communicate()
            # The background cover fetch uses `-p spotify`; the label's own queries must be one fork from the script.
            queries = [row for row in fx.calls("playerctl") if not row[3].startswith("-p ")]
            check(
                f"{option} queries playerctl directly from the script, one process each",
                bool(queries) and all(row[2] == str(proc.pid) for row in queries),
                f"{queries} pid={proc.pid}",
            )
        check("cover-art state went to the scratch tree", (fx.root / "hyde-mpris.inf").exists())

    print(f"\n{failures} failure(s)" if failures else "\nall hyprlock label checks passed")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
