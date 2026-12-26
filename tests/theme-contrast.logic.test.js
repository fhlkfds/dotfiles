// Every palette must give readable bar and menu text after theme/Contrast.js:
// the ratios are the ones Theme.qml asks for, on the surfaces it names.
const assert = require("assert/strict");
const fs = require("fs");
const path = require("path");
const root = path.join(__dirname, "..");
const { ratio, fit } = require(path.join(root, "quickshell/.config/quickshell/theme/Contrast.js"));

const hex = text => ({
  r: parseInt(text.slice(1, 3), 16) / 255,
  g: parseInt(text.slice(3, 5), 16) / 255,
  b: parseInt(text.slice(5, 7), 16) / 255
});
assert.equal(Math.round(ratio(hex("#000000"), hex("#ffffff"))), 21);
const fine = hex("#ffffff");
assert.deepEqual(fit(fine, [hex("#000000")], 7), fine, "a readable colour is left alone");

const themes = path.join(root, "hypr/.config/hypr/themes");
let checked = 0;
for (const slug of fs.readdirSync(themes)) {
  const file = path.join(themes, slug, "colors.toml");
  if (!fs.existsSync(file)) continue;
  const role = {};
  for (const [, key, value] of fs.readFileSync(file, "utf8").matchAll(/^(\w+)\s*=\s*"(#[0-9a-fA-F]{6})/gm))
    role[key] ??= hex(value);
  for (const base of ["background_alt", "background"]) {
    const surfaces = [role[base], role.surface];
    for (const [key, want] of [["foreground_bright", 7], ["foreground", 5.6], ["accent", 5.6],
                               ["green", 5.6], ["yellow", 5.6], ["red", 5.6]]) {
      const color = fit(role[key], surfaces, want);
      for (const surface of surfaces)
        assert.ok(ratio(color, surface) >= 4.5, `${slug}: ${key} on ${base} is ${ratio(color, surface).toFixed(2)}`);
    }
  }
  checked++;
}
assert.ok(checked > 5, "no palettes were found");
console.log(`theme contrast: ok (${checked} palettes)`);
