// Exercise the actual QML parsing functions with deterministic file fixtures.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const qs = path.join(__dirname, '../quickshell/.config/quickshell');
function functions(file) {
  const source = fs.readFileSync(path.join(qs, file), 'utf8');
  const out = [];
  for (const match of source.matchAll(/\bfunction (\w+)\([^)]*\)\s*\{/g)) {
    let end = match.index + match[0].length, depth = 1;
    while (depth && end < source.length) {
      if (source[end] === '{') depth++;
      if (source[end] === '}') depth--;
      end++;
    }
    out.push(source.slice(match.index, end));
  }
  return out.join('\n');
}
function context(file, root, extra = {}) {
  const ctx = vm.createContext({root, console, ...extra});
  // QML also exposes the object's properties as unqualified identifiers.
  for (const key of Object.keys(root))
    Object.defineProperty(ctx, key, {get: () => root[key], set: v => {root[key] = v;}, enumerable: true});
  vm.runInContext(functions(file), ctx);
  Object.assign(root, Object.fromEntries(Object.entries(ctx).filter(([, v]) => typeof v === 'function')));
  return ctx;
}
const checks = [];
function check(name, run) {
  try { run(); console.log('ok:', name); }
  catch (error) { checks.push(name); console.error('FAIL:', name, error.message.split("\n\n")[0]); }
}
const state = {active: true, lastStat: null, cpuSamplingSeeded: false,
  netIface: '', lastNetRx: -1, lastNetMs: 0, rxRate: 0, txRate: 0};
