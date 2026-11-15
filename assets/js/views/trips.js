// Trip history + trip detail with route map and receipt actions.
/* global L */
import { h, icon, money, dist, clock, timeOnly, relDay, dayKey, dateLong, toast, sheet, confirmDialog, clear, empty, debounce, busy, toLocalInput, field, fill } from '../util.js';
import { get, post, blob } from '../api.js';
import { ctx, isAdmin } from '../ctx.js';
import { createMap, routeLine, pinIcon, fit, track } from '../map.js';
import { receiptButtons } from './receipt.js';

let root, listEl, detailEl, summaryEl, searchIn, rangeSel, fromIn, toIn, driverSel;
let detailMap = null;
const pad = n => String(n).padStart(2, '0');
const today = () => dayKey(Date.now());

function presetRange(p) {
  const now = new Date();
  const k = d => dayKey(d.getTime());
  if (p === 'today') return [today(), today()];
  if (p === 'yesterday') { const y = k(new Date(Date.now() - 86400000)); return [y, y]; }
  if (p === 'week') { const d = new Date(now); const dow = (d.getDay() + 6) % 7; d.setDate(d.getDate() - dow); return [k(d), today()]; }
  if (p === 'month') { const t = today(); return [t.slice(0, 8) + '01', t]; }
  if (p === 'last30') return [k(new Date(Date.now() - 29 * 86400000)), today()];
  return [fromIn.value || today(), toIn.value || today()];
}

function mount(el) {
  root = el;
  searchIn = h('input', { type: 'search', placeholder: 'Search address, passenger, receipt no.', oninput: debounce(load, 350) });
  rangeSel = h('select', { onchange: () => { custom.hidden = rangeSel.value !== 'custom'; load(); } },
    [['today', 'Today'], ['yesterday', 'Yesterday'], ['week', 'This week'], ['month', 'This month'], ['last30', 'Last 30 days'], ['custom', 'Custom…']].map(([v, l]) => h('option', { value: v }, l)));
  rangeSel.value = 'week';
  fromIn = h('input', { type: 'date', value: today(), onchange: load });
  toIn = h('input', { type: 'date', value: today(), onchange: load });
  const custom = h('div.row.custom-range', { hidden: true }, fromIn, h('span', 'to'), toIn);
  driverSel = h('select', { hidden: true, onchange: load }, h('option', { value: '' }, 'All drivers'));
  summaryEl = h('div.list-summary');
  listEl = h('div.trip-list');
  detailEl = h('div.trip-detail', { hidden: true });
  root.append(
    h('div.page', { 'data-pane': 'list' },
      h('header.topbar', h('h1', 'Trips'), h('div.topbar-actions',
        h('button.btn.sm', { type: 'button', onclick: exportCsv }, icon('download', 16), h('span', 'CSV')))),
      h('div.filters', h('label.search', icon('search', 18), searchIn), h('div.row', rangeSel, driverSel), custom),
      summaryEl, listEl),
    detailEl);
  if (isAdmin()) {
    driverSel.hidden = false;
    get('user.list').then(r => r.items.forEach(u => driverSel.append(h('option', { value: u.id }, u.name)))).catch(() => {});
  }
  ctx.bus.addEventListener('trip-finished', () => setTimeout(() => { if (ctx.view === 'trips') load(); }, 1500));
}

function params() {
  const [from, to] = presetRange(rangeSel.value);
  return { from, to, q: searchIn.value.trim(), driver_id: driverSel.value || '' };
}

