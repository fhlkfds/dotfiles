#!/usr/bin/env python3
"""Run every test in parallel; the engine behind tests/run-all.

RUN_ALL_JOBS sets the worker count (default 2; 1 is serial). RUN_ALL_STRICT=1
(CI) fails on any skip except headless ones: Quickshell UI, Wayland, Docker, the
AUR-only Hyprvoice daemon, the 460 MB speech model.
Under GitHub Actions every log is printed in a group; otherwise only failures.
"""
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path
import os
import re
import signal
import subprocess
import sys
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[1]
ALLOWED_SKIPS = re.compile(
    r'quickshell|Wayland|docker|hyprvoice not installed|real speech model', re.IGNORECASE)
SLOW_FIRST = 'tests/voice-dictation.test.sh'  # about 60 s, so it overlaps everything else


def commands(root=ROOT):
    def find(pattern):
        found = sorted(p.relative_to(root).as_posix() for p in root.glob(pattern))
        return found or sys.exit(f'run-all: nothing matches {pattern}; coverage would shrink')

    found = [['bash', path] for path in find('tests/*.test.sh')] + [['bash', 'setup/tests/test-setup.sh']]
    # clipboard-pins.test.py is driven by clipboard-filter.test.sh.
    found += [['python3', path] for path in find('tests/*.test.py')
              if path != 'tests/clipboard-pins.test.py']
    found += [
        ['python3', 'tests/test_theme_generator.py'],
        ['python3', '-m', 'unittest', 'discover', '-s',
         'quickshell/.config/quickshell/notifications/tests', '-p', 'test_*.py'],
        ['node', 'quickshell/.config/quickshell/notifications/tests/notification_logic.test.js'],
    ]
    return sorted(found, key=lambda command: command[-1] != SLOW_FIRST)


class Active:
    """The running test process groups, so Ctrl+C can end them.

    Each test leads its own session and process group, so a terminal Ctrl+C does
    not reach it and descendants stay in the group. spawn() and stop() share one
    lock: a test either starts before the stop and is killed, or never starts.
    """

    def __init__(self):
        self.lock = threading.Lock()
        self.procs = set()
        self.stopping = False

    def spawn(self, command, **options):
        with self.lock:
            if self.stopping:
                return None
            proc = subprocess.Popen(command, start_new_session=True, **options)
            self.procs.add(proc)
            return proc

    def finished(self, proc):
        with self.lock:
            self.procs.discard(proc)

    def stop(self, grace=2.0):
        """Ask every running group to end, then kill whatever ignores that."""
        with self.lock:
            self.stopping = True
            procs = list(self.procs)
        signal_groups(procs, signal.SIGTERM)
        deadline = time.monotonic() + grace
        for proc in procs:
            try:
                proc.wait(max(0.0, deadline - time.monotonic()))
            except subprocess.TimeoutExpired:
                pass
        # Even when the leader has exited, a descendant may still hold the group.
        signal_groups(procs, signal.SIGKILL)


def signal_groups(procs, sig):
    for proc in procs:
        try:
            os.killpg(proc.pid, sig)
        except ProcessLookupError:
            pass


def run(root, scratch, index, command, active):
    """Run one command with its own TMPDIR and XDG_RUNTIME_DIR (short paths: socket limit)."""
    home = scratch / str(index)
    (home / 'tmp').mkdir(parents=True)
    (home / 'run').mkdir(mode=0o700)
    env = dict(os.environ, LC_ALL='C.UTF-8', TMPDIR=str(home / 'tmp'), XDG_RUNTIME_DIR=str(home / 'run'))
    started = time.monotonic()
    output_path = home / 'output.txt'
    try:
        # A file, not a pipe: a descendant that escaped the group cannot hold it open.
        with output_path.open('w') as sink:
            proc = active.spawn(command, cwd=root, env=env, stdin=subprocess.DEVNULL,
                                stdout=sink, stderr=subprocess.STDOUT)
            if proc is None:
                return command, 130, '', 0.0
            try:
                status = proc.wait()
            finally:
                active.finished(proc)
        output = output_path.read_text(errors='replace')
    except OSError as error:
        status, output = 127, f'cannot start: {error}\n'
    return command, status, output, time.monotonic() - started


def say(text=''):
    print(text, flush=True)


def show(label, bad, output, seconds, github):
    """Print one command's result as a single block, so parallel logs never mix."""
    if github:
        say(f'::group::{label}')
    say(f'{"FAIL" if bad else "PASS"}  {label}  ({seconds:.0f}s)')
    if bad or github:
        say(output.rstrip('\n'))
    if github:
        say('::endgroup::')
        if bad:
            say(f'::error::{label}: failed or skipped a required check')


def main(root=ROOT, tests=None):
    try:
        jobs = int(os.environ.get('RUN_ALL_JOBS') or 2)
    except ValueError:
        jobs = 0
    if jobs < 1:
        say('run-all: RUN_ALL_JOBS must be a whole number, at least 1')
        return 2
    strict = os.environ.get('RUN_ALL_STRICT') == '1'
    github = os.environ.get('GITHUB_ACTIONS') == 'true'
    tests = commands(root) if tests is None else tests
    started, skipped, failed = time.monotonic(), [], []
    active, interrupted = Active(), False
    with tempfile.TemporaryDirectory(prefix='ra.') as scratch_dir:
        scratch = Path(scratch_dir)
        pool = ThreadPoolExecutor(max_workers=jobs)
        try:
            futures = [pool.submit(run, root, scratch, i, c, active) for i, c in enumerate(tests)]
            for future in as_completed(futures):
                command, status, output, seconds = future.result()
                label = ' '.join(command)
                skips = [line for line in output.splitlines() if line.startswith('skip:') or 'skipped=' in line]
                blocked = [s for s in skips if strict and not ALLOWED_SKIPS.search(s)]
                skipped += [(label, s, s in blocked) for s in skips]
                bad = status != 0 or bool(blocked)
                if bad:
                    failed.append(label)
                show(label, bad, output, seconds, github)
        except KeyboardInterrupt:  # a terminal's Ctrl+C: end running tests, drop queued ones
            interrupted = True
            active.stop()
        finally:
            pool.shutdown(wait=True, cancel_futures=True)
    if interrupted:
        say('run-all: interrupted; running tests were stopped')
        return 130
    if skipped:
        say('\nSkipped:')
        for label, line, not_allowed in skipped:
            say(f'  {"NOT ALLOWED  " if not_allowed else ""}{label}: {line}')
    if failed:
        say(f'\n{len(failed)} failed:')
        for label in failed:
            say(f'  {label}')
    say(f'\n{len(tests) - len(failed)} passed, {len(failed)} failed, {len(tests)} commands in {time.monotonic() - started:.0f}s')
    return int(bool(failed))


if __name__ == '__main__':
    sys.exit(main())
