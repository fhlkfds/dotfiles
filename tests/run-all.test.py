#!/usr/bin/env python3
"""Check the parallel test runner's failure, skip, isolation and parallelism rules."""
from contextlib import redirect_stdout
from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path
from unittest import mock
import io
import json
import os
import signal
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = spec_from_file_location('run_all', ROOT / 'tests/run_all.py')
run_all = module_from_spec(spec)
spec.loader.exec_module(run_all)
CLEAN = dict.fromkeys(('RUN_ALL_STRICT', 'RUN_ALL_JOBS', 'GITHUB_ACTIONS'), '')
# Runs the engine in its own process, so a test can send SIGINT to the runner alone.
DRIVER = '''import importlib.util, json, sys
from pathlib import Path
spec = importlib.util.spec_from_file_location('run_all', sys.argv[3])
run_all = importlib.util.module_from_spec(spec)
spec.loader.exec_module(run_all)
sys.exit(run_all.main(Path(sys.argv[1]), json.loads(sys.argv[2])))
'''


def alive(pid):
    try:
        with open(f'/proc/{pid}/stat') as stat:
            return stat.read().rsplit(')', 1)[1].split()[0] != 'Z'
    except FileNotFoundError:
        return False


class RunAllTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix='run-all-test.')
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)

    def script(self, name, body):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(body)
        return ['bash', name]

    def suite(self, tests, **env):
        out = io.StringIO()
        with mock.patch.dict(os.environ, {**CLEAN, **env}), redirect_stdout(out):
            return run_all.main(self.root, tests), out.getvalue()

    def test_failures_fail_the_run_and_print_only_their_log(self):
        ok = self.script('ok.sh', 'echo quiet-log\n')
        bad = self.script('bad.sh', 'echo broke-here\nexit 3\n')
        status, out = self.suite([ok, bad, ['no-such-binary']])
        self.assertEqual(status, 1)
        self.assertIn('broke-here', out)
        self.assertNotIn('quiet-log', out)
        self.assertIn('cannot start', out)
        self.assertIn('2 failed:', out)

    def test_skips_only_fail_in_strict_mode_unless_headless(self):
        odd = self.script('odd.sh', 'echo "skip: qmllint is not installed"\n')
        unit = self.script('unit.sh', 'echo "OK (skipped=2)"\n')
        headless = self.script('headless.sh', 'echo "skip: no Wayland session"\n')
        self.assertEqual(self.suite([odd, unit, headless])[0], 0)
        status, out = self.suite([odd, unit, headless], RUN_ALL_STRICT='1')
        self.assertEqual(status, 1)
        self.assertIn('NOT ALLOWED  bash odd.sh: skip: qmllint', out)
        self.assertIn('NOT ALLOWED  bash unit.sh: OK (skipped=2)', out)
        self.assertNotIn('NOT ALLOWED  bash headless.sh', out)

    def test_jobs_run_in_parallel_and_each_gets_its_own_directories(self):
        # Each script waits for the other's marker, which only happens when both run at once.
        tests = [self.script(f'{me}.sh', f'''touch "{self.root}/{me}"
[[ $(stat -c %a "$XDG_RUNTIME_DIR") == 700 ]] || exit 1
echo "dirs $TMPDIR $XDG_RUNTIME_DIR"
for _ in $(seq 20); do [[ -e "{self.root}/{other}" ]] && exit 0; sleep 0.05; done
exit 1
''') for me, other in (('one', 'two'), ('two', 'one'))]
        status, out = self.suite(tests, GITHUB_ACTIONS='true', RUN_ALL_JOBS='2')
        self.assertEqual(status, 0, out)
        self.assertEqual(len({l for l in out.splitlines() if l.startswith('dirs ')}), 2)
        self.assertIn('::group::bash one.sh', out)

    def test_ctrl_c_ends_running_groups_cancels_queued_tests_and_cleans_up(self):
        # hold.sh ignores INT and TERM and leaves a descendant in its process group.
        # With one job, queued.sh must never start once the runner is interrupted.
        hold = self.script('hold.sh', f'''trap '' INT TERM
sleep 20 &
echo $! > "{self.root}/child.pid.tmp" && mv "{self.root}/child.pid.tmp" "{self.root}/child.pid"
wait
''')
        queued = self.script('queued.sh', f'touch "{self.root}/queued-started"\n')
        tmp = self.root / 'tmp'
        tmp.mkdir()
        env = {**os.environ, **CLEAN, 'RUN_ALL_JOBS': '1', 'TMPDIR': str(tmp)}
        runner = subprocess.Popen([sys.executable, '-c', DRIVER, str(self.root), json.dumps([hold, queued]),
                                   str(ROOT / 'tests/run_all.py')],
                                  env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        self.addCleanup(lambda: runner.poll() is None and runner.kill())
        child_pid = self.root / 'child.pid'
        deadline = time.monotonic() + 10
        while not child_pid.exists() and time.monotonic() < deadline:
            time.sleep(0.02)
        self.assertTrue(child_pid.exists(), 'the held test never started')
        pid = int(child_pid.read_text())

        started = time.monotonic()
        runner.send_signal(signal.SIGINT)
        out, _ = runner.communicate(timeout=15)
        elapsed = time.monotonic() - started

        self.assertEqual(runner.returncode, 130, out)
        self.assertLess(elapsed, 6, f'runner took {elapsed:.1f}s to stop')
        # SIGKILL is immediate, but allow a short bounded wait for the kernel to reap it.
        deadline = time.monotonic() + 2
        while alive(pid) and time.monotonic() < deadline:
            time.sleep(0.02)
        self.assertFalse(alive(pid), 'descendant of the interrupted test is still running')
        self.assertFalse((self.root / 'queued-started').exists(), 'queued test started after Ctrl+C')
        self.assertEqual(list(tmp.glob('ra.*')), [], 'scratch directory was not cleaned up')

    def test_bash_launches_the_runner_and_rejects_bad_job_counts(self):
        done = subprocess.run(['bash', 'tests/run-all'], cwd=ROOT, capture_output=True, text=True,
                              env=dict(os.environ, RUN_ALL_JOBS='0'))
        self.assertEqual(done.returncode, 2, done.stderr)


if __name__ == '__main__':
    unittest.main(verbosity=2)