let loadSeq = 0;
async function load() {
  const seq = ++loadSeq;
  fill(listEl, h('div.skeleton'), h('div.skeleton'), h('div.skeleton'));
  try {
    const r = await get('trip.list', { ...params(), limit: 200 });
    if (seq !== loadSeq) return;
    fill(summaryEl, 
      h('div', h('small', 'Trips'), h('b', r.count)),
      h('div', h('small', 'Takings'), h('b', money(r.total_pence))),
      h('div', h('small', 'Distance'), h('b', dist(r.distance_m, 1))));
    clear(listEl);
    if (!r.items.length) { listEl.append(empty('No trips in this period.', 'trips')); return; }
    let day = null, group = null;
    const totals = {};
    r.items.forEach(t => { const k = dayKey(t.started_at); totals[k] = (totals[k] || 0) + t.total_pence; });
    for (const t of r.items) {
      const k = dayKey(t.started_at);
      if (k !== day) {
        day = k;
        listEl.append(h('div.group-head', h('span', relDay(t.started_at)), h('b', money(totals[k]))));
        group = h('div.card-list');
        listEl.append(group);
      }
      group.append(h('a.trip-row', { href: '#/trips/' + t.id },
        h('div.tr-time', h('b', timeOnly(t.started_at)), h('small', clock(t.duration_s))),
        h('div.tr-main',
          h('div.tr-addr', h('i.dot.g'), h('span', t.start_address || 'Unknown start')),
          h('div.tr-addr', h('i.dot.r'), h('span', t.end_address || 'Unknown end')),
          h('small.muted', [t.ref, dist(t.distance_m), payLabel(t.payment_method), isAdmin() ? t.driver_name : null].filter(Boolean).join(' · '))),
        h('div.tr-amt', money(t.total_pence))));
    }
    if (r.count > r.items.length) listEl.append(h('p.muted.center', `Showing the latest ${r.items.length} of ${r.count}. Narrow the dates to see more.`));
  } catch (e) {
    fill(listEl, empty(e.message, 'wifiOff', h('button.btn', { type: 'button', onclick: load }, 'Try again')));
  }
}

function payLabel(m) { return { cash: 'Cash', card: 'Card', account: 'Account', app: 'In-app', other: 'Other', unpaid: 'Unpaid' }[m] || m || ''; }

async function exportCsv(e) {
  const btn = e.currentTarget;
  busy(btn, true);
  try {
    const b = await blob('trip.csv', params());
    const url = URL.createObjectURL(b);
    const p = params();
    const a = h('a', { href: url, download: `trips-${p.from}-to-${p.to}.csv` });
    document.body.append(a); a.click(); a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 20000);
  } catch (ex) { toast(ex.message, 'error'); }
  busy(btn, false);
}

async function showDetail(id) {
  root.querySelector('[data-pane=list]').hidden = true;
  detailEl.hidden = false;
  fill(detailEl, h('header.topbar', h('a.icon-btn', { href: '#/trips', 'aria-label': 'Back' }, icon('back')), h('h1', 'Trip')), h('div.skeleton.tall'));
  let t;
  try { t = (await get('trip.get', { id })).trip; } catch (e) { fill(detailEl, empty(e.message, 'trips')); return; }
  const mapEl = h('div.detail-map');
  const kv = (k, v) => v ? h('div.kv', h('small', k), h('b', v)) : null;
  const fareRows = [
    ['Meter fare' + (t.tariff_log.length ? ` (${[...new Set(t.tariff_log.map(x => x.name))].join(', ')})` : ''), t.fare_pence],
    ...t.extras.map(e => [e.qty > 1 ? `${e.name} × ${e.qty}` : e.name, e.amount * e.qty]),
    t.min_fare_adj_pence ? ['Minimum fare adjustment', t.min_fare_adj_pence] : null,
    t.tip_pence ? ['Tip', t.tip_pence] : null,
    t.discount_pence ? ['Discount', -t.discount_pence] : null,
  ].filter(Boolean);
  fill(detailEl, 
    h('header.topbar', h('a.icon-btn', { href: '#/trips', 'aria-label': 'Back' }, icon('back')), h('h1', t.ref),
      h('div.topbar-actions',
        h('button.btn.sm', { type: 'button', onclick: () => edit(t) }, icon('edit', 16), h('span', 'Edit')),
        isAdmin() ? h('button.icon-btn', { type: 'button', 'aria-label': 'Delete trip', onclick: () => del(t) }, icon('trash')) : null)),
    h('div.detail-body',
      mapEl,
      h('div.detail-total', h('div', h('small', t.status === 'completed' ? payLabel(t.payment_method) : t.status.toUpperCase()), h('b', money(t.total_pence))),
        h('div.muted', dateLong(t.started_at), h('br'), `${timeOnly(t.started_at)} – ${timeOnly(t.ended_at)}`)),
      h('div.legs',
        h('div.leg', h('i.dot.g'), h('div', h('small', 'From · ' + timeOnly(t.started_at)), h('b', t.start_address || 'Unknown'))),
        h('div.leg', h('i.dot.r'), h('div', h('small', 'To · ' + timeOnly(t.ended_at)), h('b', t.end_address || 'Unknown')))),
      h('div.kv-grid', kv('Distance', dist(t.distance_m)), kv('Duration', clock(t.duration_s)), kv('Waiting', clock(t.waiting_s)),
        kv('Driver', t.driver_name), kv('Vehicle', t.vehicle_reg), kv('Passenger', t.passenger_name), kv('Email', t.passenger_email), kv('Phone', t.passenger_phone)),
      h('div.fare-table', fareRows.map(([k, v]) => h('div.pl', h('span', k), h('b', money(v)))), h('div.pl.total', h('span', 'Total'), h('b', money(t.total_pence)))),
      t.notes ? h('p.notes', t.notes) : null,
      t.status === 'completed' ? receiptButtons(t) : null,
      t.receipt_emailed_at ? h('p.muted.center', `Receipt emailed ${dateLong(t.receipt_emailed_at)} ${timeOnly(t.receipt_emailed_at)}`) : null));
  if (detailMap) { detailMap.remove(); detailMap = null; }
  requestAnimationFrame(() => {
    detailMap = track(createMap(mapEl, { center: t.start || ctx.config.default_center, zoom: 13 }));
    const group = L.featureGroup();
    if (t.polyline) group.addLayer(routeLine(t.polyline));
    if (t.start) group.addLayer(L.marker(t.start, { icon: pinIcon('start', 'A') }));
    if (t.end) group.addLayer(L.marker(t.end, { icon: pinIcon('end', 'B') }));
    group.addTo(detailMap);
    fit(detailMap, group, 30);
  });
}

