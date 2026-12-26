"use strict";

// Run the actual QML state handlers with process/timer fixtures, without a
// desktop session or any package-manager calls.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const file = path.resolve(process.argv[2]);
const source = fs.readFileSync(file, "utf8");
const Logic = require(path.join(path.dirname(file), "updates/UpdatesLogic.js"));

const PACKAGES = [
  { name: "linux", old: "7.0.5", new: "7.0.6", source: "repo" },
  { name: "mesa", old: "26.1", new: "26.2", source: "repo" },
  { name: "brave-bin", old: "1.1", new: "1.2", source: "aur" },
  { name: "held", old: "1", new: "2", source: "aur" },
  { name: "yay-bin", old: "12.4", new: "12.5", source: "aur" }
];

function fixture(stale = false) {
  const root = {
    packages: PACKAGES, repoCount: 2, aurCount: 3, totalCount: 5,
    stale, updating: true, queuedScope: "", lastAttempt: 0, lastSuccess: 0,
    minRefreshGap: 600000, notifications: [], scripts: "/scripts", runDir: "/run/arch-update-run",
    panelVisible: true, run: {},
    get view() { return Logic.view(this.run, this.totalCount); },
    get running() { return Logic.isRunning(this.view); },
    get ended() { return Logic.isEnded(this.view); },
    notify(message) { this.notifications.push(message); }
  };
  const context = {
    root, Logic, countProc: { running: false }, updateProc: { running: false },
    startProc: { running: false, command: [] },
    stateFile: { reloads: 0, written: [], reload() { this.reloads++; }, setText(text) { this.written.push(text); } },
    lostTimer: { restarts: 0, restart() { this.restarts++; } },
    countOutput: { text: "" }, countError: { text: "" },
    pollTimer: { restarts: 0, restart() { this.restarts++; } },
    console: { warn() {} }, Date
  };
  vm.createContext(context);
  for (const name of ["refresh", "start", "startFallback", "handleStart", "handleCount", "handleUpdate",
    "setPackages", "handleRun", "settle", "dismiss", "closePanel", "handleNoAnswer", "handleLostRun"]) {
    const start = source.indexOf("  function " + name + "(");
    assert.ok(start >= 0, "missing QML handler: " + name);
    const end = source.indexOf("\n  }\n", start);
    assert.ok(end >= 0);
    vm.runInContext(source.slice(start, end + 4), context);
    root[name] = context[name];
  }
  return context;
}
const names = root => root.packages.map(pkg => pkg.name).join(" ");

// --- the count ---------------------------------------------------------------
// The script's JSON must restore the count after a failed AUR check. A later
// failure (including malformed JSON) preserves the displayed count and names.
for (const packages of [PACKAGES.slice(1), []]) {
  const { root, countOutput, pollTimer } = fixture(true);
  countOutput.text = JSON.stringify({ repo: 1, aur: 3, total: 4, packages }) + "\n";
  root.handleCount(0);
  assert.equal(root.repoCount, packages.filter(pkg => pkg.source === "repo").length);
  assert.equal(root.aurCount, packages.filter(pkg => pkg.source === "aur").length);
  assert.equal(root.totalCount, packages.length);
  assert.equal(names(root), packages.map(pkg => pkg.name).join(" "));
  assert.equal(root.stale, false);
  assert.ok(root.lastSuccess > 0);
  assert.equal(pollTimer.restarts, 1);
}

for (const [code, output] of [[1, ""], [0, ""], [0, "not JSON"]]) {
  const { root, countOutput, countError, pollTimer } = fixture();
  countOutput.text = output;
  countError.text = "unexpected yay output: error: request failed\n";
  root.handleCount(code);
  assert.equal(root.totalCount, 5);
  assert.equal(root.packages, PACKAGES);
  assert.equal(root.stale, true);
  assert.equal(pollTimer.restarts, 1);
}

