// Everything the update surfaces say, worked out from two inputs: the pending
// packages (`arch-updates count`) and the state file of a run
// (`arch-update-run`). Pure, so tests/updates-widget.logic.test.js can replay
// recorded runs through it under node.

const STEPS = [
  { id: "sync", label: "Check" },
  { id: "download", label: "Download" },
  { id: "install", label: "Install" },
  { id: "finish", label: "Finish" },
  { id: "build", label: "AUR" }
]

const RESULT_TITLE = { ok: "Up to date", cancel: "Stopped", fail: "Update failed" }
const RESULT_PILL = { ok: "Done", cancel: "Stopped", fail: "Failed" }
const RESULT_TONE = { ok: "good", cancel: "warn", fail: "bad" }

// One of: idle (nothing pending), choose, auth, run, ok, cancel, fail.
function view(run, total) {
  if (run && run.phase) {
    if (run.phase !== "done")
      return run.auth && run.auth.needed ? "auth" : "run"
    return RESULT_TITLE[run.result] ? run.result : "fail"
  }
  return total > 0 ? "choose" : "idle"
}

function isEnded(v) { return v === "ok" || v === "cancel" || v === "fail" }
function isRunning(v) { return v === "run" || v === "auth" }

function plural(n, word) { return n + " " + word + (n === 1 ? "" : "s") }

function title(v, run, total) {
  if (v === "ok" && total > 0)
    return "Updated" // one side only; the other is still waiting
  if (isEnded(v))
    return RESULT_TITLE[v]
  if (v === "auth")
    return "Password needed"
  if (v === "run")
    return run.total > 0 ? run.done + " of " + run.total + " installed" : "Updating"
  return total > 0 ? plural(total, "update") : "Up to date"
}

// `checkedAt` is ready-made text ("3:05 PM") or "".
function subtitle(v, run, counts, checkedAt) {
  if (isEnded(v))
    return run.why || ""
  if (v === "auth")
    return "Updating installs system files"
  if (v === "run")
    return stepText(run)
  const parts = []
  if (v === "choose")
    parts.push(counts.repo + " from pacman, " + counts.aur + " from the AUR")
  if (counts.stale)
    parts.push("last check failed")
  if (checkedAt)
    parts.push("checked " + checkedAt)
  return parts.join(" · ")
}

function stepText(run) {
  if (run.cancelling)
    return "Stopping safely"
  return run.step || "Starting"
}

// How far along the step list a run is: an index into STEPS, past the end once
// it succeeded, -1 when it stopped or has not begun.
function stepNumber(v, run) {
  if (v === "ok")
    return STEPS.length
  if (v !== "run")
    return -1
  return STEPS.findIndex(step => step.id === run.phase)
}

// The steps a run can reach: "AUR" is not one of them for a pacman-only run.
function steps(run) {
  return run && run.scope === "repo" ? STEPS.slice(0, 4) : STEPS
}

function fraction(run) {
  return run && run.total > 0 ? run.done / run.total : 0
}

function pill(v, run, state) {
  if (isEnded(v))
    return RESULT_PILL[v]
  if (v === "auth")
    return "Password"
  if (v === "run")
    return run.total > 0 ? run.done + "/" + run.total : "…"
  if (state.updating || state.queued)
    return "…"
  return state.total > 0 ? String(state.total) : ""
}

function tone(v, stale) {
  if (RESULT_TONE[v])
    return RESULT_TONE[v]
  return v === "idle" && stale ? "warn" : "accent"
}

function stopLabel(run) {
  if (run.cancelling)
    return "Stopping"
  return run.phase === "install" ? "Stop after this package" : "Cancel"
}

// What tick `index` of `count` shows. A tick stands for several packages when
// there are more packages than ticks.
function tick(index, count, run) {
  const reach = total => Math.floor(count * (total || 0) / Math.max(1, run.total || 0))
  const done = reach(run.done)
  if (index < done) return "done"
  if (index === done && run.phase === "install") return "working"
  return index < reach(run.downloaded) ? "downloaded" : "waiting"
}

function took(seconds) {
  const s = Math.max(0, Math.round(seconds))
  return s < 60 ? s + " s" : Math.floor(s / 60) + " min " + (s % 60) + " s"
}

function summary(run) {
  // A run that was killed never reported how or when it ended.
  if (run.exit === undefined || run.exit === null)
    return "It left no exit code."
  if (run.done > 0)
    return "Took " + took((run.ended || 0) - (run.started || 0)) + ". Exit code " + run.exit + "."
  return "It ended with exit code " + run.exit + "."
}

const VERBS = { waiting: "waiting", done: "updated", working: "installing", removed: "removed" }

function verb(pkg, v) {
  if (!isRunning(v) && !isEnded(v))
    return ""
  if (pkg.state === "waiting" && isEnded(v))
    return "not changed"
  if (pkg.state === "done" && !pkg.old)
    return "installed"
  return VERBS[pkg.state] || ""
}

function versions(pkg) {
  if (pkg.old && pkg.new)
    return pkg.old + " → " + pkg.new
  return pkg.old || (pkg.new ? "new, " + pkg.new : "")
}

// The list to show: the packages of the run once it knows them, else the ones
// that are waiting. A run that never got that far falls back to its own scope.
function rows(packages, run, v) {
  const known = run && run.packages && run.packages.length > 0
  const inScope = pkg => !run || !run.scope || run.scope === "both" || pkg.source === run.scope
  const source = known ? run.packages : packages.filter(inScope)
  return source.map(pkg => ({
    name: String(pkg.name || ""),
    versions: versions(pkg),
    state: known ? String(pkg.state || "waiting") : "waiting",
    verb: verb(known ? pkg : { state: "waiting" }, v)
  }))
}

// The row to keep in view. The log can lag behind the screen, so several rows
// may still say "installing"; the step names the newest one.
function workingRow(rows, run) {
  const step = run ? run.step : ""
  return rows.findIndex(row => row.state === "working" && step === "Installing " + row.name)
}

// What is still pending after a run: everything it did not install or remove.
function settle(packages, run) {
  const gone = new Set((run.packages || [])
    .filter(pkg => pkg.state === "done" || pkg.state === "removed")
    .map(pkg => pkg.name))
  return packages.filter(pkg => !gone.has(pkg.name))
}

function countOf(packages, source) {
  return packages.filter(pkg => pkg.source === source).length
}

// Accepts only the documented shape, so a half-written or foreign cache file
// can never put "undefined" on the bar.
function cleanPackages(list) {
  if (!Array.isArray(list))
    return []
  return list
    .filter(pkg => pkg && pkg.name && (pkg.source === "repo" || pkg.source === "aur"))
    .map(pkg => ({
      name: String(pkg.name), old: String(pkg.old || ""),
      new: String(pkg.new || ""), source: pkg.source
    }))
}

if (typeof module !== "undefined" && module) {
  module.exports = {
    view, isEnded, isRunning, title, subtitle, stepText, stepNumber, steps,
    fraction, pill, tone, stopLabel, took, tick, summary, versions, rows, workingRow,
    settle, countOf, cleanPackages
  }
}
