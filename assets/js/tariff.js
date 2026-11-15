// UK tariff selection + fare estimation. Mirrors api/lib/tariff.php.
import { TZ } from './util.js';

const partsFmt = new Intl.DateTimeFormat('en-GB', {
  timeZone: TZ, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23', weekday: 'short',
});
const DOW = { Sun: 0, Mon: 1, Tue: 2, Wed: 3, Thu: 4, Fri: 5, Sat: 6 };

/** Wall-clock parts in Europe/London. */
export function londonParts(ms) {
  const p = {};
  for (const x of partsFmt.formatToParts(new Date(ms))) p[x.type] = x.value;
  return { y: +p.year, m: +p.month, d: +p.day, hh: +p.hour, mm: +p.minute, dow: DOW[p.weekday] };
}

const pad = n => String(n).padStart(2, '0');
const ymd = (y, m, d) => `${y}-${pad(m)}-${pad(d)}`;
function dayInfo(y, m, d) {
  const t = new Date(Date.UTC(y, m - 1, d, 12));
  return { y: t.getUTCFullYear(), m: t.getUTCMonth() + 1, d: t.getUTCDate(), dow: t.getUTCDay() };
}

function easter(y) {
  const a = y % 19, b = Math.floor(y / 100), c = y % 100, d = Math.floor(b / 4), e = b % 4;
  const f = Math.floor((b + 8) / 25), g = Math.floor((b - f + 1) / 3), hh = (19 * a + b - d - g + 15) % 30;
  const i = Math.floor(c / 4), k = c % 4, l = (32 + 2 * e + 2 * i - hh - k) % 7, m = Math.floor((a + 11 * hh + 22 * l) / 451);
  const month = Math.floor((hh + l - 7 * m + 114) / 31), day = ((hh + l - 7 * m + 114) % 31) + 1;
  return Date.UTC(y, month - 1, day, 12);
}
function nthWeekday(y, m, dow, n) {
  if (n > 0) {
    const first = new Date(Date.UTC(y, m - 1, 1, 12));
    return Date.UTC(y, m - 1, 1 + ((dow - first.getUTCDay() + 7) % 7) + 7 * (n - 1), 12);
  }
  const last = new Date(Date.UTC(y, m, 0, 12));
  return Date.UTC(y, m - 1, last.getUTCDate() - ((last.getUTCDay() - dow + 7) % 7), 12);
}
const iso = t => new Date(t).toISOString().slice(0, 10);

const hCache = {};
export function bankHolidays(y, region = 'england-and-wales') {
  const key = y + region;
  if (hCache[key]) return hCache[key];
  const set = new Set();
  const addSub = (m, d) => {
    let t = Date.UTC(y, m - 1, d, 12);
    while ([0, 6].includes(new Date(t).getUTCDay()) || set.has(iso(t))) t += 86400000;
    set.add(iso(t));
  };
  const e = easter(y);
  addSub(1, 1);
  if (region === 'scotland') addSub(1, 2);
  if (region === 'northern-ireland') addSub(3, 17);
  set.add(iso(e - 2 * 86400000));
  if (region !== 'scotland') set.add(iso(e + 86400000));
  set.add(iso(nthWeekday(y, 5, 1, 1)));
  set.add(iso(nthWeekday(y, 5, 1, -1)));
  if (region === 'northern-ireland') addSub(7, 12);
  set.add(iso(region === 'scotland' ? nthWeekday(y, 8, 1, 1) : nthWeekday(y, 8, 1, -1)));
  if (region === 'scotland') addSub(11, 30);
  addSub(12, 25);
  addSub(12, 26);
  return (hCache[key] = set);
}

function isHoliday(day, ctx) {
  const k = ymd(day.y, day.m, day.d);
  if (bankHolidays(day.y, ctx.region).has(k)) return true;
  return (ctx.extra || []).includes(k);
}

const hm = s => { const m = /^(\d{1,2}):(\d{2})$/.exec(s || ''); return m ? Math.min(1440, +m[1] * 60 + +m[2]) : 0; };

function dayMatches(rule, day, ctx) {
  if (rule.holiday) return isHoliday(day, ctx);
  if (rule.date) return `${pad(day.m)}-${pad(day.d)}` === rule.date;
  return Array.isArray(rule.days) && rule.days.map(Number).includes(day.dow);
}

export function ruleMatches(rule, ms, ctx) {
  const p = londonParts(ms);
  const t = p.hh * 60 + p.mm;
  const from = hm(rule.from || '00:00'), to = hm(rule.to || '24:00');
  const today = { y: p.y, m: p.m, d: p.d, dow: p.dow };
  if (from < to) return t >= from && t < to && dayMatches(rule, today, ctx);
  if (from === to) return dayMatches(rule, today, ctx);
  if (t >= from && dayMatches(rule, today, ctx)) return true;
  if (t < to) return dayMatches(rule, dayInfo(p.y, p.m, p.d - 1), ctx);
  return false;
}

/** ctx = {region, extra: ['YYYY-MM-DD', ...]} */
export function pickTariff(tariffs, ms = Date.now(), ctx = {}) {
  if (!tariffs || !tariffs.length) return null;
  const sorted = [...tariffs].sort((a, b) => b.priority - a.priority);
  for (const t of sorted) for (const r of t.rules || []) if (ruleMatches(r, ms, ctx)) return t;
  return tariffs.find(t => t.is_default) || tariffs[0];
}

export function tariffCtx(settings) {
  return {
    region: settings.bank_holiday_region || 'england-and-wales',
    extra: String(settings.extra_holidays || '').split(/[\s,]+/).filter(Boolean),
  };
}

/** Steady-travel fare estimate in pence (same model as the server). */
export function estimateFare(t, distM, durS) {
  const incM = Math.max(1, t.inc_m);
  const cross = t.inc_s > 0 ? incM / t.inc_s : 0;
  const adv = distM + cross * durS * 0.15;
  let fare = t.initial_pence;
  const over = adv - t.initial_m;
  if (over > 0) fare += Math.ceil(over / incM) * t.inc_pence;
  return Math.max(fare, t.min_fare_pence || 0);
}

/** Human summary e.g. "£3.00 first 0.25 mi, then 20p per 0.10 mi or 36s" */
export function describeTariff(t, unit = 'mi') {
  const d = m => unit === 'km' ? (m / 1000).toFixed(2) + ' km' : (m / 1609.344).toFixed(2) + ' mi';
  const p = v => v < 100 ? v + 'p' : '£' + (v / 100).toFixed(2);
  return `${p(t.initial_pence)} first ${d(t.initial_m)}, then ${p(t.inc_pence)} per ${d(t.inc_m)}` + (t.inc_s ? ` or ${t.inc_s}s waiting` : '');
}
