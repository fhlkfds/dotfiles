import Quickshell
import QtQuick
import "SmokeTree.js" as Tree

// The clock dashboard drawn from fake time, weather, media and system readings.
// The popup around it needs a compositor; what it shows and sends is checked
// here.
Scope {
  id: root
  property int failures: 0
  property var sent: []

  function check(name, ok) {
    if (!ok) root.failures++
    console.log((ok ? "ok   " : "FAIL ") + name)
  }

  QtObject {
    id: fakeClock
    property date date: new Date(2026, 8, 23, 22, 8, 48)
    function zonedDate() { return date }
  }

  QtObject {
    id: fakeWeather
    property bool hasData: false
    property string status: "error"
    property var current: null
    property string locationName: "Chicago"
    property var upcomingHours: []
    property var upcomingDays: []
    property var cityResults: []
    property string citySearchStatus: "idle"
    property bool userChoice: false
    property bool isDefault: false
    property bool savingDefault: false
    property string defaultError: ""
    function updateCityQuery(query) { cityResults = []; citySearchStatus = "idle" }
    function searchCities(query) { root.sent.push("search " + query) }
    function canPickCity(query) { return cityResults.length > 0 }
    function selectCity(city) { locationName = city.name; userChoice = true; hasData = false; return true }
    function saveDefault() { root.sent.push("save default") }
    function codeLabel(code) { return "Sky " + code }
    function codeGlyph(code, isDay) { return isDay ? "D" : "N" }
    function isDayAt(iso) { return true }
    function fmtHour(iso) { return iso }
    function fmtDay(iso) { return iso }
  }

  QtObject {
    id: fakeMedia
    property bool hasTrack: false
    property string trackTitle: "A song"
    property string trackArtist: "A singer"
    property string trackArtUrl: ""
    property string glyphPrevious: "<"
    property string glyphNext: ">"
    property string playGlyph: "="
    property bool canPrevious: false
    property bool canNext: true
    function previous() { root.sent.push("previous") }
    function togglePlaying() { root.sent.push("play") }
    function next() { root.sent.push("next") }
  }

  QtObject {
    id: fakeSystem
    property real cpuPercent: 84
    property real memFraction: 0.67
    property real diskFraction: 0.5
    property real uptimeSeconds: 60
    property real rxRate: 10
    property real txRate: 20
    function fmtUptime(s) { return s + "s" }
    function fmtRate(b) { return b + " B/s" }
  }

  FloatingWindow {
    color: Theme.bg
    implicitWidth: 1100
    implicitHeight: 600
    DashboardView {
      id: view
      clock: fakeClock
      weather: fakeWeather
      media: fakeMedia
      system: fakeSystem
      onDismissed: root.sent.push("dismissed")
    }
  }

  Timer {
    interval: 400
    running: true
    onTriggered: {
      view.shown = true
      root.check("the time and date follow the clock", Tree.named(view, "time").text === "10:08"
                 && Tree.shows(view, "Wednesday, September 23") && Tree.shows(view, "Week 39"))
      root.check("the next holiday is counted down", Tree.named(view, "holiday").text === "Columbus Day in 19 days")
      root.check("failed weather says so", Tree.shows(view, "Weather could not be loaded"))
      root.check("no track says so and has no buttons",
                 Tree.shows(view, "Nothing playing") && !Tree.named(view, "next").visible)
      root.check("system readings are percentages",
                 Tree.shows(view, "84%") && Tree.shows(view, "67%") && Tree.shows(view, "50%"))

      const size = [view.implicitWidth, view.implicitHeight].join()
      Tree.button(view, "›").clicked()
      root.check("the arrow steps to the next month", Tree.named(view, "month").text === "October 2026")
      root.check("today is not marked in another month", Tree.named(view, "today") === null)
      root.check("stepping months keeps the size", size === [view.implicitWidth, view.implicitHeight].join())
      view.shown = false
      view.shown = true
      root.check("opening again shows this month", Tree.named(view, "month").text === "September 2026")

      fakeWeather.current = { temp: 103.6, feels: 109, humidity: 58, wind: 9, code: 2, isDay: false }
      fakeWeather.upcomingHours = [0, 1, 2, 3].map(h => ({ time: "h" + h, code: 1, temp: 90 + h }))
      fakeWeather.upcomingDays = [{ date: "Wed", code: 0, tMin: 91, tMax: 116 }]
      fakeWeather.hasData = true
      fakeWeather.status = "loading"
      root.check("weather appears when it arrives", Tree.named(view, "temperature").text === "104°"
                 && Tree.shows(view, "Feels 109°") && Tree.shows(view, "h3") && !Tree.shows(view, "h1")
                 && Tree.shows(view, "91°") && Tree.shows(view, "116°"))

      fakeMedia.hasTrack = true
      Tree.named(view, "play").clicked()
      Tree.named(view, "next").clicked()
      root.check("the buttons drive the player", root.sent.join() === "play,next")
      root.check("previous is off when there is none", !Tree.named(view, "previous").enabled)

      root.sent = []
      const drawn = [view.implicitWidth, view.implicitHeight].join()
      const field = Tree.named(view, "city-field")
      root.check("nothing asks to be saved until a city is picked", !Tree.named(view, "city-default").visible)
      Tree.button(view, "Change").clicked()
      root.check("Change opens an empty search", field.visible && field.activeFocus && field.text === "")
      field.text = "zz"
      fakeWeather.citySearchStatus = "error"
      root.check("a failed search says so", Tree.shows(view, "The search failed"))
      fakeWeather.citySearchStatus = "ok"
      root.check("no match says so", Tree.shows(view, "No city starts with that"))
      field.accepted()
      root.check("Enter without a match picks nothing", fakeWeather.locationName === "Chicago")
      field.text = "par"
      fakeWeather.cityResults = [{ name: "Paris", detail: "Île-de-France, FR" }, { name: "Paris", detail: "Texas, US" },
        { name: "Paramaribo", detail: "SR" }].concat(Array(5).fill({ name: "Parma", detail: "IT" }))
      root.check("matches show where they are", Tree.shows(view, "Paramaribo") && Tree.shows(view, "Texas, US"))
      root.check("searching keeps the size", drawn === [view.implicitWidth, view.implicitHeight].join())
      field.accepted()
      root.check("Enter picks the first match and shows its weather",
                 Tree.named(view, "city").text === "Paris" && !field.visible && view.activeFocus)
      root.check("loading the new city keeps the size", Tree.shows(view, "Loading the weather")
                 && drawn === [view.implicitWidth, view.implicitHeight].join())

      Tree.button(view, "Set as default").clicked()
      root.check("a picked city can be saved", root.sent.join() === "save default")
      fakeWeather.defaultError = "no room"
      root.check("a failed save says so", Tree.shows(view, "Not saved") && Tree.button(view, "Try again") !== null)
      fakeWeather.defaultError = ""
      fakeWeather.isDefault = true
      root.check("a saved city is marked", Tree.named(view, "city-saved").text === "Default"
                 && !Tree.named(view, "city-default").visible)

      Tree.button(view, "Change").clicked()
      field.text = "ber"
      view.shown = false
      root.check("closing the dashboard ends the search", !field.visible && field.text === "")
      fakeClock.date = new Date(2026, 8, 24, 0, 1, 0)
      root.check("a closed dashboard does not follow the clock", Tree.named(view, "time").text === "10:08")
      view.shown = true
      root.check("a new day arrives on opening", Tree.shows(view, "Thursday, September 24"))

      if (root.failures === 0) console.log("ok: clock dashboard view")
      Qt.quit()
    }
  }
}
