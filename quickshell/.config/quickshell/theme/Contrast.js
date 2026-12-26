// Readable text colours. A palette is free to pick an accent or a dim grey that
// is too close to the surface it sits on, so bar and menu text go through fit(),
// which moves a colour towards white or black only as far as it has to. Pure:
// colours are {r, g, b} in 0..1, which a QML color already is.

function channel(v) {
  return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4)
}

function luminance(c) {
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
}

// WCAG contrast ratio, 1 to 21.
function ratio(a, b) {
  const x = luminance(a)
  const y = luminance(b)
  return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05)
}

// The first step from `color` towards white (on a dark surface) or black that
// reaches `want` on every background, as {r, g, b}.
function fit(color, backgrounds, want) {
  const end = luminance(backgrounds[0]) < 0.18 ? 1 : 0
  for (let i = 0; i <= 20; i++) {
    const k = i / 20
    const mixed = {
      r: color.r + (end - color.r) * k,
      g: color.g + (end - color.g) * k,
      b: color.b + (end - color.b) * k
    }
    if (backgrounds.every(bg => ratio(mixed, bg) >= want))
      return mixed
  }
  return { r: end, g: end, b: end }
}

if (typeof module !== "undefined" && module) {
  module.exports = { luminance, ratio, fit }
}
