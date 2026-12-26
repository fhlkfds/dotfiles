#!/usr/bin/env bash
# Quick notes: the pure logic under node, load.py on made-up folders, then
# NotesSmoke.qml (the real state, panel and pinned cards, driven with real key
# events), and a crash test that kills the shell in the middle of typing.
# Every note lives in a temp dir. NOTES_KILLS sets how many crashes (default 6).
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
shell_dir="$repo_root/quickshell/.config/quickshell"
kills=${NOTES_KILLS:-6}

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

# Colours come from Theme so a palette switch repaints the panel.
if grep -nE '"#[0-9a-fA-F]{3,8}"' "$shell_dir"/Notes*.qml; then
  fail 'notes QML contains a hardcoded color'
fi

# The keypress path is a GlobalShortcut into the resident shell. The views never
# start a process, and the state lists the folder only after the panel is up.
if grep -nE 'Process|execDetached' "$shell_dir"/Notes{Panel,PanelContent,Editor,Pinned,PinnedCards}.qml; then
  fail 'a notes view spawns a process'
fi
grep -Fq 'GlobalShortcut { name: "notes"' "$shell_dir/Bar.qml" || fail 'Bar.qml has no notes GlobalShortcut'
grep -Fq 'shell(mod .. " + Z", "quick notes", "notes")' "$repo_root/hypr/.config/hypr/conf/keybindings.lua" \
  || fail 'keybindings.lua does not bind SUPER+Z to quick notes'
# A closed panel must not keep searching: a turn after close() hides it, the query
# is blanked, so the search lets go of its lower-cased copies, late saves and
# listings cost nothing, and the next open has no list to rebuild. Blanking it
# inside close() would hold up the key that closes the panel.
sed -n '/^  function close() {/,/^  }/p' "$shell_dir/NotesState.qml" | grep -F 'Qt.callLater(blankSearch)' >/dev/null \
  || fail 'NotesState.close() does not blank the search'
grep -Fq 'function blankSearch() {' "$shell_dir/NotesState.qml" \
  && sed -n '/^  function blankSearch() {/,/^  }/p' "$shell_dir/NotesState.qml" | grep -F 'if (!panelVisible) query = ""' >/dev/null \
  || fail 'NotesState.blankSearch() does not blank the search of a closed panel'
printf 'ok: notes static checks\n'

if command -v node >/dev/null 2>&1; then
  node "$repo_root/tests/notes.logic.test.js" "$shell_dir/notes/NotesLogic.js"
  node "$repo_root/tests/notes.search.test.js" "$shell_dir/notes/NotesLogic.js"
else
  printf 'skip: node is not installed, notes logic not run\n'
fi

test_root=$(mktemp -d -t notes-test.XXXXXX)
trap 'rm -rf -- "$test_root"' EXIT

