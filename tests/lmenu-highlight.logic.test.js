// The resident lmenu's row highlighting, run from the real LmenuPanel.qml.
// The two functions are cut out of the QML file and evaluated here, so this
// tests the shipped code, not a copy. `reference` is the original one-character
// -at-a-time version: the emitted markup must stay identical to it.
const fs = require("fs")
const assert = require("assert")

const source = fs.readFileSync(process.argv[2], "utf8")
const start = source.indexOf("  function escaped(text) {")
const end = source.indexOf("\n  Connections {", start)
assert(start >= 0 && end > start, "escaped/highlighted not found in LmenuPanel.qml")
const body = source.slice(start, end).replace(/^  function (\w+)\(/gm, "panel.$1 = function (")
const panel = new Function("const panel = {}\n" + body + "\nreturn panel")()
assert.strictEqual(typeof panel.escaped, "function")
assert.strictEqual(typeof panel.highlighted, "function")

function reference(text, query) {
  const esc = t => t.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/ /g, "&nbsp;")
  const words = query.toLowerCase().split(/\s+/).filter(word => word !== "")
  if (words.length === 0)
    return esc(text)
  const marked = new Array(text.length).fill(false)
  const lower = text.toLowerCase()
  for (const word of words) {
    for (let at = lower.indexOf(word); at >= 0; at = lower.indexOf(word, at + word.length))
      marked.fill(true, at, at + word.length)
  }
  let out = ""
  let open = false
  for (let i = 0; i < text.length; i++) {
    if (marked[i] !== open) {
      out += marked[i] ? "<b><u>" : "</u></b>"
      open = marked[i]
    }
    out += esc(text[i])
  }
  return out + (open ? "</u></b>" : "")
}

let checks = 0
function same(text, query, expected) {
  const got = panel.highlighted(text, query)
  assert.strictEqual(got, reference(text, query), `differs from reference for ${JSON.stringify([text, query])}`)
  if (expected !== undefined)
    assert.strictEqual(got, expected, `wrong markup for ${JSON.stringify([text, query])}`)
  checks++
}

const B = "<b><u>", E = "</u></b>"
// Spelled-out expectations: the markup itself, not just agreement with the reference.
same("Bluetooth", "", "Bluetooth")                          // no query
same("Bluetooth", "   ", "Bluetooth")                       // blank query
same("Bluetooth", "zzz", "Bluetooth")                       // no match
same("", "a", "")                                           // empty text
same("Bluetooth", "blue", B + "Blue" + E + "tooth")         // case-insensitive, start
same("Bluetooth", "TOOTH", "Blue" + B + "tooth" + E)        // end of text
same("Bluetooth", "ue", "Bl" + B + "ue" + E + "tooth")      // middle
same("banana", "an", "b" + B + "anan" + E + "a")            // repeats touch: one run
same("abcd", "ab bc", B + "abc" + E + "d")                  // overlapping words: one run
same("abcd", "ab cd", B + "abcd" + E)                       // adjacent words: one run
same("abcd", "cd ab", B + "abcd" + E)                       // word order does not matter
same("abab", "ab", B + "abab" + E)
same("a b", "a b", B + "a" + E + "&nbsp;" + B + "b" + E)    // spaces stay outside the word
same("a  b", "a", B + "a" + E + "&nbsp;&nbsp;b")            // padded column keeps its spaces
same("R&D <tools>", "d <t", "R&amp;" + B + "D" + E + "&nbsp;" + B + "&lt;t" + E + "ools&gt;")
same("x &amp; y", "amp", "x&nbsp;&amp;" + B + "amp" + E + ";&nbsp;y")  // an entity in the text is text
same("<b>bold</b>", "b", "&lt;" + B + "b" + E + "&gt;" + B + "b" + E + "old&lt;/" + B + "b" + E + "&gt;")
same("a>b", ">", "a" + B + "&gt;" + E + "b")                // a marked character is escaped inside the run
same("日本語 入力", "本", "日" + B + "本" + E + "語&nbsp;入力")
same("🎨 Colour", "🎨", B + "🎨" + E + "&nbsp;Colour")    // a surrogate pair stays whole
same("🎨 Colour", "\ud83c", B + "\ud83c" + E + "\udfa8&nbsp;Colour")  // half a pair marks one unit
same("Café", "É", "Caf" + B + "é" + E)
// İ lowercases to two units, so later offsets shift by one: a quirk kept as shipped, not fixed here.
same("İstanbul", "stan", "İs" + B + "tanb" + E + "ul")
same("İ", "i̇", B + "İ" + E)
same("İİ", "i̇i̇", B + "İİ" + E)
same("ǅungla", "ǆ", B + "ǅ" + E + "ungla")
same("e\u0301clair", "e", B + "e" + E + "\u0301clair")      // combining mark is its own unit
same("Straße", "SS", "Straße")                                // no full case folding
same("tab\tsep", "ab", "t" + B + "ab" + E + "\tsep")      // only spaces become non-breaking
same("tail", "tail tail", B + "tail" + E)                   // the same word twice
same("aaa", "aa", B + "aa" + E + "a")                       // the scan resumes after a hit, so no overlap
same("x", "xyz", "x")                                       // query longer than the text