// --- the terminal fallback -----------------------------------------------------
for (const stale of [false, true]) {
  for (const scope of ["all", "repo", "aur"]) {
    const { root, pollTimer } = fixture(stale);
    root.handleUpdate(0, scope + "\n", "");
    assert.equal(root.repoCount, scope === "aur" ? 2 : 0);
    assert.equal(root.aurCount, scope === "repo" ? 3 : 0);
    assert.equal(root.totalCount, root.repoCount + root.aurCount);
    assert.equal(root.packages.length, root.totalCount);
    assert.equal(root.stale, stale && scope !== "all");
    assert.equal(root.updating, false);
    assert.equal(root.notifications.length, 0);
    assert.equal(pollTimer.restarts, 1);
    assert.ok(root.lastAttempt > 0);
  }
}

for (const [code, output] of [[1, "all"], [42, "aur"], [0, ""], [0, "garbage"], [0, "all\ndiagnostic"]]) {
  const { root } = fixture();
  root.handleUpdate(code, output, "failure");
  assert.equal(root.totalCount, 5, "failure or invalid scope must preserve counts");
  assert.equal(root.packages, PACKAGES);
  assert.equal(root.stale, true);
  assert.equal(root.updating, false);
  assert.equal(root.notifications.length, 1);
}

const cooldown = fixture();
cooldown.root.handleUpdate(0, "repo", "");
cooldown.root.refresh();
assert.equal(cooldown.countProc.running, false, "update completion must enforce the request floor");
cooldown.root.lastAttempt = Date.now() - cooldown.root.minRefreshGap - 1;
cooldown.root.refresh();
assert.equal(cooldown.countProc.running, true);

// --- starting a run --------------------------------------------------------------
const queued = fixture();
queued.countProc.running = true;
queued.root.start("aur");
assert.equal(queued.root.queuedScope, "aur", "a click during a check must be kept, not dropped");
assert.equal(queued.startProc.running, false);
queued.countProc.running = false;
queued.root.start("aur");
assert.equal(queued.startProc.running, true);
assert.equal(queued.startProc.command.join(" "), "python3 /scripts/arch-update-run start --scope aur");
queued.root.start("repo");
assert.equal(queued.startProc.command.at(-1), "aur", "a second click must not change a start in progress");

// The password goes through a socket in the run folder. With no private folder
// the update runs in the terminal, never through one that other users can write.
const runDir = source.match(/readonly property string runDir: ([^\n]+(?:\n +\|\|[^\n]+)*)/)[1];
const runDirFor = env => vm.runInNewContext(runDir, { Quickshell: { env: name => env[name] ?? null } });
assert.equal(runDirFor({ XDG_RUNTIME_DIR: "/run/user/1000" }), "/run/user/1000/arch-update-run");
assert.equal(runDirFor({ ARCH_UPDATE_RUN_DIR: "/x", XDG_RUNTIME_DIR: "/run/user/1000" }), "/x");
assert.equal(runDirFor({}), "", "no fallback to a shared folder");
const unsafe = fixture();
unsafe.root.runDir = "";
unsafe.root.start("both");
assert.equal(unsafe.startProc.running, false);
assert.equal(unsafe.updateProc.running, true, "the terminal takes over");

for (const code of [0, 4]) {
  const { root, stateFile } = fixture();
  root.handleStart(code, "");
  assert.equal(stateFile.reloads, 1, "started and already-running both show the run");
  assert.equal(root.notifications.length, 0);
}
const fallback = fixture();
fallback.root.updating = false;
fallback.root.handleStart(3, "no sudo");
assert.equal(fallback.updateProc.running, true, "unsupported systems get the terminal");
assert.equal(fallback.root.updating, true);
assert.equal(fallback.root.panelVisible, false);
const crashed = fixture();
crashed.root.handleStart(1, "Traceback");
assert.equal(crashed.root.notifications.length, 1, "a crash must say so");
assert.equal(crashed.updateProc.running, false);

// --- following a run ----------------------------------------------------------------
const state = (phase, more = {}) => ({
  phase, scope: "both", step: "", auth: { needed: false, error: "" }, cancelling: false,
  downloaded: 0, done: 0, total: 5, result: "", why: "", exit: null, errors: [],
  started: 1000, ended: 0,
  packages: PACKAGES.map(pkg => ({ name: pkg.name, old: pkg.old, new: pkg.new, state: "waiting" })), ...more
});
const finished = (done, result, more = {}) => {
  const run = state("done", { done, result, ended: 1065, exit: result === "ok" ? 0 : 1, ...more });
  run.packages.forEach((pkg, index) => { pkg.state = index < done ? "done" : "waiting"; });
  return run;
};
const feed = (context, run) => context.root.handleRun(JSON.stringify(run));

