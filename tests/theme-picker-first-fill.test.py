#!/usr/bin/env python3
"""First fill of the theme and wallpaper carousels (ThemePicker.qml, shared by both controllers).

Runs the REAL ThemePicker/ThemeSlice/ThemePreview and the REAL ThemeState/WallpaperState offscreen in a plain
`qml` process (fake process backend, repo wallpapers as the images), once per case, and asserts on the
ordered event log. Needs a Qt Quick runtime: THEME_PICKER_QML, else qml6 / qml on PATH.

What it pins down:
  * the first fill builds the slices around the right centre at once: only one slice is ever shown as the
    selected card (it used to be two: the Repeater's first delegates read a stale centre and showed slice 0 as
    the selected card, then were re-pointed), and no slice is created with a wallpaper it is about to swap away
    more than the model/selection hand-off itself forces;
  * for both controllers, odd and even sizes, filtered sizes, two outputs, a missing, corrupt or empty centre,
    an all-missing list: every wallpaper that can load does, and the carousel settles (nothing waits on an image);
  * navigation after the first fill is untouched: a jump requests its images synchronously, a one-step move to
    the right loads exactly one new image (the key-repeat hot path; images that lose their last owner are dropped
    from Qt's cache at once, so the order in which slices are re-pointed matters);
  * every window ends with the same images as before: Ready, 768 wide, cached.
Order uses the event sequence number `q`, never the millisecond stamp; completion timing is left to the benchmarks.
The qml process gets its own HOME, XDG_* directories (the runtime one mode 0700) and logging rules, so a missing
XDG_RUNTIME_DIR, a user qtlogging.ini or muted QT_LOGGING_RULES cannot change the result; lost events are
reported as a failure, not an exception.
"""
import json, os, pathlib, re, shutil, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent / "theme-picker-first-fill"))
import build  # noqa: E402

READY, LOADING, ERROR = 1, 2, 3


# Qt 6 runners by absolute path (Arch, Fedora); the generic `qml` can be Qt 5's, which cannot load `pragma ComponentBehavior: Bound`.
QT6_QML_PATHS = ("/usr/lib/qt6/bin/qml", "/usr/lib64/qt6/bin/qml")


def qt_major(qml):
    """Major version a runner reports (`qml --version`), 0 if it does not say."""
    try:
        out = subprocess.run([qml, "--version"], capture_output=True, text=True, timeout=15)
    except (OSError, subprocess.SubprocessError):
        return 0
    m = re.search(r"(\d+)\.\d+", out.stdout + out.stderr)
    return int(m.group(1)) if m else 0


def find_qml(env=None, known=QT6_QML_PATHS):
    """Explicit THEME_PICKER_QML, else qml6, else a known Qt 6 path, else a generic `qml` that reports Qt 6.
    Returns (path, why); path is None when nothing usable exists. An override that is not executable is an error
    (path None, why says so), never a silent fall-through to another runner."""
    env = os.environ if env is None else env
    override = env.get("THEME_PICKER_QML")
    if override:
        return (override, "THEME_PICKER_QML") if os.access(override, os.X_OK) else (None, f"THEME_PICKER_QML={override} is not executable")
    search = env.get("PATH")
    for path in (shutil.which("qml6", path=search), *[k for k in known if os.access(k, os.X_OK)]):
        if path:
            return path, "Qt 6 runner"
    generic = shutil.which("qml", path=search)
    if generic and qt_major(generic) >= 6:
        return generic, "generic qml reporting Qt 6"
    return None, "no Qt 6 qml" + (f" ({generic} is not Qt 6)" if generic else "")


def images():
    files = sorted((ROOT / "wallpaper").glob("*.jpg"))
    assert len(files) >= 23, "need 23 repo wallpapers"
    return [str(f) for f in files[:23]]


