#!/usr/bin/env python3
"""Run every test in parallel; the engine behind tests/run-all.

RUN_ALL_JOBS sets the worker count (default 4; 1 is serial). RUN_ALL_STRICT=1
(CI) fails on any skip except headless ones: Quickshell UI, Wayland, Docker, the
AUR-only Hyprvoice daemon, the 460 MB speech model. With QT_QPA_PLATFORM=offscreen
the keybind palette's PanelWindow failure is forgiven (no desktop backend).
Under GitHub Actions every log is printed in a group; otherwise only failures.
"""
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path
import os
import re
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
ALLOWED_SKIPS = re.compile(
    r'quickshell|Wayland|docker|hyprvoice not installed|real speech model', re.IGNORECASE)
SLOW_FIRST = 'tests/voice-dictation.test.sh'  # about 60 s, so it overlaps everything else
PANEL_TEST = ['python3', 'tests/keybinds-collector.test.py']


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


def run(root, scratch, index, command):
    """Run one command with its own TMPDIR and XDG_RUNTIME_DIR (short paths: socket limit)."""
    home = scratch / str(index)
    (home / 'tmp').mkdir(parents=True)
    (home / 'run').mkdir(mode=0o700)
    env = dict(os.environ, LC_ALL='C.UTF-8', TMPDIR=str(home / 'tmp'), XDG_RUNTIME_DIR=str(home / 'run'))
    started = time.monotonic()
    try:
        done = subprocess.run(command, cwd=root, env=env, stdin=subprocess.DEVNULL, text=True,
                              errors='replace', stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        status, output = done.returncode, done.stdout
    except OSError as error:
        status, output = 127, f'cannot start: {error}\n'
    return command, status, output, time.monotonic() - started


def say(text=''):
    print(text, flush=True)


def main(root=ROOT, tests=None):
    try:
        jobs = int(os.environ.get('RUN_ALL_JOBS') or 4)
    except ValueError:
        jobs = 0
    if jobs < 1:
        say('run-all: RUN_ALL_JOBS must be a whole number, at least 1')
        return 2
    strict = os.environ.get('RUN_ALL_STRICT') == '1'
    offscreen = os.environ.get('QT_QPA_PLATFORM') == 'offscreen'
    github = os.environ.get('GITHUB_ACTIONS') == 'true'
    tests = commands(root) if tests is None else tests
    started, skipped, failed, ran = time.monotonic(), [], [], 0
    with tempfile.TemporaryDirectory(prefix='ra.') as scratch_dir:
        scratch = Path(scratch_dir)
        with ThreadPoolExecutor(max_workers=jobs) as pool:
            try:
                for future in as_completed([pool.submit(run, root, scratch, i, c) for i, c in enumerate(tests)]):
                    command, status, output, seconds = future.result()
                    label, ran = ' '.join(command), ran + 1
                    skips = [line for line in output.splitlines() if line.startswith('skip:') or 'skipped=' in line]
                    blocked = [s for s in skips if strict and not ALLOWED_SKIPS.search(s)]
                    skipped += [(label, s, s in blocked) for s in skips]
                    waived = offscreen and command == PANEL_TEST and 'No PanelWindow backend loaded.' in output
                    if waived:  # the desktop backend is missing; only the exit status is forgiven
                        skipped.append((label, 'skip: PanelWindow smoke needs a desktop backend', False))
                    bad = (status != 0 and not waived) or bool(blocked)
                    if bad:
                        failed.append(label)
                    show = bad or github
                    if github:
                        say(f'::group::{label}')
                    say(f'{"FAIL" if bad else "PASS"}  {label}  ({seconds:.0f}s)')
                    if show:
                        say(output.rstrip('\n'))
                    if github:
                        say('::endgroup::')
                    if github and (bad or waived):
                        say(f'::{"error" if bad else "warning"}::{label}: '
                            + ('failed or skipped a required check' if bad else 'PanelWindow smoke cannot run offscreen'))
            except KeyboardInterrupt:  # a terminal's Ctrl+C also reaches the running tests
                pool.shutdown(wait=False, cancel_futures=True)
                return 130
    if skipped:
        say('\nSkipped:')
        for label, line, not_allowed in skipped:
            say(f'  {"NOT ALLOWED  " if not_allowed else ""}{label}: {line}')
    if failed:
        say(f'\n{len(failed)} failed:')
        for label in failed:
            say(f'  {label}')
    say(f'\n{ran - len(failed)} passed, {len(failed)} failed, {ran} commands in {time.monotonic() - started:.0f}s')
    return int(bool(failed) or ran != len(tests))


if __name__ == '__main__':
    sys.exit(main())
