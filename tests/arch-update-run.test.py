#!/usr/bin/env python3
"""Replay recorded updates through arch-update-run.

tests/fixtures/arch-update-run/*.txt are real yay runs recorded in an Arch
container, cut down to a few packages. Lines that start with "LOG " went to
pacman.log. The stand-in yay prints the rest to its terminal, so the runner, its
socket, the askpass program and the sudo wrapper are all the real ones.
"""

import importlib.machinery
import importlib.util
import json
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
sys.dont_write_bytecode = True  # one test imports the runner from its Stow package
SCRIPTS = REPO / "hypr/.config/hypr/scripts"
RUNNER = SCRIPTS / "arch-update-run"
FIXTURES = REPO / "tests/fixtures/arch-update-run"

FAKE_YAY = r'''#!/usr/bin/env python3
import os, signal, subprocess, sys, time
open(os.environ["FAKE_ARGS"], "w").write("\n".join(sys.argv[1:]))
sudo = sys.argv[sys.argv.index("--sudo") + 1]
# yay --sudoloop never gives up on a wrong password.
while subprocess.call([sudo, "-v"]):
    pass
def interrupted(*_):
    # What a cancelled upgrade looks like: pacman stops, yay still exits 0.
    print("\nInterrupt signal received")
    sys.exit(0)
signal.signal(signal.SIGINT, interrupted)
log = open(os.environ["ARCH_UPDATE_RUN_PACMAN_LOG"], "a")
for line in open(os.environ["FAKE_CASE"]):
    if line.startswith("LOG "):
        log.write(line[4:]); log.flush()
    else:
        print(line, end="", flush=True)
        if line.startswith("upgrading "):
            time.sleep(float(os.environ["FAKE_DELAY"]))
sys.exit(int(os.environ["FAKE_EXIT"]))
'''

FAKE_SUDO = r'''#!/usr/bin/env python3
import os, subprocess, sys
assert sys.argv[1] == "-A", "sudo would ask in the hidden terminal"
if os.path.exists(os.environ["FAKE_ARGS"] + ".sudo-ok"):
    sys.exit(0)
for attempt in range(3):
    answer = subprocess.run([os.environ["SUDO_ASKPASS"]], stdout=subprocess.PIPE, text=True)
    if answer.returncode:
        sys.exit("sudo: no password was provided")
    if answer.stdout == "right password\n":
        open(os.environ["FAKE_ARGS"] + ".sudo-ok", "w").close()
        sys.exit(0)
    print("Sorry, try again.")
sys.exit("sudo: 3 incorrect password attempts")
'''

CHANGED = re.compile(r"^LOG .*\[ALPM\] (upgraded|installed|removed) (\S+) \((.*)\)$", re.M)


def recorded(case):
    """Packages that pacman.log says changed, as {name: (old, new)}."""
    rows = {}
    for action, name, version in CHANGED.findall((FIXTURES / f"{case}.txt").read_text()):
        old, _, new = version.rpartition(" -> ")
        rows[name] = (old, new)
    return rows


