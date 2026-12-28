pragma Singleton
import QtQml

// Test bus. Every fake Process reports here when it starts and stays pending
// until the test finishes it, so a test chooses the order of completions.
QtObject {
  property var pending: []

  function record(proc) { pending.push(proc) }

  // Starts of processes whose command line contains `match`, oldest first.
  function count(match) {
    return pending.filter(p => p.command.join(" ").indexOf(match) !== -1).length
  }

  // Finish the oldest pending process matching `match`; false if none is pending.
  function finish(match, code, out, err) {
    for (var i = 0; i < pending.length; i++) {
      if (pending[i].command.join(" ").indexOf(match) !== -1) {
        const proc = pending.splice(i, 1)[0]
        proc.finish(code, out, err)
        return true
      }
    }
    return false
  }
}