function edit(t) {
  const f = {
    passenger_name: h('input', { value: t.passenger_name || '' }),
    passenger_email: h('input', { type: 'email', value: t.passenger_email || '' }),
    passenger_phone: h('input', { type: 'tel', value: t.passenger_phone || '' }),
    start_address: h('input', { value: t.start_address || '' }),
    end_address: h('input', { value: t.end_address || '' }),
    tip: h('input', { inputmode: 'decimal', value: (t.tip_pence / 100).toFixed(2) }),
    payment_method: h('select', ['cash', 'card', 'account', 'app', 'other', 'unpaid'].map(m => h('option', { value: m, selected: m === t.payment_method }, payLabel(m)))),
    notes: h('textarea', { rows: 3 }, t.notes || ''),
  };
  const save = h('button.btn.primary', { type: 'button', onclick: async () => {
    busy(save, true);
    try {
      await post('trip.update', {
        id: t.id, passenger_name: f.passenger_name.value, passenger_email: f.passenger_email.value, passenger_phone: f.passenger_phone.value,
        start_address: f.start_address.value, end_address: f.end_address.value, payment_method: f.payment_method.value,
        notes: f.notes.value, tip_pence: Math.round(parseFloat(f.tip.value || '0') * 100),
      });
      s.close();
      toast('Trip updated', 'success');
      showDetail(t.id);
    } catch (e) { toast(e.message, 'error'); busy(save, false); }
  } }, 'Save');
  const s = sheet('Edit trip', h('div.form-grid',
    field('From', f.start_address), field('To', f.end_address),
    field('Payment', f.payment_method), field('Tip (£)', f.tip),
    field('Passenger name', f.passenger_name), field('Passenger email', f.passenger_email),
    field('Passenger phone', f.passenger_phone), field('Notes', f.notes)), { actions: [save] });
}

async function del(t) {
  if (!await confirmDialog(`Permanently delete trip ${t.ref}? This cannot be undone.`, { ok: 'Delete', danger: true })) return;
  try { await post('trip.delete', { id: t.id }); toast('Trip deleted'); location.hash = '#/trips'; } catch (e) { toast(e.message, 'error'); }
}

function show(args) {
  if (args[0]) { showDetail(+args[0]); return; }
  detailEl.hidden = true;
  root.querySelector('[data-pane=list]').hidden = false;
  load();
}

export default { mount, show };