class ArchUpdateRun(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.cache = self.root / "cache"
        self.cache.mkdir()
        self.log = self.root / "pacman.log"
        self.log.write_text("[2026-01-01T00:00:00+0000] [ALPM] upgraded old-entry (1 -> 2)\n")
        self.stub("yay", FAKE_YAY)
        self.stub("sudo", FAKE_SUDO)
        self.env = {
            **os.environ,
            "PATH": f"{self.bin}:/usr/bin:/bin",
            "ARCH_UPDATE_RUN_DIR": str(self.root / "run"),
            "ARCH_UPDATE_RUN_PACMAN_LOG": str(self.log),
            "ARCH_UPDATE_RUN_DB_LOCK": str(self.root / "db.lck"),
            "ARCH_UPDATES_CACHE_DIR": str(self.cache),
            "ARCH_UPDATES_TTL": "600",
            "FAKE_ARGS": str(self.root / "args"),
            "FAKE_EXIT": "0",
            "FAKE_DELAY": "0",
        }

    def stub(self, name, text):
        (self.bin / name).write_text(text)
        (self.bin / name).chmod(0o755)

    def pending(self, *packages):
        rows = [dict(zip(("name", "old", "new", "source"), p)) for p in packages]
        (self.cache / "count.json").write_text(json.dumps(
            {"repo": 0, "aur": 0, "total": len(rows), "packages": rows}))

    def pending_from(self, case):
        """Everything the recording changed, plus one package it never reaches."""
        self.pending(*[(name, old, new, "aur" if name == "yay-bin" else "repo")
                       for name, (old, new) in recorded(case).items() if old],
                     ("never-reached", "1-1", "2-1", "repo"))

    def start(self, case, *args, **env):
        self.env.update(FAKE_CASE=str(FIXTURES / f"{case}.txt"), **env)
        return subprocess.run([RUNNER, "start", *args], env=self.env, text=True,
                              capture_output=True, timeout=10)

    def state(self):
        return json.loads((self.root / "run/state.json").read_text())

    def wait(self, what, check, seconds=8):
        end = time.time() + seconds
        while time.time() < end:
            state = self.state()
            if check(state):
                return state
            time.sleep(0.02)
        self.fail(f"never saw: {what}; last state {json.dumps(state)[:600]}")

    def send(self, **message):
        with socket.socket(socket.AF_UNIX) as s:
            s.connect(str(self.root / "run/socket"))
            s.sendall((json.dumps(message) + "\n").encode())

    def answer(self, password="right password"):
        self.wait("the password question", lambda s: s["auth"]["needed"])
        self.send(cmd="password", password=password)

    def finished(self):
        return self.wait("the end", lambda s: s["phase"] == "done")

    def wait_for_no_socket(self):
        # The runner removes its socket just after it writes the result.
        end = time.time() + 5
        while (self.root / "run/socket").exists():
            self.assertLess(time.time(), end, "the runner left its socket behind")
            time.sleep(0.01)

    def changed(self, state):
        return {p["name"]: (p["old"], p["new"]) for p in state["packages"]
                if p["state"] in ("done", "removed")}

    def test_success_matches_pacman_log(self):
        self.pending_from("success")
        self.assertEqual(self.start("success").returncode, 0)
        self.answer()
        state = self.finished()
        self.assertEqual((state["result"], state["exit"]), ("ok", 0))
        self.assertEqual(self.changed(state), recorded("success"))
        self.assertIn("1 left for next time", state["why"])
        self.assertNotIn("old-entry", str(state))
        # The bar's next count comes from the cache, without what was updated.
        count = json.loads((self.cache / "count.json").read_text())
        self.assertEqual([p["name"] for p in count["packages"]], ["never-reached"])
        self.assertEqual((count["repo"], count["aur"], count["total"]), (1, 0, 1))
        served = subprocess.run([SCRIPTS / "arch-updates"], env=self.env, text=True,
                                capture_output=True)
        self.assertEqual(json.loads(served.stdout), count)
        self.assertNotIn("\x1b", (self.root / "run/output.txt").read_text())
        self.wait_for_no_socket()

    def test_unwritable_cache_keeps_the_result(self):
        self.pending_from("success")
        # Stops the cache write for root too, which ignores a read-only folder.
        (self.cache / "count.json.tmp").mkdir()
        self.start("success")
        self.answer()
        state = self.finished()
        self.assertEqual((state["result"], state["exit"]), ("ok", 0))
        self.wait_for_no_socket()

    def test_output_split_anywhere_reads_the_same(self):
        loader = importlib.machinery.SourceFileLoader("arch_update_run", str(RUNNER))
        runner = importlib.util.module_from_spec(
            importlib.util.spec_from_loader(loader.name, loader))
        loader.exec_module(runner)
        pending = [{"name": n, "old": o, "new": w, "source": "repo"}
                   for n, (o, w) in recorded("success").items()]
        text = (FIXTURES / "success.txt").read_text()
        text += "\x1b[1;31merror:\x1b[0m failed\r\n"
        reads = {}
        for size in (len(text), 1, 7):
            run = runner.Run(pending, "both")
            lines = [line for i in range(0, len(text), size)
                     for line in run.feed(text[i:i + size])]
            reads[size] = (lines, run.packages)
        self.assertEqual(reads[len(text)][0][-1], "error: failed")
        self.assertEqual(reads[1], reads[len(text)])
        self.assertEqual(reads[7], reads[len(text)])

    def test_password_stays_private(self):
        self.pending_from("success")
        self.start("success")
        self.answer()
        self.finished()
        self.wait_for_no_socket()
        for path in (self.root / "run").iterdir():
            self.assertNotIn(b"right password", path.read_bytes(), path)
            self.assertEqual(path.stat().st_mode & 0o077, 0, path)
        self.assertNotIn("right password", (self.root / "args").read_text())

    def test_wrong_password_stops_after_three(self):
        self.pending_from("success")
        self.start("success")
        self.answer("wrong")
        self.wait("the second question", lambda s: "was wrong" in s["auth"]["error"])
        self.answer("wrong")
        self.wait("the last question", lambda s: "One more" in s["auth"]["error"])
        self.answer("wrong")
        state = self.finished()
        self.assertEqual(state["result"], "fail")
        self.assertIn("wrong 3 times", state["why"])
        self.assertEqual(self.changed(state), {})

    def test_wrong_then_right_password(self):
        self.pending_from("success")
        self.start("success")
        self.answer("wrong")
        self.wait("the second question", lambda s: "was wrong" in s["auth"]["error"])
        self.answer()
        self.assertEqual(self.finished()["result"], "ok")

    def test_dead_mirror(self):
        self.pending(("aom", "1-1", "2-1", "repo"))
        self.start("dead-mirror", FAKE_EXIT="1")
        self.answer()
        state = self.finished()
        self.assertEqual((state["result"], state["exit"]), ("fail", 1))
        self.assertEqual(state["why"],
                         "The package server could not be reached. Nothing was changed.")

    def test_conflict_names_both_packages(self):
        self.pending(("aom", "1-1", "2-1", "repo"))
        self.start("conflict", FAKE_EXIT="1")
        self.answer()
        state = self.finished()
        self.assertEqual(state["result"], "fail")
        self.assertEqual(state["why"], "curl and curl-legacy-shim cannot be installed "
                                       "together. Nothing was changed.")

    def test_cancelled_recording_is_not_a_success(self):
        # yay exits 0 after a half-cancelled upgrade.
        self.pending_from("cancelled")
        self.start("cancelled")
        self.answer()
        state = self.finished()
        self.assertEqual((state["result"], state["exit"]), ("cancel", 0))
        self.assertEqual(self.changed(state), recorded("cancelled"))

    def test_cancel_halfway(self):
        self.pending_from("success")
        self.start("success", FAKE_DELAY="0.4")
        self.answer()
        self.wait("two packages done", lambda s: s["done"] >= 2)
        self.send(cmd="cancel")
        state = self.finished()
        self.assertEqual(state["result"], "cancel")
        logged = dict(CHANGED_LIVE.findall(self.log.read_text().split("\n", 1)[1]))
        self.assertEqual({n: v[1] for n, v in self.changed(state).items()}, logged)

    def test_cancel_at_the_password(self):
        self.pending_from("success")
        self.start("success")
        self.wait("the password question", lambda s: s["auth"]["needed"])
        self.send(cmd="cancel")
        state = self.finished()
        self.assertEqual(state["result"], "cancel")
        self.assertIn("Nothing was changed", state["why"])

    def test_reachable_as_soon_as_it_says_running(self):
        # A shell that finds "running" and gets no answer calls the run dead.
        # Every connection it can make once the file is there has to work.
        self.pending_from("success")
        (self.root / "run").mkdir()
        self.env.update(FAKE_CASE=str(FIXTURES / "success.txt"))
        starting = subprocess.Popen([RUNNER, "start"], env=self.env)
        while not (self.root / "run/state.json").exists():
            pass
        with socket.socket(socket.AF_UNIX) as shell:
            shell.connect(str(self.root / "run/socket"))
        self.assertEqual(starting.wait(10), 0)
        self.answer()
        self.assertEqual(self.finished()["result"], "ok")

    def test_survives_the_shell(self):
        """Start it from a stand-in shell, then kill that shell's whole group."""
        self.pending_from("success")
        self.env.update(FAKE_CASE=str(FIXTURES / "success.txt"), FAKE_DELAY="0.1")
        shell = subprocess.Popen(["bash", "-c", '"$0" start; sleep 60', RUNNER],
                                 env=self.env, start_new_session=True)
        self.wait_for_state_file()
        self.answer()
        self.wait("one package done", lambda s: s["done"] >= 1)
        os.killpg(shell.pid, signal.SIGKILL)
        shell.wait()
        state = self.finished()
        self.assertEqual(state["result"], "ok")
        self.assertEqual(self.changed(state), recorded("success"))

    @unittest.skipUnless(shutil.which("quickshell"), "quickshell not installed")
    def test_shell_notices_a_killed_runner(self):
        """The shell sees the run start, so only its connection can tell it."""
        self.pending_from("success")
        home = self.root / "home"
        home.mkdir()
        log = self.root / "shell.log"
        with log.open("w") as out:
            shell = subprocess.Popen(
                ["quickshell", "-p", REPO / "quickshell/.config/quickshell/UpdatesRunSmoke.qml"],
                env={**self.env, "HOME": str(home), "XDG_RUNTIME_DIR": str(home),
                     "QT_QPA_PLATFORM": "offscreen"},
                stdout=out, stderr=subprocess.STDOUT)
        self.addCleanup(shell.wait)
        self.addCleanup(shell.kill)

        def seen(view, count=1):
            end = time.time() + 20
            while log.read_text().count(f"view: {view}") < count:
                self.assertLess(time.time(), end, f"never showed {view}:\n{log.read_text()}")
                time.sleep(0.02)

        seen("")
        self.start("success", FAKE_DELAY="30")
        self.wait("the first package", lambda s: s["phase"] == "install")
        seen("run")
        time.sleep(1)  # well past anything the shell does at the start of a run
        os.kill(self.runner_pid(), signal.SIGKILL)
        seen("fail The update process stopped without saying why.")
        self.assertEqual(self.finished()["result"], "fail")

        # Trying again has to reach the new runner.
        (self.root / "args.sudo-ok").unlink()
        self.start("success", FAKE_DELAY="0")
        seen("auth", 2)
        seen("ok")

    def runner_pid(self):
        for proc in Path("/proc").glob("[0-9]*"):
            try:
                if (str(RUNNER).encode() in (proc / "cmdline").read_bytes()
                        and str(self.root).encode() in (proc / "environ").read_bytes()):
                    return int(proc.name)
            except OSError:
                pass
        self.fail("the runner is not there")

    def wait_for_state_file(self):
        end = time.time() + 5
        while not (self.root / "run/state.json").exists() and time.time() < end:
            time.sleep(0.02)

    def test_only_one_run_at_a_time(self):
        self.pending_from("success")
        self.start("success")
        self.wait("the password question", lambda s: s["auth"]["needed"])
        self.assertEqual(self.start("success").returncode, 4)
        self.send(cmd="cancel")
        self.finished()

    def test_scope_picks_packages_and_command(self):
        self.pending(("one", "1", "2", "repo"), ("two", "1", "2", "aur"))
        for scope, count, words in (("both", 2, "yay -Syu --noconfirm"),
                                    ("repo", 1, "yay -Syu --repo --noconfirm"),
                                    ("aur", 1, "yay -Sua --noconfirm")):
            result = self.start("success", "--scope", scope, "--dry-run")
            self.assertEqual(result.returncode, 0)
            self.assertIn(words, result.stdout)
            self.assertIn(f"{count} package", result.stdout)
        self.assertFalse((self.root / "run").exists(), "a dry run wrote files")

    def test_unsupported_machine(self):
        self.pending()
        self.env["PATH"] = str(self.bin)
        for name in ("python3", "env"):
            (self.bin / name).symlink_to(f"/usr/bin/{name}")
        (self.bin / "yay").unlink()
        self.assertEqual(self.start("success").returncode, 3)
        self.stub("pacman", "#!/bin/sh\n")
        self.assertIn("pacman -Syu --noconfirm", self.start("success", "--dry-run").stdout)
        self.assertEqual(self.start("success", "--scope", "aur").returncode, 3)
        (self.bin / "sudo").unlink()
        self.assertEqual(self.start("success").returncode, 3)

    def test_bad_arguments(self):
        self.assertEqual(self.start("success", "--scope", "all").returncode, 2)


CHANGED_LIVE = re.compile(r"\[ALPM\] (?:upgraded|installed) (\S+) \((?:\S+ -> )?(\S+)\)")

if __name__ == "__main__":
    unittest.main()
