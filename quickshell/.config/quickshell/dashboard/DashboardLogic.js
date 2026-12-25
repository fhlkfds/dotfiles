// Dates and forecast shapes for the clock dashboard. Kept free of QML so node
// can test them (tests/dashboard-state.logic.test.js).

function isoWeek(d) {
  const date = new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()))
  date.setUTCDate(date.getUTCDate() + 3 - (date.getUTCDay() + 6) % 7)
  const yearStart = new Date(Date.UTC(date.getUTCFullYear(), 0, 4))
  return 1 + Math.round(((date - yearStart) / 86400000 - 3 + (yearStart.getUTCDay() + 6) % 7) / 7)
}

// Six Sunday-first weeks. Days outside the month are null, and there are always
// six rows, so stepping through months never resizes the window.
function monthCells(year, month) {
  const lead = new Date(year, month, 1).getDay()
  const count = new Date(year, month + 1, 0).getDate()
  const cells = []
  for (var i = 0; i < 42; i++) {
    const day = i - lead + 1
    cells.push(day >= 1 && day <= count ? new Date(year, month, day) : null)
  }
  return cells
}

function countdown(days) {
  return days === 0 ? "today" : days === 1 ? "tomorrow" : "in " + days + " days"
}

function degrees(t) {
  return (typeof t === "number" && isFinite(t) ? String(Math.round(t)) : "--") + "°"
}

// Every third hour, starting now.
function hourSteps(hours, count) {
  return hours.filter((_, i) => i % 3 === 0).slice(0, count)
}

// Each day's low and high as a 0..1 span of the whole forecast's range, so the
// bars can be compared with each other.
function dayRanges(days, count) {
  const known = days.slice(0, count)
    .filter(d => [d.tMin, d.tMax].every(t => typeof t === "number" && isFinite(t)))
  const low = Math.min(...known.map(d => d.tMin))
  const span = Math.max(1, Math.max(...known.map(d => d.tMax)) - low)
  return known.map(d => ({
    date: d.date, code: d.code, low: d.tMin, high: d.tMax,
    start: (d.tMin - low) / span, end: (d.tMax - low) / span
  }))
}

if (typeof module !== "undefined" && module) {
  module.exports = { isoWeek, monthCells, countdown, degrees, hourSteps, dayRanges }
}
