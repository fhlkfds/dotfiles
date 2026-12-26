#!/usr/bin/env python3
"""Check the parallel test runner's failure, skip, isolation and parallelism rules."""
from contextlib import redirect_stdout
from importlib.util import module_from_spec, spec_from_file_location
from pathlib import Path
from unittest import mock
import io
import os
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = spec_from_file_location('run_all', ROOT / 'tests/run_all.py')
run_all = module_from_spec(spec)
spec.loader.exec_module(run_all)
CLEAN = dict.fromkeys(('RUN_ALL_STRICT', 'RUN_ALL_JOBS', 'QT_QPA_PLATFORM', 'GITHUB_ACTIONS'), '')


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

    def test_panel_window_smoke_is_waived_only_offscreen_and_only_for_that_message(self):
        path = self.root / run_all.PANEL_TEST[1]
        path.parent.mkdir(parents=True)
        path.write_text('print("FAIL x: No PanelWindow backend loaded.")\nraise SystemExit(1)\n')
        self.assertEqual(self.suite([run_all.PANEL_TEST])[0], 1)
        status, out = self.suite([run_all.PANEL_TEST], QT_QPA_PLATFORM='offscreen', RUN_ALL_STRICT='1')
        self.assertEqual(status, 0, out)
        self.assertIn('skip: PanelWindow smoke needs a desktop backend', out)
        self.assertNotIn('NOT ALLOWED', out)
        path.write_text('print("skip: qmllint is not installed\\nNo PanelWindow backend loaded.")\nraise SystemExit(1)\n')
        status, out = self.suite([run_all.PANEL_TEST], QT_QPA_PLATFORM='offscreen', RUN_ALL_STRICT='1')
        self.assertEqual(status, 1, 'an unrelated skip must not hide behind the waiver')
        path.write_text('print("FAIL x: real breakage")\nraise SystemExit(1)\n')
        self.assertEqual(self.suite([run_all.PANEL_TEST], QT_QPA_PLATFORM='offscreen')[0], 1)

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

    def test_bash_launches_the_runner_and_rejects_bad_job_counts(self):
        done = subprocess.run(['bash', 'tests/run-all'], cwd=ROOT, capture_output=True, text=True,
                              env=dict(os.environ, RUN_ALL_JOBS='0'))
        self.assertEqual(done.returncode, 2, done.stderr)


if __name__ == '__main__':
    unittest.main(verbosity=2)