# ---- load.py ----
load="$shell_dir/notes/load.py"
shared="$test_root/load/notes"
state="$test_root/load/state"
[[ $("$load" "$shared" "$state") == '[]' ]] || fail 'load.py does not start with an empty list'
[[ -d $shared && $(stat -c %a "$state") == 700 ]] || fail 'load.py did not make the folders, with the private one closed'
mkdir "$state/private" "$state/trash"
printf 'old' >"$shared/old.md"
printf 'secret' >"$state/private/secret.md"
printf 'new' >"$shared/new.md"
printf 'deleted' >"$state/trash/deleted.md"
printf 'half a save' >"$shared/new.md.AbCdEf"
printf 'hidden' >"$shared/.hidden.md"
printf 'not a note' >"$shared/todo.txt"
printf '\xff bytes' >"$shared/bytes.md"
touch -d '4 hours ago' "$shared/bytes.md"
touch -d '3 hours ago' "$shared/old.md"
touch -d '2 hours ago' "$state/private/secret.md"
listed=$("$load" "$shared" "$state" | python3 -c '
import json, sys
print(" ".join(note["path"].rsplit("/", 1)[1] for note in json.load(sys.stdin)))')
[[ $listed == 'new.md secret.md old.md bytes.md' ]] || fail "load.py listed: $listed"
status=0
"$load" "$shared" >/dev/null 2>&1 || status=$?
[[ $status == 2 ]] || fail "load.py exits $status on bad arguments, not 2"
python3 - "$test_root/load/many" <<'PY'
import pathlib, sys
folder = pathlib.Path(sys.argv[1])
folder.mkdir()
for n in range(100):
    (folder / f"{n:03}.md").write_text(f"note {n}\n" + "x" * 150_000)
PY
"$load" "$test_root/load/many" "$test_root/load/none" | python3 -c '
import json, sys
notes = json.load(sys.stdin)
total = sum(len(note["text"]) for note in notes)
assert len(notes) == 100 and all(note["text"].startswith("note ") for note in notes), "a note is missing"
assert len(notes[0]["text"]) == 100_000, "the newest note is cut short"
assert total <= 2_100_000, f"{total} characters for the shell to parse"' || fail 'load.py does not bound what it prints'
printf 'ok: load.py\n'

if ! command -v quickshell >/dev/null 2>&1; then
  printf 'skip: quickshell not installed, NotesSmoke.qml not run\n'
  exit 0
fi

# run_smoke DIR LOG [KEY=VALUE...] [WRAPPER...]: exec, so a caller's $! is the
# shell itself when there is no wrapper.
run_smoke() {
  local dir=$1 log=$2
  shift 2
  mkdir -p "$dir/home"
  exec env HOME="$dir/home" XDG_STATE_HOME="$dir/xdg" XDG_DATA_HOME="$dir/xdg" \
    NOTES_DIR="$dir/notes" NOTES_STATE_DIR="$dir/state" QT_QPA_PLATFORM=offscreen "$@" \
    quickshell -p "$shell_dir/NotesSmoke.qml" >"$log" 2>&1
}

# An mv that the smoke can hold, to save a file while its removal is on the way.
mkdir "$test_root/held"
printf '#!/bin/sh\nwhile grep -qs wait "%s"; do sleep 0.01; done\nexec %s "$@"\n' \
  "$test_root/smoke/state/hold" "$(command -v mv)" >"$test_root/held/mv"
chmod +x "$test_root/held/mv"

log="$test_root/smoke.log"
(run_smoke "$test_root/smoke" "$log" PATH="$test_root/held:$PATH" timeout 40) || true
if grep -Fq 'FAIL' "$log"; then
  grep -F 'FAIL' "$log" >&2
  fail 'NotesSmoke.qml reported a failing assertion'
fi
grep -Fq 'ok: notes smoke' "$log" || { sed -n '1,80p' "$log" >&2; fail 'NotesSmoke.qml did not report success'; }
printf 'ok: NotesSmoke.qml (%s assertions)\n' "$(grep -c 'ok   ' "$log" || true)"

# ---- crash test: kill -9 while typing one letter every 30 ms ----
crash() {
  local dir="$test_root/crash$1"
  local log="$dir/log" pid tries=0
  mkdir -p "$dir"
  (run_smoke "$dir" "$log" NOTES_SMOKE_TYPE=1) &
  pid=$!
  until grep -Fq 'typed ' "$log" 2>/dev/null; do
    ((++tries < 200)) || { kill -9 "$pid"; echo "crash $1: typing never started"; return 1; }
    sleep 0.05
  done
  sleep "1.$((RANDOM % 900 + 100))"
  kill -9 "$pid"
  wait "$pid" 2>/dev/null || true
  python3 - "$dir" <<'PY'
import pathlib, re, sys
folder = pathlib.Path(sys.argv[1])
typed = [(int(count), int(at)) for count, at in re.findall(r"typed (\d+) (\d+)", (folder / "log").read_text(errors="replace"))]
files = list((folder / "notes").glob("*.md"))
text = files[0].read_text() if len(files) == 1 else ""
last, killed = typed[-1]
older = [at for count, at in typed if count > len(text)]
lost = killed - older[0] if older else 0
good = len(files) == 1 and last > 30 and text == "a" * len(text) and text and lost <= 1000
print(f"{lost} ms and {last - len(text)} letters lost of {last}, {len(files)} file(s)")
sys.exit(not good)
PY
}
for ((n = 0; n < kills; n += 3)); do
  pids=()
  for ((i = n; i < n + 3 && i < kills; ++i)); do
    crash "$i" >"$test_root/crash$i.result" 2>/dev/null &
    pids+=("$!")
  done
  for pid in "${pids[@]}"; do
    wait "$pid" || { cat "$test_root"/crash*.result >&2; fail 'a crash lost more than the last second of typing'; }
  done
done
printf 'ok: %s crashes while typing, worst: %s\n' "$kills" "$(sort -rn "$test_root"/crash*.result | head -1)"