def make_cfg(ctl, n, sel, steps, screens=1, bad=None, delay=0):
    files = images()
    bad = bad or {}
    rows = []
    for i in range(n):
        w = bad.get(i, files[i % len(files)])
        rows.append({"slug": f"t{i:02d}", "name": f"T{i:02d}", "family": "x", "wallpaper": w,
                     "colors": {}, "style": {"rounding": 8}, "path": w})
    pickers = []
    for s in range(screens):
        pickers += [{"screen": f"S{s}", "ctl": "theme"}, {"screen": f"S{s}", "ctl": "wall"}]
    wall = [{"slug": r["path"] or r["slug"], "name": r["name"], "wallpaper": r["wallpaper"], "path": r["path"]} for r in rows]
    full = n + (1 if ctl == "wall" else 0)   # the wallpaper list always ends with its "Search Wallhaven" entry
    out = []
    for s in steps:
        s = dict(s, ctl=ctl)
        if s["op"] == "open": s.setdefault("sel", sel)
        if s["op"] == "settle": s.setdefault("n", full)
        out.append(s)
    return {"variant": "test", "tag": "t", "render": False, "shotDir": "", "indexDelay": delay, "pickers": pickers,
            "themes": rows, "wall": wall, "steps": out + [{"op": "state", "name": "final", "ctl": ctl}]}


def scoped_env(tmp, harness):
    """Everything the qml process may read or write lives under tmp."""
    home = tmp / "home"
    runtime = tmp / "runtime"
    for d in (home, runtime):
        d.mkdir(exist_ok=True)
    runtime.chmod(0o700)
    env = {k: v for k, v in os.environ.items() if not k.startswith(("QT_LOGGING", "QML_", "XDG_"))}
    env.update(
        HOME=str(home), XDG_RUNTIME_DIR=str(runtime), XDG_CONFIG_HOME=str(home / ".config"),
        XDG_CACHE_HOME=str(home / ".cache"), XDG_DATA_HOME=str(home / ".local/share"),
        QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software", QML_XHR_ALLOW_FILE_READ="1", QML_XHR_ALLOW_FILE_WRITE="1",
        QML_DISABLE_DISK_CACHE="1", QT_MESSAGE_PATTERN="%{message}",
        # Events travel through a file, not console.log, so logging rules cannot lose them; these only keep warnings visible.
        QT_LOGGING_RULES="js.debug=true;js.info=true;qml.debug=true;qml.info=true",
        QML_IMPORT_PATH=os.pathsep.join([str(harness / "imports")]
                                        + ([os.environ["QML_IMPORT_PATH"]] if os.environ.get("QML_IMPORT_PATH") else [])))
    return env


_runs = iter(range(1, 10**9))


def run(qml, harness, cfg, tmp, timeout=90):
    """One qml process. Returns (events, other output lines, failure) where failure is "" only for a clean exit 0.
    Events come from a unique file the harness writes at the end, never from the process output."""
    n = next(_runs)
    cfgp, eventp = tmp / f"cfg-{n}.json", tmp / f"events-{n}.jsonl"
    cfgp.write_text(json.dumps(dict(cfg, eventFile=str(eventp))))
    try:
        p = subprocess.run([qml, "--apptype", "gui", "main.qml", "--", str(cfgp)], cwd=harness, env=scoped_env(tmp, harness),
                           capture_output=True, text=True, timeout=timeout)
        out, failure = p.stdout + p.stderr, "" if p.returncode == 0 else (
            f"qml was killed by signal {-p.returncode}" if p.returncode < 0 else f"qml exited with status {p.returncode}")
    except subprocess.TimeoutExpired as e:
        text = lambda v: v.decode(errors="replace") if isinstance(v, bytes) else (v or "")
        out, failure = text(e.stdout) + text(e.stderr), f"qml did not finish within {timeout} s"
    ev = read_events(eventp)
    return ev, [line for line in out.splitlines() if line.strip()], failure


def read_events(path):
    """Parsed events in file order; a line that is not valid JSON is dropped, which shows up as a sequence gap or a missing end."""
    ev = []
    try:
        lines = pathlib.Path(path).read_text(errors="replace").splitlines()
    except OSError:
        return ev
    for line in lines:
        try:
            o = json.loads(line)
        except ValueError:
            continue
        if isinstance(o, dict) and "ev" in o:
            ev.append(o)
    return ev


def acts(ev):
    """One dict per act: its events up to the next act."""
    idx = [i for i, o in enumerate(ev) if o["ev"] == "act"]
    for k, i in enumerate(idx):
        win = ev[i:(idx[k + 1] if k + 1 < len(idx) else len(ev))]
        done = next((o for o in win if o["ev"] == "act_done"), {})
        yield ev[i], done, win


