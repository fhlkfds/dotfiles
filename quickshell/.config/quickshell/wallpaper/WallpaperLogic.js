.pragma library

// `hypr-wallpaper-picker index --paths` prints one JSON array of absolute
// paths, already in display order. Returns the array, or throws when the text
// is not that.
function parsePaths(text) {
  const paths = JSON.parse(text)
  if (!Array.isArray(paths))
    throw new Error("expected a list of paths")
  for (let i = 0; i < paths.length; i++) {
    if (typeof paths[i] !== "string" || paths[i] === "")
      throw new Error("item " + i + " is not a path")
  }
  return paths
}

// The file name shown in the picker: the part after the last "/".
function nameOf(path) {
  return path.slice(path.lastIndexOf("/") + 1)
}

if (typeof module !== "undefined" && module.exports) {
  module.exports = { parsePaths: parsePaths, nameOf: nameOf }
}