let stat = '', net = '';
const ctx = context('SysState.qml', state, {
  statFile: {reload() {}, text: () => stat},
  netFile: {reload() {}, text: () => net},
  NetworkState: {iface: 'eth0'},
});
check('CPU excludes already-accounted guest time', () => {
  const sample = text => {
    stat = text;
    ctx.parseCpu(text);
  };
  sample('cpu 100 0 0 100 0 0 0 0 100 0\ncpu0 100 0 0 100 0 0 0 0 100 0\n');
  sample('cpu 150 0 0 150 0 0 0 0 150 0\ncpu0 150 0 0 150 0 0 0 0 150 0\n');
  assert.equal(state.cpuPercent, 50);
});
check('network interface changes clear old rates', () => {
  Object.assign(state, {netIface: 'old0', rxRate: 999, txRate: 888});
  net = 'header\nheader\neth0: 200 0 0 0 0 0 0 0 100 0 0 0 0 0 0 0\n';
  ctx.parseNet(net);
  assert.equal(state.netIface, 'eth0');
  assert.equal(state.rxRate, 0);
});
check('disappearing network interface clears stale readings', () => {
  net = 'header\nheader\nlo: 100 0 0 0 0 0 0 0 100 0 0 0 0 0 0 0\n';
  ctx.parseNet(net);
  assert.equal(state.netIface, '');
  assert.equal(state.rxRate, 0);
});
check('async proc reads are parsed when loading completes', () => {
  const source = fs.readFileSync(path.join(qs, 'SysState.qml'), 'utf8');
  assert.match(source, /onLoaded:\s*root\.parseCpu\(text\(\)\)/);
  assert.doesNotMatch(source, /reload\(\)\s*\n\s*const .*File\.text\(\)/);
});
check('late async samples cannot reseed a closed dashboard', () => {
  Object.assign(state, {active: false, lastStat: null, lastNetRx: -1});
  ctx.parseCpu(stat);
  ctx.parseNet(net);
  assert.equal(state.lastStat, null);
  assert.equal(state.lastNetRx, -1);
});
check('weather hour follows response timezone independently of host TZ', () => {
  const weather = {utcOffsetSeconds: -18000};
  const w = context('WeatherState.qml', weather);
  assert.equal(typeof w.hourAt, 'function');
  assert.equal(w.hourAt(Date.parse('2026-10-03T23:30:00Z')), '2026-10-03T18:00');
  weather.utcOffsetSeconds = 19800;
  assert.equal(w.hourAt(Date.parse('2026-10-03T23:30:00Z')), '2026-10-04T05:00');
  assert.equal(w.fmtTemp(null), '--°F');
  assert.equal(w.uvLabel(null), '--');
});
check('malformed weather preserves good data and reports an error', () => {
  const good = {temp: 66};
  const weather = {current: good, locationKey: 'Chicago', fetchLocationKey: 'Chicago'};
  const w = context('WeatherState.qml', weather);
  const current = {temperature_2m: 66, apparent_temperature: 65, relative_humidity_2m: 60,
    weather_code: 0, wind_speed_10m: 3, is_day: 1, uv_index: null};
  w.acceptForecast(JSON.stringify({current: {...current, temperature_2m: null}}));
  assert.equal(weather.current, good);
  assert.equal(weather.status, 'error');
  w.acceptForecast(JSON.stringify({current, hourly: {time: ['2026-10-03T18:00']}}));
  assert.equal(weather.current, good);
  assert.equal(weather.status, 'error');
  w.acceptForecast('');
  assert.equal(weather.status, 'error');
  w.acceptForecast(JSON.stringify({current, utc_offset_seconds: -18000,
    hourly: {time: ['2026-10-03T18:00', '2026-10-03T19:00'], temperature_2m: [null, 64],
      precipitation_probability: [null, null], weather_code: [0, 0]}}));
  assert.equal(weather.hourly.length, 1);
  assert.equal(weather.hourly[0].temp, 64);
  assert.equal(w.fmtPercent(weather.hourly[0].precipProb), '--');
  assert.equal(weather.utcOffsetSeconds, -18000);
  assert.equal(weather.status, 'ok');
  weather.locationKey = 'Denver';
  const previous = weather.current;
  w.acceptForecast(JSON.stringify({current: {...current, temperature_2m: 99}}));
  assert.equal(weather.current, previous);
});
check('invalid saved coordinates cannot change the location', () => {
  const w = context('WeatherState.qml', {});
  for (const latitude of [null, '', 91, NaN])
    assert.equal(w.applyLocation({latitude, longitude: 0}), false);
});
check('city search keeps populated places starting with the text, largest first', () => {
  const w = context('WeatherState.qml', {});
  const place = (name, population, feature_code = 'PPL', admin1 = 'X') =>
    ({name, population, feature_code, admin1, country_code: 'US', latitude: 1, longitude: 2, timezone: 'America/New_York'});
  const cities = w.parseCities(JSON.stringify({results: [
    place('Newark', 281944), place('Sacramento', 500000), place('New York', 8804190, 'PPLA', 'New York'),
    place('New York Peak', null, 'MT'), place('Newt', undefined, 'PPL', null)]}), 'New');
  assert.equal(cities.map(c => c.name).join('|'), 'New York|Newark|Newt');
  assert.equal(cities[0].place, 'New York, New York, US');
  assert.equal(cities[2].place, 'Newt, US');
  assert.equal(w.parseCities('not json', 'new').length, 0);
  assert.equal(w.parseCities('{}', 'new').length, 0);
});
check('a picked city is the default only after it is saved', () => {
  let saved = '';
  const weather = {latitude: 0, longitude: 0, timezone: 'America/Chicago', place: '', defaultKey: '', savingDefault: false,
    userChoice: false, get locationKey() { return this.latitude + ',' + this.longitude + ',' + this.timezone; }};
  const w = context('WeatherState.qml', weather, {defaultWriter: {setText: t => { saved = t; }},
    fetchProc: {running: true}});
  w.selectCity({latitude: 40.7, longitude: -74, timezone: 'America/New_York', place: 'New York, New York, US'});
  assert.equal(weather.userChoice, true);
  assert.equal(weather.defaultKey, '');
  w.saveDefault();
  assert.equal(weather.defaultKey, '');
  assert.equal(weather.savingDefault, true);
  w.finishDefaultSave(true);
  assert.equal(weather.defaultKey, weather.locationKey);
  assert.deepEqual(JSON.parse(saved), {latitude: 40.7, longitude: -74, timezone: 'America/New_York', place: 'New York, New York, US'});
  w.selectCity({latitude: 'bad', longitude: 0});
  assert.equal(weather.place, 'New York, New York, US');
});
check('failed default writes preserve the previous default and allow retry', () => {
  let writes = 0;
  const weather = {latitude: 1, longitude: 2, timezone: 'UTC', place: 'Test',
    locationKey: '1,2,UTC', defaultKey: 'old', userChoice: false, savingDefault: false};
  const w = context('WeatherState.qml', weather, {defaultWriter: {setText() { writes++; }}});
  w.saveDefault();
  w.saveDefault();
  assert.equal(writes, 1);
  assert.equal(weather.defaultKey, 'old');
  w.finishDefaultSave(false);
  assert.equal(weather.defaultKey, 'old');
  assert.equal(weather.userChoice, false);
  assert.ok(weather.defaultError);
  assert.equal(weather.savingDefault, false);
  w.saveDefault();
  assert.equal(writes, 2);
  assert.equal(weather.defaultError, '');
  // A city picked during the write must not become the saved default.
  weather.locationKey = '3,4,UTC';
  w.finishDefaultSave(true);
  assert.equal(weather.defaultKey, '1,2,UTC');
  assert.equal(weather.userChoice, true);
});
check('late saved-default loads preserve an explicit choice, and ignore malformed files', () => {
  const weather = {latitude: 10, longitude: 20, timezone: 'UTC', place: 'Picked',
    userChoice: true, defaultLoaded: false, savingDefault: false, defaultKey: ''};
  const w = context('WeatherState.qml', weather, {fetchProc: {running: true}});
  w.loadDefault('{"latitude":1,"longitude":2,"timezone":"UTC","place":"Saved"}');
  assert.equal(weather.place, 'Picked');
  assert.equal(weather.latitude, 10);
  assert.equal(weather.defaultKey, '1,2,UTC');
  weather.defaultLoaded = false;
  w.loadDefault('not json');
  assert.equal(weather.place, 'Picked');
  weather.defaultLoaded = false;
  w.loadDefault('{"latitude":91,"longitude":2}');
  assert.equal(weather.defaultKey, '1,2,UTC');
});
check('a valid boot default is applied once with automatic timezone fallback', () => {
  const weather = {userChoice: false, defaultLoaded: false, savingDefault: false, timezone: 'UTC'};
  const w = context('WeatherState.qml', weather, {fetchProc: {running: true}});
  w.loadDefault('{"latitude":1,"longitude":2,"place":"Saved"}');
  assert.equal(weather.userChoice, true);
  assert.equal(weather.place, 'Saved');
  assert.equal(weather.timezone, 'auto');
  assert.equal(weather.defaultKey, '1,2,auto');
  w.loadDefault('{"latitude":3,"longitude":4}');
  assert.equal(weather.latitude, 1);
});
check('query changes and clearing immediately invalidate suggestions and Enter', () => {
  const weather = {cityQuery: 'new', searchedQuery: 'new', resultsQuery: 'new',
    cityResults: [{name: 'New York'}], citySearchStatus: 'ok'};
  const proc = {running: true};
  const later = [];
  const w = context('WeatherState.qml', weather, {searchProc: proc, Qt: {callLater: fn => later.push(fn)}});
  assert.equal(w.canPickCity('new'), true);
  w.updateCityQuery('chi');
  assert.equal(w.canPickCity('chi'), false);
  assert.equal(weather.cityResults.length, 0);
  w.searchCities('chi');
  assert.equal(weather.searchedQuery, 'new');
  w.finishCitySearch(0, '{"results":[{"name":"New York"}]}');
  assert.equal(weather.cityResults.length, 0);
  proc.running = false;
  later.shift()();
  assert.equal(weather.searchedQuery, 'chi');
  assert.equal(proc.command[proc.command.indexOf('--data-urlencode') + 1], 'name=chi');
  proc.running = false;
  w.finishCitySearch(0, JSON.stringify({results: [{name: 'Chicago', feature_code: 'PPL', latitude: 41, longitude: -87}]}));
  assert.equal(w.canPickCity('chi'), true);
  assert.equal(weather.cityResults[0].timezone, 'auto');
  w.updateCityQuery('');
  assert.equal(w.canPickCity(''), false);
  assert.equal(weather.cityResults.length, 0);
});
check('city search handles failed, malformed, empty and invalid-coordinate responses', () => {
  const weather = {cityQuery: 'test', searchedQuery: 'test'};
  const w = context('WeatherState.qml', weather);
  for (const [code, text] of [[22, '{}'], [0, 'invalid'], [0, '{"error":true}']]) {
    w.finishCitySearch(code, text);
    assert.equal(weather.citySearchStatus, 'error');
    assert.equal(w.canPickCity('test'), false);
  }
  w.finishCitySearch(0, '{}');
  assert.equal(weather.citySearchStatus, 'ok');
  assert.equal(weather.cityResults.length, 0);
  const invalid = [null, 91, -91, '1'].map(latitude =>
    ({name: 'Test', feature_code: 'PPL', latitude, longitude: 1}));
  assert.equal(w.parseCities(JSON.stringify({results: invalid}), 'test').length, 0);
  const valid = Array.from({length: 12}, (_, i) =>
    ({name: 'Test ' + i, feature_code: 'PPL', latitude: 1, longitude: 2, population: i}));
  const cities = w.parseCities(JSON.stringify({results: valid}), 'test');
  assert.equal(cities.length, 8);
  assert.equal(cities[0].name, 'Test 11');
});
check('media position ticks only while the media panel is open', () => {
  const source = fs.readFileSync(path.join(qs, 'MediaState.qml'), 'utf8');
  const expression = source.match(/readonly property bool timelineShown:([\s\S]*?)\n\n/)[1];
  for (const panelVisible of [true, false])
    assert.equal(vm.runInNewContext(expression, {root: {panelVisible}}), panelVisible);
});
check('dashboard toggles per screen', () => {
  const state = {panelVisible: false, panelScreen: ''};
  const d = context('DashboardState.qml', state);
  d.togglePanel('DP-1');
  assert.equal(state.panelVisible, true);
  d.togglePanel('DP-2');
  assert.equal(state.panelVisible, true);
  assert.equal(state.panelScreen, 'DP-2');
  d.togglePanel('DP-2');
  assert.equal(state.panelVisible, false);
  d.togglePanel('');
  assert.equal(state.panelVisible, false);
});
const logic = require(path.join(qs, 'dashboard/DashboardLogic.js'));
check('calendar ISO weeks stay correct at year boundaries', () => {
  assert.equal(logic.isoWeek(new Date(2021, 0, 1)), 53);
  assert.equal(logic.isoWeek(new Date(2021, 0, 4)), 1);
});
check('a month fills six Sunday-first weeks and hides other months', () => {
  const february = logic.monthCells(2024, 1);
  assert.equal(february.length, 42);
  assert.equal(february.indexOf(null), 0);
  assert.equal(february[3], null);
  assert.equal(february[4].getDate(), 1);
  assert.equal(february.filter(Boolean).length, 29);
  // Stepping past December lands in the next year.
  assert.equal(logic.monthCells(2026, 12).find(Boolean).getFullYear(), 2027);
});
check('forecast bars share one scale and skip days without temperatures', () => {
  const days = logic.dayRanges([
    {date: 'a', code: 0, tMin: 50, tMax: 70}, {date: 'b', code: 1, tMin: null, tMax: 80},
    {date: 'c', code: 2, tMin: 60, tMax: 90}, {date: 'd', code: 3, tMin: 0, tMax: 200}], 3);
  assert.deepEqual(days.map(d => [d.date, d.start, d.end]), [['a', 0, 0.5], ['c', 0.25, 1]]);
  assert.deepEqual(logic.dayRanges([], 6), []);
  assert.equal(logic.dayRanges([{date: 'a', code: 0, tMin: 50, tMax: 50}], 6)[0].end, 0);
});
check('hours are every third one, and missing numbers read as dashes', () => {
  assert.deepEqual(logic.hourSteps([0, 1, 2, 3, 4, 5, 6, 7, 8, 9], 3), [0, 3, 6]);
  assert.equal(logic.degrees(-0.4), '0°');
  assert.equal(logic.degrees(null), '--°');
  assert.deepEqual([0, 1, 19].map(logic.countdown), ['today', 'tomorrow', 'in 19 days']);
});
if (checks.length) process.exitCode = 1;
