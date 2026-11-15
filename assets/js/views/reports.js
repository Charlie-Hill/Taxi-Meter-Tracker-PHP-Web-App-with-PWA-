// Earnings reports: KPI tiles, daily takings, hourly pattern, payment & driver breakdowns.
import { h, icon, money, dist, dur, clear, empty, dayKey, dateLong, toast, busy, fill } from '../util.js';
import { get, blob } from '../api.js';
import { ctx, isAdmin } from '../ctx.js';

let root, body, rangeSel, fromIn, toIn, driverSel, custom;

function range() {
  const today = dayKey(Date.now());
  const k = ms => dayKey(ms);
  switch (rangeSel.value) {
    case 'today': return [today, today];
    case 'yesterday': { const y = k(Date.now() - 86400000); return [y, y]; }
    case 'week': { const d = new Date(); const back = (d.getDay() + 6) % 7; return [k(Date.now() - back * 86400000), today]; }
    case 'lastweek': { const d = new Date(); const back = (d.getDay() + 6) % 7 + 7; return [k(Date.now() - back * 86400000), k(Date.now() - (back - 6) * 86400000)]; }
    case 'month': return [today.slice(0, 8) + '01', today];
    case 'year': return [today.slice(0, 5) + '01-01', today];
    default: return [fromIn.value || today, toIn.value || today];
  }
}

function mount(el) {
  root = el;
  rangeSel = h('select', { 'aria-label': 'Period', onchange: () => { custom.hidden = rangeSel.value !== 'custom'; load(); } },
    [['today', 'Today'], ['yesterday', 'Yesterday'], ['week', 'This week'], ['lastweek', 'Last week'], ['month', 'This month'], ['year', 'This year'], ['custom', 'Custom…']].map(([v, l]) => h('option', { value: v }, l)));
  rangeSel.value = 'week';
  const t = dayKey(Date.now());
  fromIn = h('input', { type: 'date', value: t, onchange: load });
  toIn = h('input', { type: 'date', value: t, onchange: load });
  custom = h('div.row.custom-range', { hidden: true }, fromIn, h('span', 'to'), toIn);
  driverSel = h('select', { hidden: !isAdmin(), 'aria-label': 'Driver', onchange: load }, h('option', { value: '' }, 'All drivers'));
  if (isAdmin()) get('user.list').then(r => r.items.forEach(u => driverSel.append(h('option', { value: u.id }, u.name)))).catch(() => {});
  body = h('div.report-body');
  root.append(h('div.page',
    h('header.topbar', h('a.icon-btn.mobile-only', { href: '#/more', 'aria-label': 'Back' }, icon('back')), h('h1', 'Reports'),
      h('div.topbar-actions', h('button.btn.sm', { type: 'button', onclick: exportCsv }, icon('download', 16), h('span', 'CSV')))),
    h('div.filters', h('div.row', rangeSel, driverSel), custom),
    body));
}

async function exportCsv(e) {
  const btn = e.currentTarget;
  busy(btn, true);
  try {
    const [from, to] = range();
    const b = await blob('trip.csv', { from, to, driver_id: driverSel.value });
    const url = URL.createObjectURL(b);
    const a = h('a', { href: url, download: `trips-${from}-to-${to}.csv` });
    document.body.append(a); a.click(); a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 20000);
  } catch (ex) { toast(ex.message, 'error'); }
  busy(btn, false);
}

const tile = (label, value, sub) => h('div.tile', h('small', label), h('b', value), sub ? h('span', sub) : null);

/**
 * Single-series vertical bar chart with per-bar hover/tap tooltip.
 * items: [{label, value, tip}]
 */
function barChart(title, items, { fmt = money, height = 160, every = 1 } = {}) {
  const max = Math.max(1, ...items.map(i => i.value));
  const tipEl = h('div.chart-tip', { hidden: true });
  const plot = h('div.bars', { style: { height: height + 'px' } });
  items.forEach((it, idx) => {
    const pct = (it.value / max) * 100;
    const col = h('div.bar-col', {
      tabindex: 0,
      'aria-label': `${it.label}: ${fmt(it.value)}`,
      onpointerenter: () => showTip(), onfocus: () => showTip(), onclick: () => showTip(),
      onpointerleave: () => { tipEl.hidden = true; }, onblur: () => { tipEl.hidden = true; },
    }, h('div.bar', { style: { height: it.value ? `max(${pct}%, 3px)` : '0' } }));
    function showTip() {
      tipEl.hidden = false;
      tipEl.replaceChildren(h('b', fmt(it.value)), h('span', it.tip || it.label));
      const r = col.getBoundingClientRect(), pr = plot.getBoundingClientRect();
      tipEl.style.left = Math.min(Math.max(0, r.left - pr.left + r.width / 2), pr.width) + 'px';
    }
    plot.append(col);
  });
  const axis = h('div.bar-axis', items.map((it, i) => h('span', i % every === 0 ? it.label : '')));
  return h('section.card.chart',
    h('header.chart-head', h('h3', title), h('small', 'Peak ' + fmt(max))),
    h('div.chart-plot', h('div.gridline', { style: { bottom: '100%' } }), h('div.gridline', { style: { bottom: '50%' } }), plot, tipEl),
    axis);
}