const whole = fixture(true);
feed(whole, {});
assert.equal(whole.root.view, "choose");
feed(whole, state("auth", { auth: { needed: true, error: "" } }));
assert.equal(whole.root.view, "auth");
feed(whole, state("install", { done: 2 }));
assert.equal(whole.root.view, "run");
whole.root.handleRun("{\"phase\": \"ins");
assert.equal(whole.root.view, "run", "a half-written file must not disturb the view");
feed(whole, finished(5, "ok"));
assert.equal(whole.root.view, "ok");
assert.equal(whole.root.totalCount, 0);
assert.equal(whole.root.stale, false);
assert.equal(whole.pollTimer.restarts, 1);
whole.root.closePanel();
assert.equal(whole.root.view, "idle", "a finished update is gone once it has been seen");

// Stopped halfway: what was installed leaves the list, the rest stays.
for (const result of ["cancel", "fail"]) {
  const part = fixture();
  feed(part, state("install"));
  feed(part, finished(2, result));
  assert.equal(part.root.view, result);
  assert.equal(names(part.root), "brave-bin held yay-bin");
  part.root.closePanel();
  assert.equal(part.root.view, result, "a problem stays until its Close button");
  part.root.dismiss();
  assert.equal(part.root.view, "choose");
}

// The runner hung up while its file still says it is working.
const late = fixture();
feed(late, state("install", { done: 1 }));
late.root.dismiss();
assert.equal(late.root.view, "run", "a run in progress cannot be dismissed");
late.root.handleNoAnswer();
assert.equal(late.stateFile.reloads, 1, "read the file again before calling a run lost");
assert.equal(late.root.view, "run");
late.root.handleLostRun();
assert.equal(late.root.view, "fail");
assert.equal(JSON.parse(late.stateFile.written.at(-1)).result, "fail");
const raced = fixture();
feed(raced, state("install"));
raced.root.handleNoAnswer();
feed(raced, finished(5, "ok"));
raced.root.handleLostRun();
assert.equal(raced.root.view, "ok", "a run that just ended must not be marked as lost");

// --- wording -----------------------------------------------------------------------------
const pill = (run, more = {}) => {
  const view = Logic.view(run, 142);
  return Logic.pill(view, run, { total: 142, updating: false, queued: false, ...more });
};
assert.equal(pill({}), "142");
assert.equal(Logic.title("choose", {}, 1), "1 update");
assert.equal(Logic.title("choose", {}, 142), "142 updates");
assert.match(Logic.title("run", state("install", { done: 2 }), 5), /^2 of 5/);
assert.equal(Logic.title("auth", state("auth"), 5), "Password needed");
assert.equal(Logic.tone("fail", false), "bad");
assert.equal(Logic.fraction(state("install", { done: 2 })), 0.4);
assert.ok(Logic.steps(state("sync", { scope: "repo" })).every(step => step.label !== "AUR"),
  "an official-only update has no AUR step");
const rows = Logic.rows(PACKAGES, finished(2, "cancel"), "cancel");
assert.equal(rows.length, 5);
assert.equal(rows.filter(row => row.state === "done").length, 2);
assert.ok(rows.every(row => row.versions.includes(" → ")));
assert.equal(Logic.cleanPackages(undefined).length, 0);

// The log lags behind the screen: attica is done but not logged yet.
const lagging = ["attica", "perl", "qt6-base"].map(name => ({ name, state: "working" }));
assert.equal(Logic.workingRow(lagging, { step: "Installing perl" }), 1,
  "the list follows the package that is named above it");
assert.equal(Logic.workingRow(lagging, { step: "Finishing up" }), -1);
assert.equal(Logic.workingRow([], null), -1);

const half = { phase: "install", total: 200, downloaded: 200, done: 100 };
assert.deepEqual([0, 9, 10, 11, 19].map(i => Logic.tick(i, 20, half)),
  ["done", "done", "working", "downloaded", "downloaded"]);
assert.equal(Logic.tick(0, 20, { phase: "download", total: 0 }), "waiting");
console.log("updates state logic: ok");
