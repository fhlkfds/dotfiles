import Quickshell
import Quickshell.Services.Mpris
import QtQuick

// Headless check of MediaState's player choice with fake MPRIS players.
// tests/media-state.test.sh runs it offscreen and fails on any FAIL line.
Scope {
  id: smoke
  property int failures: 0
  function check(name, condition) {
    if (condition) console.log("ok   " + name)
    else { console.log("FAIL " + name); failures += 1 }
  }

  Component {
    id: playerComponent
    QtObject {
      property string dbusName: ""
      property string identity: dbusName
      property int playbackState: MprisPlaybackState.Paused
      readonly property bool isPlaying: playbackState === MprisPlaybackState.Playing
      property string trackTitle: "title"
      property string trackArtist: ""
      property string trackAlbum: ""
      property string trackArtUrl: ""
      property real length: 100
      property bool lengthSupported: true
      property real position: 0
      property bool positionSupported: true
      property real rate: 1
      property bool canSeek: true
      property bool canGoNext: true
      property bool canGoPrevious: true
      property bool canTogglePlaying: true
      property bool loopSupported: false
      property bool shuffleSupported: false
      property bool volumeSupported: false
      property bool canRaise: false
      property bool shuffle: false
      property real volume: 1
      property int loopState: MprisLoopState.None
      signal trackChanged()
    }
  }

  // Every refresh assigns a fresh startStamps object, so this counts them.
  property int refreshes: 0
  Connections {
    target: MediaState
    function onStartStampsChanged() { smoke.refreshes += 1 }
  }

  function make(name, state) {
    return playerComponent.createObject(smoke, { dbusName: name, playbackState: state })
  }
  function names() { return Object.keys(MediaState.startStamps).concat(Object.keys(MediaState.lastStamps)) }
  function activeName() { return MediaState.active ? MediaState.active.dbusName : "" }

  Component.onCompleted: {
    const P = MprisPlaybackState.Playing
    const S = MprisPlaybackState.Paused
    const a = make("a", S), b = make("b", S)

    MediaState.playersOverride = [a, b]
    check("paused players with no history fall back to the first", activeName() === "a")

    b.playbackState = P
    check("a playing player beats a paused one", activeName() === "b")
    a.playbackState = P
    check("newest playing player wins", activeName() === "a")
    a.playbackState = S
    check("the remaining playing player takes over", activeName() === "b")
    b.playbackState = S
    check("all paused: the one that started playing last is kept", activeName() === "a")

    // Rapid changes, no event loop turn in between.
    a.playbackState = P; a.playbackState = S; a.playbackState = P; b.playbackState = P; b.playbackState = S
    check("rapid changes settle on the last player to play", activeName() === "a")

    // Non-active player state changes are noticed with no timer.
    b.playbackState = P
    check("a non-active player starting playback takes over", activeName() === "b")

    // Pin overrides order and survives state changes.
    MediaState.pinPlayer("a")
    check("a pinned player is active", activeName() === "a")
    b.playbackState = S; b.playbackState = P
    check("a pin beats a newer player", activeName() === "a")
    MediaState.pinPlayer("a")
    check("unpinning restores newest-playing", activeName() === "b")

    // Departure prunes the pin and the stamps; reattach starts clean.
    MediaState.pinPlayer("a")
    MediaState.playersOverride = [b]
    check("a departed pinned player clears the pin", MediaState.pinnedDbusName === "")
    check("a departed player's stamps are dropped", names().every(n => n === "b"))
    const a2 = make("a", S)
    MediaState.playersOverride = [a2, b]
    check("a reattached paused player is not preferred", activeName() === "b")
    b.playbackState = S
    a2.playbackState = P
    check("a reattached player can win again", activeName() === "a")

    // Many departures must not grow state.
    for (var i = 0; i < 50; i++) {
      const t = make("tmp" + i, P)
      MediaState.playersOverride = [a2, b, t]
      MediaState.playersOverride = [a2, b]
    }
    check("state holds only live players after many departures",
          Object.keys(MediaState.startStamps).length === 1
          && Object.keys(MediaState.lastStamps).length === 2)

    MediaState.playersOverride = []
    check("no players: nothing active", MediaState.active === null)
    check("no players: no stamps", names().length === 0)
    MediaState.playersOverride = [a2, b]

    // Only list or state changes cost work.
    const before = smoke.refreshes
    a2.trackTitle = "other"; b.position = 12; b.volume = 0.5
    check("track and position changes do no stamp work", smoke.refreshes === before)
    a2.playbackState = S
    check("one state change is one refresh", smoke.refreshes === before + 1)
    idle.baseline = smoke.refreshes
    idle.start()
  }

  Timer {
    id: idle
    property int baseline: 0
    interval: 1500
    onTriggered: {
      smoke.check("an idle second does no work", smoke.refreshes === baseline)
      smoke.check("no position timers while the panel is closed", !MediaState.timelineShown)
      smoke.startSeekChecks()
    }
  }

  // A seek is debounced, so the player or track can change before it is sent.
  property var alpha: null
  property var beta: null
  function startSeekChecks() {
    alpha = make("alpha", MprisPlaybackState.Playing)
    beta = make("beta", MprisPlaybackState.Paused)
    beta.length = 1000
    MediaState.playersOverride = [alpha, beta]
    MediaState.seekToFraction(0.5)
    check("a seek moves the handle at once", MediaState.effectivePosition === 50)
    beta.playbackState = MprisPlaybackState.Playing
    check("another player takes over before the seek is sent", activeName() === "beta")
    seekAfterPlayerChange.start()
  }

  Timer {
    id: seekAfterPlayerChange
    interval: 200
    onTriggered: {
      smoke.check("a queued seek never reaches the player that took over", smoke.beta.position === 0)
      smoke.check("a queued seek is dropped when the player changes", smoke.alpha.position === 0)
      MediaState.playersOverride = [smoke.alpha]
      MediaState.seekToFraction(0.5)
      smoke.alpha.trackChanged()
      smoke.alpha.length = 300
      seekAfterTrackChange.start()
    }
  }

  Timer {
    id: seekAfterTrackChange
    interval: 200
    onTriggered: {
      smoke.check("a queued seek is dropped when the track changes", smoke.alpha.position === 0)
      // alpha -> beta -> alpha, with alpha changing track while beta is active.
      MediaState.playersOverride = [smoke.alpha, smoke.beta]
      smoke.beta.playbackState = MprisPlaybackState.Paused
      smoke.alpha.playbackState = MprisPlaybackState.Playing
      MediaState.seekToFraction(0.5)
      smoke.beta.playbackState = MprisPlaybackState.Playing
      smoke.alpha.trackChanged()
      smoke.beta.playbackState = MprisPlaybackState.Paused
      smoke.check("the first player is active again", smoke.activeName() === "alpha")
      seekAfterBounce.start()
    }
  }

  Timer {
    id: seekAfterBounce
    interval: 200
    onTriggered: {
      smoke.check("a queued seek is dropped when the player switches away and back",
                  smoke.alpha.position === 0 && smoke.beta.position === 0)
      MediaState.seekToFraction(0.25)
      smoke.beta.playbackState = MprisPlaybackState.Stopped
      seekLands.start()
    }
  }

  Timer {
    id: seekLands
    interval: 200
    onTriggered: {
      smoke.check("a seek lands despite another player's state change", smoke.alpha.position === 75)
      console.log(smoke.failures === 0 ? "ok: media state smoke" : "FAIL: media state smoke")
      Qt.quit()
    }
  }
}