/** Horizontal magnitude bars with direct labels (identity is the text, not colour). */
function hbars(title, rows) {
  const max = Math.max(1, ...rows.map(r => r.value));
  return h('section.card.hchart', h('h3', title),
    rows.map(r => h('div.hrow',
      h('div.hlabel', h('span', r.label), h('b', money(r.value)), h('small', r.sub || '')),
      h('div.htrack', h('div.hbar', { style: { width: `${Math.max(1, (r.value / max) * 100)}%` } })))));
}

let seq = 0;
async function load() {
  const my = ++seq;
  const [from, to] = range();
  fill(body, h('div.tiles', [1, 2, 3, 4].map(() => h('div.tile.skeleton'))));
  let r;
  try { r = await get('report.summary', { from, to, driver_id: driverSel.value }); }
  catch (e) { fill(body, empty(e.message, 'wifiOff')); return; }
  if (my !== seq) return;
  const T = r.totals;
  clear(body);
  body.append(h('p.muted.period', from === to ? dateLong(from + 'T12:00:00Z') : `${dateLong(from + 'T12:00:00Z')} – ${dateLong(to + 'T12:00:00Z')}`));
  const hours = T.duration / 3600;
  body.append(h('div.tiles',
    tile('Takings', money(T.total), T.trips ? `${T.trips} trip${T.trips > 1 ? 's' : ''}` : 'No trips'),
    tile('Average fare', T.trips ? money(Math.round(T.total / T.trips)) : '—', T.tips ? `incl. ${money(T.tips)} tips` : null),
    tile('Distance on hire', dist(T.distance, 1), T.trips ? `${dist(T.distance / T.trips, 1)} per trip` : null),
    tile('Time on hire', dur(T.duration), hours > 0.05 ? `${money(Math.round(T.total / hours))} per hour` : null),
    tile('Meter fares', money(T.fare), `Extras ${money(T.extras)}`),
    tile('Waiting time', dur(T.waiting), T.discounts ? `Discounts ${money(T.discounts)}` : null)));
  if (!T.trips) { body.append(empty('No completed trips in this period.', 'reports')); return; }

  // Daily takings (fill missing days so gaps are visible).
  if (r.daily.length > 1 || from !== to) {
    const map = Object.fromEntries(r.daily.map(d => [d.date, d]));
    const days = [];
    for (let t = Date.parse(from + 'T12:00:00Z'), end = Date.parse(to + 'T12:00:00Z'); t <= end && days.length < 400; t += 86400000) {
      const k = new Date(t).toISOString().slice(0, 10);
      const d = map[k];
      days.push({ label: days.length < 8 || +k.slice(8) === 1 || (k.slice(8) % 7 === 1) ? (days.length <= 7 ? new Date(t).toLocaleDateString('en-GB', { weekday: 'short', timeZone: 'UTC' }) : k.slice(8)) : '', value: d ? d.total : 0, tip: `${dateLong(k + 'T12:00:00Z')} · ${d ? d.trips : 0} trips` });
    }
    if (days.length > 8) days.forEach((d, i) => { d.label = i % 7 === 0 ? new Date(Date.parse(from + 'T12:00:00Z') + i * 86400000).toLocaleDateString('en-GB', { day: 'numeric', month: 'short', timeZone: 'UTC' }) : ''; });
    body.append(barChart('Takings by day', days));
  }
  body.append(barChart('Takings by hour of day', r.hourly.map((v, i) => ({ label: i % 3 === 0 ? String(i).padStart(2, '0') : '', value: v, tip: `${String(i).padStart(2, '0')}:00–${String(i).padStart(2, '0')}:59` })), { height: 120 }));

  const names = { cash: 'Cash', card: 'Card', account: 'Account', app: 'In-app', other: 'Other', unpaid: 'Unpaid' };
  body.append(hbars('By payment method', r.by_payment.map(p => ({ label: names[p.method] || p.method, value: p.total, sub: `${p.trips} trips` }))));
  if (r.by_driver.length) body.append(hbars('By driver', r.by_driver.map(d => ({ label: d.name, value: d.total, sub: `${d.trips} trips · ${dist(d.distance, 0)}` }))));

  // Table view of the same numbers (accessible + printable).
  if (r.daily.length) {
    body.append(h('section.card', h('h3', 'Daily breakdown'), h('div.table-wrap', h('table.data',
      h('thead', h('tr', h('th', 'Date'), h('th.num', 'Trips'), h('th.num', 'Distance'), h('th.num', 'Takings'))),
      h('tbody', r.daily.map(d => h('tr', h('td', dateLong(d.date + 'T12:00:00Z')), h('td.num', d.trips), h('td.num', dist(d.distance, 1)), h('td.num', money(d.total))))),
      h('tfoot', h('tr', h('th', 'Total'), h('th.num', T.trips), h('th.num', dist(T.distance, 1)), h('th.num', money(T.total))))))));
  }
}

function show() { load(); }

export default { mount, show };