// A long breadcrumb row, marked at both ends and in the middle.
const crumb = "Network   Settings / Wi-Fi / Saved networks / Advanced options / Proxy & DNS  \u2713"
const nb = "&nbsp;"
same(crumb, "net dns \u2713 / adv",
  B + "Net" + E + "work" + nb + nb + nb + "Settings" + nb + B + "/" + E + nb + "Wi-Fi" + nb + B + "/" + E + nb + "Saved" + nb
  + B + "net" + E + "works" + nb + B + "/" + E + nb + B + "Adv" + E + "anced" + nb + "options" + nb + B + "/" + E + nb
  + "Proxy" + nb + "&amp;" + nb + B + "DNS" + E + nb + nb + B + "\u2713" + E)
same(crumb, "net", B + "Net" + E + "work" + "&nbsp;&nbsp;&nbsp;Settings&nbsp;/&nbsp;Wi-Fi&nbsp;/&nbsp;Saved&nbsp;" + B + "net" + E
  + "works&nbsp;/&nbsp;Advanced&nbsp;options&nbsp;/&nbsp;Proxy&nbsp;&amp;&nbsp;DNS&nbsp;&nbsp;\u2713")

// Differential fuzz against the reference over a hostile alphabet.
let seed = 20261226
const rnd = () => (seed = (seed * 1664525 + 1013904223) >>> 0) / 4294967296
const pick = list => list[Math.floor(rnd() * list.length)]
const alphabet = ["a", "b", "A", "B", "u", " ", " ", "&", "<", ">", "-", "é", "É", "ß", "İ", "i̇", "ǅ", "ǆ", "日", "🎨", "\u0301", "\t", ";", "amp"]
const word = n => Array.from({ length: 1 + Math.floor(rnd() * n) }, () => pick(alphabet)).join("")
for (let n = 0; n < 40000; n++) {
  // Mostly short rows, some as long as a padded breadcrumb row (past 100 units).
  const text = word(n % 10 === 0 ? 120 : 24)
  let query = ""
  const parts = Math.floor(rnd() * 4)
  for (let k = 0; k < parts; k++) {
    // Mostly slices of the text, so matches are common, sometimes noise.
    if (rnd() < 0.8 && text.length > 0) {
      const a = Math.floor(rnd() * text.length)
      query += text.slice(a, a + 1 + Math.floor(rnd() * 5))
    } else
      query += word(3)
    query += pick([" ", " ", "  ", "\t", ""])
  }
  same(text, rnd() < 0.5 ? query : query.toUpperCase())
}

// The same query is cheap to repeat: output depends on its two inputs only.
assert.strictEqual(panel.highlighted("Wi-Fi settings", "wi set"), panel.highlighted("Wi-Fi settings", "wi set"))
console.log(`ok: lmenu highlighting matches the reference (${checks} checks)`)
