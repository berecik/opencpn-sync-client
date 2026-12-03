// Runs the page's script under Node with a stand-in for the browser and
// checks what it makes of the gateway's messages.   node test/page.test.js
'use strict';
const fs = require('fs'), path = require('path'), assert = require('assert');
const html = fs.readFileSync(path.join(__dirname, '..', 'web', 'index.html'), 'utf8');
const script = html.split('<script>')[1].split('</script>')[0].replace("'use strict';", '');

const element = () => ({
  textContent: '', className: '', checked: true, clientWidth: 1000, clientHeight: 700, width: 0, height: 0,
  replaceChildren() {}, addEventListener() {}, setPointerCapture() {},
  getContext: () => new Proxy({}, { get: (t, k) => (k in t ? t[k] : () => {}), set: (t, k, v) => { t[k] = v; return true; } }),
});
const elements = {};
const sent = [];
const images = [];
const browser = {
  document: { getElementById: id => elements[id] || (elements[id] = element()), documentElement: {}, createElement: element },
  getComputedStyle: () => ({ getPropertyValue: () => '#000' }),
  location: { search: '?token=secret', protocol: 'http:', host: 'boat:27690' },
  devicePixelRatio: 1, addEventListener() {}, Image: function () { images.push(this); },
  WebSocket: function (url) { this.url = url; this.readyState = 1; this.send = m => sent.push(JSON.parse(m)); },
  setTimeout, setInterval: () => 0,
};
const page = new Function(...Object.keys(browser), script +
  ';return { handlers, moved, ppmOfZoom, zoomOfPpm, state: () => ({ view, ship, targets, objects, charts, control, socket, picture }) };')(...Object.values(browser));
const { handlers, state } = page;

handlers.hello({ name: 'GW', control: true, charts: [] });
assert.strictEqual(state().socket.url, 'ws://boat:27690/ws?token=secret');
assert.strictEqual(elements.state.textContent, 'connected, in control');

// Position, speed and course from RMC; position from PGN 129025.
handlers.nmea0183({ s: '$GPRMC,120000,A,5430.000,N,01836.000,E,5.0,90.0,301126,,*1A' });
assert.deepStrictEqual([state().ship.lat, state().ship.lon, state().ship.sog, state().ship.cog], [54.5, 18.6, 5, 90]);
assert.strictEqual(elements.ship.textContent, '54° 30.000′ N  18° 36.000′ E  ·  5.0 kn  090°');
handlers.nmea0183({ s: '$GPRMC,120000,V,0000.000,N,00000.000,E,,,301126,,*00' });
assert.strictEqual(state().ship.lat, 54.5, 'a void fix changes nothing');
const le = v => Buffer.from(Int32Array.of(v).buffer).toString('hex');
handlers.nmea2000({ pgn: 129025, data: le(-335000000) + le(1512500000) });
assert.deepStrictEqual([state().ship.lat, state().ship.lon], [-33.5, 151.25]);

// AIS: a class A position report, then its name in a two-part message.
handlers.nmea0183({ s: '!AIVDM,1,1,,A,13pr;fh01aQEm:PO=cT5AT>t0000,0*4F' });
const target = state().targets.get(261000123);
assert.deepStrictEqual([target.lat, target.lon, target.cog], [54.55, 18.75, 135]);
handlers.nmea0183({ s: '!AIVDO,1,1,,A,13pr;fh01aQEm:PO=cT5AT>t0000,0*4D' });
assert.strictEqual(state().targets.size, 1, 'own transmissions are not targets');

// A node with a dense screen counts two pixels per point: the same view is
// one zoom level further out here.
handlers.chart({ seq: 9, lat: 0, lon: 0, ppm: 0.004, width: 10, height: 10, density: 2 });
handlers.view({ lat: 1, lon: 2, ppm: page.ppmOfZoom(7) });
assert.ok(Math.abs(state().view.zoom - 8) < 1e-9);
handlers.chart({ seq: 10, lat: 0, lon: 0, ppm: 0.004, width: 10, height: 10, density: 1 });

// The shared view, both ways.
handlers.view({ lat: 10, lon: 20, ppm: page.ppmOfZoom(7) });
assert.deepStrictEqual(state().view, { lat: 10, lon: 20, zoom: 7 });
assert.ok(Math.abs(page.zoomOfPpm(page.ppmOfZoom(11.5)) - 11.5) < 1e-9);
state().view.lat = 11;
page.moved();

handlers.object({ kind: 'w', guid: 'a', body: { lat: 1, lon: 2, n: 'A' } });
handlers.object({ guid: 'a', deleted: true });
assert.strictEqual(state().objects.size, 0);
// The node's chart picture: fetched with the token, shown once it is there,
// and an older one arriving late does not replace a newer one.
handlers.chart({ seq: 2, lat: 54.5, lon: 18.6, ppm: 0.004, width: 1200, height: 800, rot: 0 });
handlers.chart({ seq: 1, lat: 1, lon: 1, ppm: 0.004, width: 1200, height: 800, rot: 0 });
const [second, first] = images.slice(-2);
assert.strictEqual(second.src, 'chart.jpg?seq=2&token=secret');
assert.strictEqual(state().picture, null, 'nothing shown before the picture has loaded');
second.onload();
first.onload();
assert.deepStrictEqual([state().picture.seq, state().picture.lat], [2, 54.5]);

handlers.charts({ charts: [{ name: 'c', minzoom: 3, maxzoom: 9 }] });
assert.strictEqual(state().charts.length, 1);

setTimeout(() => {
  assert.deepStrictEqual(sent, [{ t: 'view', lat: 11, lon: 20, ppm: page.ppmOfZoom(7), rot: 0 }]);
  // Sent to a node with a dense screen, the scale counts its pixels again.
  handlers.chart({ seq: 11, lat: 0, lon: 0, ppm: 0.004, width: 10, height: 10, density: 2 });
  sent.length = 0;
  page.moved();
  setTimeout(() => {
    assert.ok(Math.abs(sent[0].ppm - page.ppmOfZoom(state().view.zoom) / 2) < 1e-12);
    console.log('ok');
  }, 200);
  handlers.view({ lat: 0, lon: 0, ppm: 1 });
  assert.strictEqual(state().view.lat, 11, 'the echo of its own move is ignored');
}, 200);
