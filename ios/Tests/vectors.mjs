// Runs the web app's real meter, tariff and GPS code over made-up journeys and prints the results as JSON.
// main.swift replays the same input through the Swift port and compares.   node Tests/vectors.mjs > vectors.json
import { Meter } from '../../assets/js/meter.js';
import { pickTariff, bankHolidays, estimateFare, describeTariff } from '../../assets/js/tariff.js';
import { encodePolyline, decodePolyline, dur, poundsToPence, compass } from '../../assets/js/util.js';
import { Gps } from '../../assets/js/gps.js';

globalThis.localStorage = { getItem: () => null, setItem() {}, removeItem() {} };

let seed = 42;
const rnd = () => { seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648; };
const int = (a, b) => a + Math.floor(rnd() * (b - a + 1));

const all = [0, 1, 2, 3, 4, 5, 6];
const tariff = (id, initial_pence, inc_m, inc_s, min_fare_pence, rules, priority) => ({
  id, name: 'Tariff ' + id, code: String(id), initial_pence, initial_m: 402, inc_pence: 20, inc_m, inc_s, min_fare_pence, rules, priority, is_default: id === 1,
});
const tariffs = [ // as seeded by install.php, plus a minimum fare and a distance-only tariff
  tariff(1, 300, 161, 36, 0, [], 0),
  tariff(2, 400, 121, 27, 450, [{ days: all, from: '22:00', to: '06:00' }, { days: [0], from: '06:00', to: '22:00' }], 10),
  tariff(3, 500, 80, 18, 0, [
    { holiday: true, from: '00:00', to: '24:00' }, { date: '12-24', from: '20:00', to: '24:00' },
    { date: '12-25', from: '00:00', to: '24:00' }, { date: '12-31', from: '20:00', to: '24:00' }], 20),
  tariff(4, 250, 200, 0, 0, [{ days: [3], from: '12:00', to: '12:00' }], 5),
];

const meters = Array.from({ length: 40 }, (_, n) => {
  const m = new Meter();
  let now = 1750000000000, speed = 0;
  m.hire(tariffs[n % 4], { now });
  const ops = [], out = [];
  for (let i = 0; i < 900; i++) {
    const r = rnd();
    let op = 'tick', v = 0;
    now += r < 0.004 ? int(9000, 120000) : int(900, 1100);
    if (r > 0.99) speed = int(0, 30);
    if (r >= 0.02) { op = 'move'; v = speed * (0.8 + rnd() * 0.4); }
    else if (r > 0.016) { op = 'gap'; v = int(0, 900); }
    else if (r > 0.014) { op = 'tariff'; v = int(0, 3); }
    else if (r > 0.011) op = 'pause';
    else if (r > 0.006) op = 'resume';
    if (op === 'move') { m.addDistance(v); m.tick(now); }
    if (op === 'tick') m.tick(now);
    if (op === 'gap') m.addGap(v);
    if (op === 'tariff') m.setTariff(tariffs[v], true, now);
    if (op === 'pause') m.pause(now);
    if (op === 'resume') m.resume(now);
    ops.push({ op, v, now });
    out.push([m.s.fare, m.s.distance, m.s.duration, m.s.waiting, m.total()]);
  }
  m.stop(null, now += 700);
  out.push([m.s.fare, m.s.distance, m.s.duration, m.s.waiting, m.total()]);
  return { tariff: n % 4, end: now, ops, out };
});

const regions = ['england-and-wales', 'scotland', 'northern-ireland'];
const extra = ['2026-06-15'];
const from = Date.UTC(2026, 0, 1), step = 37 * 60000, count = 30000; // ~2 years, covers both clock changes
const picks = regions.map(region => ({
  region, picks: Array.from({ length: count }, (_, i) => pickTariff(tariffs, from + i * step, { region, extra }).id).join(''),
  holidays: Array.from({ length: 20 }, (_, i) => [...bankHolidays(2020 + i, region)].sort()),
}));

const tracks = Array.from({ length: 20 }, () => {
  const g = new Gps();
  let lat = 53.79, lng = -1.54, ts = 1750000000000, v = 10, ev = null;
  g.addEventListener('move', e => { ev = ['move', e.detail.d]; });
  g.addEventListener('gap', e => { ev = ['gap', e.detail.d]; });
  const fixes = [], out = [];
  for (let i = 0; i < 500; i++) {
    const dt = rnd() < 0.01 ? int(16, 90) : 1;
    if (rnd() < 0.05) v = int(0, 25);
    ts += dt * 1000;
    lat += (v * dt) / 111320 + (rnd() - 0.5) * 2e-5;
    lng += (rnd() - 0.5) * 2e-5;
    const f = { lat: lat + (rnd() < 0.005 ? 0.02 : 0), lng, acc: rnd() < 0.03 ? 80 : 4 + rnd() * 20, speed: rnd() < 0.1 ? null : v, heading: null, alt: null, ts };
    ev = ['none', 0];
    fixes.push({ lat: f.lat, lng: f.lng, acc: f.acc, speed: f.speed, ts });
    g.handle(f);
    out.push([...ev, g.speed]);
  }
  return { fixes, out: out.map(([kind, d, speed]) => ({ kind, d, speed })) };
});

const estimates = Array.from({ length: 2000 }, (_, i) => {
  const d = int(0, 40000), s = int(0, 5000);
  return [i % 4, d, s, estimateFare(tariffs[i % 4], d, s)];
});
const lines = Array.from({ length: 50 }, () => {
  const text = encodePolyline(Array.from({ length: int(1, 60) }, () => [rnd() * 120 - 60, rnd() * 300 - 150]));
  return { text, points: decodePolyline(text) };
});
const texts = {
  summary: tariffs.flatMap(t => [describeTariff(t, 'mi'), describeTariff(t, 'km')]),
  dur: [0, 5, 59, 90, 600, 3599, 3600, 5430, 90000].map(s => [String(s), dur(s)]),
  pence: ['', 'abc', '3', '3.5', '£1,250.55', ' 0.29 ', '-2', '1.005'].map(s => [s, String(poundsToPence(s))]),
  compass: Array.from({ length: 73 }, (_, i) => [String(i * 5), compass(i * 5)]),
};

console.log(JSON.stringify({ tariffs, meters, from, step, extra, picks, tracks, estimates, lines, texts }));
