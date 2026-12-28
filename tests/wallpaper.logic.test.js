"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");

// QML needs `.pragma library` as line 1, which is not JavaScript.
const source = fs.readFileSync(process.argv[2], "utf8").replace(/^\.pragma library\n/, "");
const logic = { exports: {} };
new Function("module", source)(logic);
const { parsePaths, nameOf } = logic.exports;

assert.deepEqual(parsePaths("[]\n"), [], "an empty library is an empty list");
assert.deepEqual(parsePaths('["/w/a.png","/w/b c.jpg"]\n'), ["/w/a.png", "/w/b c.jpg"]);
assert.deepEqual(parsePaths('["/w/q\\"uote.jpg","/w/t\\tab.png","/w/n\\nl.png","/w/\\u0001.jpg","/w/\\\\.png"]'),
  ["/w/q\"uote.jpg", "/w/t\tab.png", "/w/n\nl.png", "/w/\u0001.jpg", "/w/\\.png"],
  "every escape the picker writes is read back");
assert.deepEqual(parsePaths('["/w/雪.png","/w/😀.jpg","/w/del\x7f.jpg"]'),
  ["/w/雪.png", "/w/😀.jpg", "/w/del\x7f.jpg"], "raw UTF-8 and DEL pass through");

for (const text of ["", "{not json", "{}", '{"items":[]}', "null", '"/w/a.png"', "[1]", '["/w/a.png",null]',
  '["/w/a.png",""]', '["/w/a.png"', '[["/w/a.png"]]']) {
  assert.throws(() => parsePaths(text), undefined, `[${text}] must be rejected`);
}

assert.equal(nameOf("/w/a.png"), "a.png");
assert.equal(nameOf("/home/u/Pictures/Wallpapers/Sub Dir/b c.jpg"), "b c.jpg");
assert.equal(nameOf("/w/new\nline.jpg"), "new\nline.jpg", "a name may hold a newline");
assert.equal(nameOf("a.png"), "a.png", "no slash: the whole text");
assert.equal(nameOf("/w/a/"), "", "a trailing slash has no name");

console.log("ok: WallpaperLogic.js");
