// Walks a drawn item tree for smokes: what it says, and where its named parts are.

function texts(item) {
  let found = []
  for (const child of item.children) {
    if (!child.visible) continue
    if (child.text !== undefined && child.font !== undefined) found.push(String(child.text))
    found = found.concat(texts(child))
  }
  return found
}

function shows(item, text) { return texts(item).some(found => found.includes(text)) }

function named(item, name) {
  for (const child of item.children) {
    if (child.objectName === name) return child
    const inner = named(child, name)
    if (inner) return inner
  }
  return null
}

// The button in a bar menu with this label.
function button(item, label) {
  for (const child of item.children) {
    if (!child.visible) continue
    if (child.label === label && child.clicked !== undefined) return child
    const inner = button(child, label)
    if (inner) return inner
  }
  return null
}