def selected_slices(win, own):
    """Distinct Images of this picker that were ever shown as the selected card in `win`."""
    return {o["id"] for o in win if o["ev"] in ("src", "img") and o.get("own") == own and o.get("sel")}


def first_fill(ev, ctl, own=None):
    found = next(acts(ev), None)
    if found is None:       # no events at all: reported by common(), never an exception
        return {"sel_ready": False, "selected_slices": 0, "ready": 0, "errors": 0, "target": ""}
    a, done, win = found
    own = own or a["own"]
    tgt = done.get("target", "")
    imgs = [o for o in win if o["ev"] == "img" and o.get("own") == own]
    ready = [o for o in imgs if o["to"] == READY]
    sel = next((o for o in ready if o["p"] == tgt and o["sel"]), None)
    return {"sel_ready": sel is not None, "selected_slices": len(selected_slices(win, own)),
            "ready": len(ready), "errors": sum(1 for o in imgs if o["to"] == ERROR), "target": tgt}


failures = []

# Qt itself reports a broken wallpaper file; that is the point of the "broken" cases and nothing else.
EXPECTED_QT = ("Cannot open", "Unsupported image format", "Error decoding")


def window(ctl, n, sel, bad=None):
    """(Ready, Error) images the 15-slice window should end with. The wallpaper list has one extra last
    entry, "Search Wallhaven", with no wallpaper, so a window that wraps onto it shows one image less."""
    bad = bad or {}
    full = n + (1 if ctl == "wall" else 0)
    built = min(full, 15)
    ready = err = 0
    for i in range(built):
        m = (sel + i - built // 2) % full
        if m >= n or bad.get(m) == "":
            continue
        if m in bad:
            err += 1
        else:
            ready += 1
    return ready, err


quiet = False


def check(cond, label):
    if cond:
        if not quiet:
            print(f"ok   {label}")
    else:
        if not quiet:
            print(f"FAIL {label}")
        failures.append(label)


def failures_of(ev, other, rc, label):
    """The checks common() would fail for this run, without reporting them (for the self-test)."""
    global failures, quiet
    keep, failures, quiet = failures, [], True
    try:
        common(ev, other, rc, label)
        return list(failures)
    finally:
        failures, quiet = keep, False


def outcome(ev, analyse):
    """(failed checks, exception or None) for a synthetic event log: common() plus the analysis, nothing reported."""
    global failures, quiet
    keep, failures, quiet = failures, [], True
    err = None
    try:
        common(ev, [], "", "synthetic")
        analyse(ev)
    except Exception as e:      # noqa: BLE001 - the self-test is about exactly this: the analysis must not raise
        err = e
    finally:
        got, failures, quiet = list(failures), keep, False
    return got, err


def common(ev, other, rc, label, broken=False):
    check(not rc, f"{label}: qml exited cleanly" + (f" ({rc})" if rc else ""))
    check(any(o["ev"] == "end" for o in ev), f"{label}: process reached the end" + ("" if ev else " (no event file: qml did not write one)"))
    check([o.get("q") for o in ev] == list(range(len(ev))), f"{label}: event log complete and in order ({len(ev)} events)")
    if broken:
        other = [o for o in other if not any(k in o for k in EXPECTED_QT)]
    check(not other, f"{label}: no QML warnings" + (f" ({other[0][-100:]})" if other else ""))
    check(all(o.get("ok") for o in ev if o["ev"] == "settle"), f"{label}: every settle completed")


def final_rows(ev, own=None):
    states = [o for o in ev if o["ev"] == "state"]
    if not states:
        return []
    rows = [json.loads(r) for r in states[-1]["rows"]]
    return [r for r in rows if own is None or r["own"] == own]


def own_of(ctl, screen="S0"):
    return f"{screen}:{'w' if ctl == 'wall' else 't'}"


def an_first_fill(ev, ctl, label, n, sel):
    f = first_fill(ev, ctl)
    check(f["sel_ready"], f"{label}: selected card became Ready")
    check(f["selected_slices"] <= 1, f"{label}: one slice shown as the selected card ({f['selected_slices']})")
    want = window(ctl, n, sel)[0]
    rows = final_rows(ev, own_of(ctl))
    check(len(rows) == want and all(r["st"] == READY and r["sw"] == 768 and r["cache"] for r in rows),
          f"{label}: {want} images Ready, 768 wide, cached (got {len(rows)})")
    check(sum(1 for r in rows if r["sel"]) == 1, f"{label}: exactly one selected card")


def an_broken(ev, ctl, label, want_ready, want_err):
    f = first_fill(ev, ctl)
    check(f["ready"] == want_ready and f["errors"] == want_err,
          f"{label}: {want_ready} Ready and {want_err} Error (got {f['ready']} and {f['errors']})")


def an_recover(ev, ctl, label, want_ready, want_err):
    rows = final_rows(ev, own_of(ctl))
    check(sum(r["st"] == READY for r in rows) == want_ready and sum(r["st"] == ERROR for r in rows) == want_err,
          f"{label}: {want_ready} Ready, {want_err} Error")


def an_after_first_fill(ev, ctl):
    """Every action after the first fill. An action whose act_done is missing (the log was cut off or lost it) is a failure."""
    for a, done, win in list(acts(ev))[1:]:
        label = f"{ctl} {a.get('name')} after first fill"
        if "q" not in done:
            check(False, f"{label}: action never finished in the event log (log cut off or act_done lost)")
            continue
        src = [o for o in win if o.get("ev") == "src" and o.get("q", 0) < done["q"] and o.get("p", "") != ""]
        imgs = [o for o in win if o.get("ev") == "img" and o.get("own") == a.get("own")]
        starts = sum(1 for o in imgs if o.get("to") == LOADING and o.get("from") != LOADING)
        if a.get("name") == "jump":
            check(len(src) >= 12, f"{label}: new window requested inside the action ({len(src)} sources)")
        if str(a.get("name")).startswith("move"):
            check(starts == 1, f"{label}: one new image loaded ({starts})")
            check(bool(done.get("readyNow")), f"{label}: new centre was already Ready")


def an_all_ready(ev, ctl, label):
    rows = final_rows(ev, own_of(ctl))
    check(bool(rows) and all(r["st"] == READY for r in rows), f"{label}: every visible image Ready ({len(rows)})")


def an_two_outputs(ev, ctl):
    for s in ("S0", "S1"):
        # each output's picker is its own Repeater, so each one orders its own requests
        f = first_fill(ev, ctl, own_of(ctl, s))
        check(f["selected_slices"] <= 1, f"{ctl} two outputs: {own_of(ctl, s)} one slice shown as the selected card ({f['selected_slices']})")
    for s in ("S0", "S1"):
        rows = final_rows(ev, own_of(ctl, s))
        want = window(ctl, 23, 11)[0]
        check(len(rows) == want and all(r["st"] == READY for r in rows), f"{ctl} two outputs: {own_of(ctl, s)} has {want} Ready")


def an_both(ev):
    rows = final_rows(ev)
    check(len([r for r in rows if r["own"] == "S0:w"]) == window("wall", 15, 5)[0]
          and len([r for r in rows if r["own"] == "S0:t"]) == window("theme", 15, 5)[0]
          and all(r["st"] == READY for r in rows), "both controllers: both carousels filled, all Ready")


def safely(label, fn, *args):
    """Run an analysis; if the event log is so damaged that it still raises, that is a failure, never a traceback."""
    try:
        fn(*args)
    except Exception as e:      # noqa: BLE001 - any analysis error on a log that is not whole is a reported failure
        check(False, f"{label}: event log incomplete or malformed ({type(e).__name__}: {e})")


class Log:
    """A synthetic event log with the harness's record shapes (for the truncation self-test)."""

    def __init__(self):
        self.ev = []

    def add(self, **o):
        o["q"], o["t"] = len(self.ev), len(self.ev)
        self.ev.append(o)
        return o

    def fill(self, own, n, centre, name="open", ready=True, as_jump=False):
        """An action that re-points every slice: act, per-slice sources, act_done, loads, settle."""
        ids = [f"{own}-{k}" for k in range(n)]
        p = lambda k: f"j{k:02d}.jpg"
        self.add(ev="act", name=name, own=own)
        for k in range(n):
            self.add(ev="src", id=ids[k], own=own, p=p(k), st=0, sel=(k == centre))
        self.add(ev="act_done", own=own, target=p(centre), readyNow=False, n=n, sel=centre)
        for k in range(n):
            self.add(ev="img", id=ids[k], own=own, p=p(k), **{"from": 0, "to": LOADING}, sel=(k == centre))
        for k in range(n):
            self.add(ev="img", id=ids[k], own=own, p=p(k), **{"from": LOADING, "to": READY}, sel=(k == centre))
        self.add(ev="settle", ok=True)

    def step(self, own, n, centre, name):
        """A one-step move: every slice re-pointed, one new image decodes, the new centre is already Ready."""
        self.add(ev="act", name=name, own=own)
        for k in range(n):
            self.add(ev="src", id=f"{own}-{k}", own=own, p=f"j{k:02d}.jpg", st=1 if k else 2, sel=(k == centre))
        self.add(ev="act_done", own=own, target=f"j{centre:02d}.jpg", readyNow=True, n=n, sel=centre)
        self.add(ev="img", id=f"{own}-0", own=own, p="j00.jpg", **{"from": 0, "to": LOADING}, sel=False)
        self.add(ev="img", id=f"{own}-0", own=own, p="j00.jpg", **{"from": LOADING, "to": READY}, sel=False)
        self.add(ev="settle", ok=True)

    def state(self, owns, n, centre):
        rows = [json.dumps({"p": f"j{k:02d}.jpg", "st": READY, "sel": k == centre, "w": 768, "h": 432, "sw": 768, "cache": True, "own": o})
                for o in owns for k in range(n)]
        self.add(ev="state", name="final", rows=rows, n=n, sel=centre)

    def finish(self):
        self.add(ev="end")
        return self.ev


def synthetic_logs():
    """(name, events, analysis(ev)) for a whole first fill, a first fill plus later jump/moves/Home/End, and two outputs."""
    out = []
    lg = Log(); own = own_of("theme"); lg.add(ev="start"); lg.fill(own, 15, 7); lg.state([own], 15, 7)
    out.append(("first fill", lg.finish(), lambda ev: (an_first_fill(ev, "theme", "synthetic first fill", 15, 7))))
    lg = Log(); lg.add(ev="start"); lg.fill(own, 15, 7)
    lg.fill(own, 15, 7, name="jump"); lg.step(own, 15, 7, "move-last"); lg.fill(own, 15, 7, name="home"); lg.fill(own, 15, 7, name="end")
    lg.state([own], 15, 7)
    out.append(("first fill, jump, step, Home, End", lg.finish(),
                lambda ev: (an_first_fill(ev, "theme", "synthetic", 15, 7), an_after_first_fill(ev, "theme"))))
    lg = Log(); lg.add(ev="start"); lg.fill(own_of("theme", "S0"), 15, 7); lg.fill(own_of("theme", "S1"), 15, 7, name="shadow")
    lg.state([own_of("theme", "S0"), own_of("theme", "S1")], 15, 7)
    out.append(("two outputs", lg.finish(), lambda ev: an_two_outputs(ev, "theme")))
    return out


def selftest():
    """Stand-in runners prove the runner choice and the exit-status handling without needing Qt."""
    with tempfile.TemporaryDirectory(prefix="theme-picker-selftest.") as td:
        tmp = pathlib.Path(td)

        def stub(name, body, where=tmp):
            (where / name).parent.mkdir(parents=True, exist_ok=True)
            path = where / name
            path.write_text("#!/bin/sh\n" + body)
            path.chmod(0o755)
            return str(path)

        qt5 = 'case "$1" in --version) echo "Qml Runtime 5.15.2";; esac\n'
        qt6 = 'case "$1" in --version) echo "Qml Runtime 6.8.2";; esac\n'
        # runner choice: explicit override > qml6 > known Qt 6 path > generic qml that reports Qt 6; never a Qt 5 qml
        bin1, known1 = tmp / "bin1", tmp / "k1"
        override = stub("override-qml", qt6)
        stub("qml6", qt6, bin1); stub("qml", qt5, bin1); known = stub("qml", qt6, known1)
        env = {"PATH": str(bin1)}
        got = find_qml({**env, "THEME_PICKER_QML": override}, known=(known,))[0]
        check(got == override, "selftest runner: explicit override beats qml6, the Qt 6 path and a generic qml")
        got = find_qml(env, known=(known,))[0]
        check(got == str(bin1 / "qml6"), "selftest runner: qml6 beats the known Qt 6 path and a Qt 5 generic qml")
        (bin1 / "qml6").unlink()
        got = find_qml(env, known=(known,))[0]
        check(got == known, "selftest runner: the known Qt 6 path beats a generic qml that is Qt 5 (the old order picked it)")
        got, why = find_qml(env, known=())
        check(got is None and "not Qt 6" in why, "selftest runner: a generic Qt 5 qml alone is refused, with a reason")
        stub("qml", qt6, bin1)
        check(find_qml(env, known=())[0] == str(bin1 / "qml"), "selftest runner: a generic qml reporting Qt 6 is accepted last")
        got, why = find_qml({**env, "THEME_PICKER_QML": str(tmp / "missing")}, known=(known,))
        check(got is None and "not executable" in why, "selftest runner: a bad override is an error, not a silent fall-through")

            # event transport and exit status. The stand-in reads the event file path from the cfg it is given ($5), writes events
        # there like the harness does, and prints nothing: a run is judged on the file and the exit status alone.
        def writer(lines, tail=""):
            return ('EF=$(sed -n \'s/.*"eventFile": "\\([^"]*\\)".*/\\1/p\' "$5")\n'
                    + ("cat >> \"$EF\" <<'EVENTS'\n" + "\n".join(lines) + "\nEVENTS\n" if lines else "") + tail)

        full = ['{"ev":"start","q":0}', '{"ev":"act","name":"open","own":"S0:t","q":1,"t":1}',
                '{"ev":"settle","ok":true,"q":2,"t":2}', '{"ev":"end","q":3,"t":3}']
        h = tmp / "harness"
        h.mkdir()
        cases = (
            ("a clean run, events in the file, both output streams empty", writer(full), False),
            ("a clean run that also prints a QML warning", writer(full, 'echo "qml: Warning: something" >&2\n'), True),
            ("a crash after the end event (exit 3)", writer(full, "exit 3\n"), True),
            ("a kill -9 after the end event", writer(full, "kill -9 $$\n"), True),
            ("a hang after the end event", writer(full, "exec sleep 30\n"), True),
            ("exit 3 and no event file", "exit 3\n", True),
            ("exit 0 but no event file", "exit 0\n", True),
            ("events printed to stdout only (old transport)", "printf '%s\\n' '" + "' '".join(full) + "'\n", True),
            ("a log that lacks the end event", writer(full[:3]), True),
            ("a log cut off in the middle of the end line", writer(full[:3] + ['{"ev":"end","q"']), True),
            ("a log with a lost event (sequence gap)", writer([full[0], full[1], full[3]]), True),
        )
        for label, body, must_fail in cases:
            ev, other, rc = run(stub("fake-qml", body), h, {"steps": []}, tmp, timeout=3 if "hang" in label else 30)
            bad = failures_of(ev, other, rc, "selftest")
            check(bool(bad) == must_fail,
                  f"selftest events/exit: {label} -> {'reported (' + '; '.join(b.split(': ', 1)[1] for b in bad)[:70] + ')' if must_fail else 'passes'}")

    # truncated and lossy logs: every strict prefix and every single lost record must be reported as a failure, never a traceback
    for name, events, analyse in synthetic_logs():
        got, err = outcome(events, analyse)
        check(not got and err is None, f"selftest log: {name}: the whole log ({len(events)} events) passes every check ({got[:1] or err})")
        raised = [k for k in range(len(events)) if outcome(events[:k], analyse)[1] is not None]
        quiet_pass = [k for k in range(len(events)) if not outcome(events[:k], analyse)[0]]
        check(not raised and not quiet_pass,
              f"selftest log: {name}: all {len(events)} truncated prefixes fail cleanly (raised at {raised[:3]}, passed at {quiet_pass[:3]})")
        lost = [i for i in range(len(events)) if outcome(events[:i] + events[i + 1:], analyse)[1] is not None]
        lost_pass = [i for i in range(len(events)) if not outcome(events[:i] + events[i + 1:], analyse)[0]]
        check(not lost and not lost_pass,
              f"selftest log: {name}: each of {len(events)} single lost records fails cleanly (raised at {lost[:3]}, passed at {lost_pass[:3]})")
        renumbered = [i for i in range(len(events))
                      if outcome([dict(o, q=n) for n, o in enumerate(events[:i] + events[i + 1:])], analyse)[1] is not None]
        check(not renumbered, f"selftest log: {name}: a lost record hidden by renumbering never raises (raised at {renumbered[:3]})")
    # the case from review: the log ends after a later jump's sources but before its act_done
    _, events, analyse = synthetic_logs()[1]
    cut = next(i for i, o in enumerate(events) if o["ev"] == "act" and o["name"] == "jump")
    cut = next(i for i in range(cut, len(events)) if events[i]["ev"] == "act_done")
    got, err = outcome(events[:cut], analyse)
    check(err is None and any("never finished" in g or "reached the end" in g for g in got),
          f"selftest log: cut after a jump and before its act_done is reported ({'; '.join(g.split(': ', 1)[1] for g in got)[:90] or err})")


def main():
    selftest()
    if failures:
        print(f"\n{len(failures)} failing")
        return 1
    qml, why = find_qml()
    if not qml:
        if why.startswith("THEME_PICKER_QML"):
            print(f"FAIL {why}")
            return 1
        print(f"skip: no Qt 6 Quick runtime installed alongside quickshell ({why}); set THEME_PICKER_QML")
        return 0
    print(f"using {qml} ({why})")
    with tempfile.TemporaryDirectory(prefix="theme-picker-first-fill.") as td:
        tmp = pathlib.Path(td)
        harness = tmp / "harness"
        build.build(harness)
        open_settle = [{"op": "open"}, {"op": "settle", "timeout": 20000}]

        for ctl in ("theme", "wall"):
            own = f"S0:{'w' if ctl == 'wall' else 't'}"
            # -- first fill, window of 15 out of 23 (odd), centre in the middle, and several sizes ---------
            for n, sel in ((23, 11), (23, 0), (15, 5), (16, 8), (14, 7), (4, 2), (3, 1), (2, 1), (1, 0)):
                label = f"{ctl} first fill n={n} sel={sel}"
                ev, other, rc = run(qml, harness, make_cfg(ctl, n, sel, open_settle), tmp)
                common(ev, other, rc, label)
                safely(label, an_first_fill, ev, ctl, label, n, sel)

            # -- nothing waits on an image ---------------------------------------------------------------
            files = images()
            missing = {5: "/nonexistent/centre.jpg"}
            corrupt = {5: str(pathlib.Path(tmp) / "corrupt.jpg")}
            (tmp / "corrupt.jpg").write_text("not an image\n")
            for name, bad in (("missing centre", missing), ("corrupt centre", corrupt), ("empty centre", {5: ""}),
                              ("missing neighbours", {4: "/x/a.jpg", 6: "/x/b.jpg"}),
                              ("all missing", {i: f"/x/{i}.jpg" for i in range(15)}), ("all empty", {i: "" for i in range(15)})):
                label = f"{ctl} {name}"
                want_ready, want_err = window(ctl, 15, 5, bad)
                ev, other, rc = run(qml, harness, make_cfg(ctl, 15, 5, open_settle, bad=bad), tmp)
                common(ev, other, rc, label, broken=True)
                safely(label, an_broken, ev, ctl, label, want_ready, want_err)
            # moving on from a broken centre recovers normally
            steps = open_settle + [{"op": "jump", "delta": 1}, {"op": "settle", "timeout": 20000},
                                   {"op": "jump", "delta": -1}, {"op": "settle", "timeout": 20000}]
            ev, other, rc = run(qml, harness, make_cfg(ctl, 15, 5, steps, bad=missing), tmp)
            common(ev, other, rc, f"{ctl} recover after missing centre", broken=True)
            want_ready, want_err = window(ctl, 15, 5, missing)
            safely(f"{ctl} recover after missing centre", an_recover, ev, ctl, f"{ctl} recover after missing centre", want_ready, want_err)

            # -- after the first fill nothing is deferred ----------------------------------------------------
            steps = open_settle + [{"op": "jump", "delta": 12}, {"op": "settle", "timeout": 20000},
                                   {"op": "move", "delta": 1, "count": 1, "interval": 10}, {"op": "settle", "timeout": 20000},
                                   {"op": "home"}, {"op": "settle", "timeout": 20000}, {"op": "end"}, {"op": "settle", "timeout": 20000}]
            ev, other, rc = run(qml, harness, make_cfg(ctl, 23, 0, steps), tmp)
            common(ev, other, rc, f"{ctl} after first fill")
            safely(f"{ctl} after first fill", an_after_first_fill, ev, ctl)

            # -- filters, centre changes, close and reopen during the first wave ---------------------------------
            # Local wallpaper names now come from the file, not the synthetic theme label.
            one = "t03" if ctl == "theme" else pathlib.Path(files[3]).name
            partial = "t1" if ctl == "theme" else pathlib.Path(files[10]).name[:3]
            min_matches = 2 if ctl == "wall" else 1  # Wallhaven search is always present.
            cases = {
                "filter to none, to one, clear": open_settle + [{"op": "key", "text": "z"}, {"op": "sleep", "ms": 30},
                    {"op": "clearq"}, {"op": "settle", "timeout": 20000}, {"op": "key", "text": one[:-1]}, {"op": "key", "text": one[-1]},
                    {"op": "settle", "n": min_matches, "timeout": 20000}, {"op": "clearq"}, {"op": "settle", "timeout": 20000}],
                "filter typed during the first wave": [{"op": "open"}, {"op": "sleep", "ms": 40}, {"op": "key", "text": partial},
                    {"op": "settle", "n": min_matches, "timeout": 20000}, {"op": "clearq"}, {"op": "settle", "timeout": 20000}],
                "centre changes during the first wave": [{"op": "open"}, {"op": "sleep", "ms": 20}, {"op": "jump", "delta": 5},
                    {"op": "settle", "timeout": 20000}],
                "close and reopen during the first wave": [{"op": "open"}, {"op": "sleep", "ms": 10}, {"op": "close"},
                    {"op": "sleep", "ms": 50}, {"op": "open"}, {"op": "settle", "timeout": 20000}],
                "key repeat burst": open_settle + [{"op": "move", "delta": 1, "count": 30, "interval": 4},
                    {"op": "settle", "timeout": 20000}],
                "slow index": open_settle,
            }
            for name, steps in cases.items():
                label = f"{ctl} {name}"
                ev, other, rc = run(qml, harness, make_cfg(ctl, 23, 5, steps, delay=150 if name == "slow index" else 0), tmp)
                common(ev, other, rc, label)
                safely(label, an_all_ready, ev, ctl, label)

            # -- two outputs: both pickers fill, the opened one is first -----------------------------------------
            steps = open_settle + [{"op": "sleep", "ms": 400}]
            ev, other, rc = run(qml, harness, make_cfg(ctl, 23, 11, steps, screens=2), tmp)
            common(ev, other, rc, f"{ctl} two outputs")
            safely(f"{ctl} two outputs", an_two_outputs, ev, ctl)

        # -- both controllers in one process: each picker gets its own first fill -------------------------------
        steps = [{"op": "open", "ctl": "theme", "sel": 5}, {"op": "settle", "ctl": "theme", "n": 15, "timeout": 20000},
                 {"op": "close", "ctl": "theme"}, {"op": "sleep", "ms": 50},
                 {"op": "open", "ctl": "wall", "sel": 5}, {"op": "settle", "ctl": "wall", "n": 16, "timeout": 20000}]
        cfg = make_cfg("theme", 15, 5, [], screens=1)
        cfg["steps"] = steps + [{"op": "state", "name": "final", "ctl": "wall"}]
        ev, other, rc = run(qml, harness, cfg, tmp)
        common(ev, other, rc, "both controllers")
        safely("both controllers", an_both, ev)

    print(f"\n{len(failures)} failing" if failures else "\nok: theme picker first fill")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
