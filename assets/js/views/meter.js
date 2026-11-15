// Meter screen: live map / speedometer, fare display, extras and the hire → stop → payment flow.
/* global L */
import { h, icon, money, dist, distNum, clock, speedVal, speedUnit, compass, toast, sheet, confirmDialog, poundsToPence, store, clear, getDistanceUnit, fill } from '../util.js';
import { ctx, setPref, setDuty, on } from '../ctx.js';
import { startTrip, stopTrip, finishTrip, cancelTrip, currentTrack } from '../trip.js';
import { createMap, carIcon, setCarHeading, routeLine, pinIcon, track as trackMap } from '../map.js';
import { pickTariff, tariffCtx } from '../tariff.js';
import { receiptSheet } from './receipt.js';

const meter = ctx.meter;
let ui = {};
let map, car, trackLayer, follow = true, accCircle, pickupPin;
let nextTariff = null; // manual tariff chosen before hiring
let paySheetOpen = false;

/* ---------------------------------------------------------------- Odometer */
const odo = Object.assign({ dist: 0, moving: 0, max: 0, since: Date.now() }, store.get('odo', {}));
let lastMoveTs = null;
ctx.gps.addEventListener('move', e => {
  odo.dist += e.detail.d;
  const ts = e.detail.fix.ts;
  if (lastMoveTs && ts - lastMoveTs < 10000) odo.moving += (ts - lastMoveTs) / 1000;
  lastMoveTs = ts;
  store.set('odo', odo);
});
ctx.gps.addEventListener('fix', e => {
  const v = e.detail.speedSmoothed;
  if (v != null && v > odo.max && e.detail.acc < 30) { odo.max = v; store.set('odo', odo); }
});

/* ------------------------------------------------------------------- Gauge */
function gauge() {
  const NS = 'http://www.w3.org/2000/svg';
  const mk = (tag, attrs) => { const e = document.createElementNS(NS, tag); for (const k in attrs) e.setAttribute(k, attrs[k]); return e; };
  const svg = mk('svg', { viewBox: '0 0 200 170', class: 'gauge' });
  const R = 82, cx = 100, cy = 100;
  const pt = (deg, r) => { const a = (deg - 90) * Math.PI / 180; return [cx + r * Math.cos(a), cy + r * Math.sin(a)]; };
  const arc = (from, to, r) => { const [x1, y1] = pt(from, r), [x2, y2] = pt(to, r); return `M${x1} ${y1} A${r} ${r} 0 ${to - from > 180 ? 1 : 0} 1 ${x2} ${y2}`; };
  svg.append(mk('path', { d: arc(-120, 120, R), class: 'g-track' }));
  const val = mk('path', { d: arc(-120, -119.9, R), class: 'g-val' });
  svg.append(val);
  const ticks = mk('g', { class: 'g-ticks' });
  svg.append(ticks);
  const needle = mk('g', { class: 'g-needle' });
  needle.append(mk('path', { d: `M${cx - 3} ${cy} L${cx} ${cy - R + 14} L${cx + 3} ${cy} Z` }), mk('circle', { cx, cy, r: 7 }));
  svg.append(needle);
  let max = 80;
  function drawTicks(m) {
    max = m;
    while (ticks.firstChild) ticks.firstChild.remove();
    const step = m <= 100 ? 10 : 20;
    for (let v = 0; v <= m; v += step / 2) {
      const deg = -120 + 240 * v / m;
      const major = v % step === 0;
      const [x1, y1] = pt(deg, R - 10), [x2, y2] = pt(deg, R - (major ? 20 : 15));
      ticks.append(mk('line', { x1, y1, x2, y2, class: major ? 'major' : '' }));
      if (major) {
        const [tx, ty] = pt(deg, R - 31);
        const t = mk('text', { x: tx, y: ty + 4, 'text-anchor': 'middle' });
        t.textContent = v;
        ticks.append(t);
      }
    }
  }
  drawTicks(max);
  let shown = 0;
  return {
    el: svg,
    setMax: drawTicks,
    set(v) {
      const x = Math.max(0, Math.min(max, v || 0));
      shown = x;
      const deg = -120 + 240 * shown / max;
      needle.setAttribute('transform', `rotate(${deg} ${cx} ${cy})`);
      val.setAttribute('d', arc(-120, Math.max(-119.9, deg), R));
    },
  };
}

/* -------------------------------------------------------------------- View */
function mount(root) {
  const g = gauge();
  ui.gauge = g;
  ui.speedoBig = h('div.speedo-num', '0');
  ui.speedoUnit = h('div.speedo-unit', speedUnit());
  const cell = (label) => { const v = h('b', '—'); return [h('div.sp-cell', h('small', label), v), v]; };
  const [cMax, vMax] = cell('Max');
  const [cAvg, vAvg] = cell('Avg moving');
  const [cOdo, vOdo] = cell('Trip odo');
  const [cHead, vHead] = cell('Heading');
  const [cAlt, vAlt] = cell('Altitude');
  const [cAcc, vAcc] = cell('GPS accuracy');
  Object.assign(ui, { vMax, vAvg, vOdo, vHead, vAlt, vAcc });
  ui.speedo = h('div.speedo', { hidden: ctx.prefs.topPanel !== 'speedo' },
    h('div.gauge-wrap', g.el, h('div.speedo-read', ui.speedoBig, ui.speedoUnit)),
    h('div.sp-grid', cMax, cAvg, cOdo, cHead, cAlt, cAcc),
    h('button.btn.sm.ghost', { type: 'button', onclick: resetOdo }, icon('refresh', 16), 'Reset trip odometer'));

  ui.mapEl = h('div.meter-map', { hidden: ctx.prefs.topPanel === 'speedo' });
  ui.status = h('div.status-pill', 'FOR HIRE');
  ui.gpsChip = h('div.chip.gps-chip', icon('locate', 14), h('span', 'GPS…'));
  ui.duty = h('button.chip.duty-chip', { type: 'button', onclick: () => setDuty(!ctx.duty) });
  ui.speedChip = h('div.speed-chip', h('b', '0'), h('small', speedUnit()));
  ui.followBtn = h('button.fab', { type: 'button', 'aria-label': 'Follow my position', onclick: () => { follow = true; recenter(true); } }, icon('locate'));
  ui.panelBtn = h('button.fab', { type: 'button', 'aria-label': 'Switch map / speedometer', onclick: togglePanel }, icon(ctx.prefs.topPanel === 'speedo' ? 'map' : 'speedo'));

  ui.tariffBtn = h('button.tariff-btn', { type: 'button', onclick: chooseTariff });
  ui.clock = h('span.meter-clock');
  ui.fare = h('div.fare', { 'aria-live': 'off' }, h('span.cur', '£'), h('span.amt', '0.00'));
  ui.extrasNote = h('div.extras-note');
  const stat = (label) => { const v = h('b', '—'); return [h('div.stat', h('small', label), v), v]; };
  const [sDist, vDist] = stat('Distance');
  const [sTime, vTime] = stat('Time');
  const [sWait, vWait] = stat('Waiting');
  const [sSpd, vSpd] = stat('Speed');
  Object.assign(ui, { vDist, vTime, vWait, vSpd });
  ui.job = h('div.job-chip', { hidden: true });
  ui.extras = h('div.extras-row', { hidden: true });
  ui.actions = h('div.meter-actions');
  ui.alert = h('div.gps-alert', { hidden: true });

  root.append(h('div.meter-view',
    h('div.meter-top', ui.mapEl, ui.speedo,
      h('div.top-overlay', ui.status, h('div.top-right', ui.gpsChip, ui.duty)),
      ui.speedChip,
      h('div.fabs', ui.panelBtn, ui.followBtn),
      ui.alert),
    h('div.meter-panel',
      h('div.meter-row', ui.tariffBtn, ui.clock),
      ui.job,
      ui.fare,
      ui.extrasNote,
      h('div.stats', sDist, sTime, sWait, sSpd),
      ui.extras,
      ui.actions)));

  meter.addEventListener('change', render);
  meter.addEventListener('stopped', () => { if (ctx.view === 'meter') openPayment(); });
  ctx.gps.addEventListener('fix', onFix);
  ctx.gps.addEventListener('error', e => showAlert(e.detail.message, e.detail.code === 1));
  on('duty', renderDuty);
  on('track', drawTrack);
  on('prefs', e => { if (e.detail.k === 'speedoMax') g.setMax(+e.detail.v); });
  g.setMax(+ctx.prefs.speedoMax || (getDistanceUnit() === 'km' ? 140 : 80));
  setInterval(() => { if (ctx.view === 'meter') { renderClock(); renderSpeedo(); } }, 1000);
  renderDuty();
  render();
}

function initMap() {
  if (map || ui.mapEl.hidden) return;
  const f = ctx.lastFix;
  map = trackMap(createMap(ui.mapEl, { center: f ? [f.lat, f.lng] : ctx.config.default_center || [51.5074, -0.1278], zoom: f ? 16 : 13 }));
  map.on('dragstart', () => { follow = false; ui.followBtn.classList.add('off'); });
  drawTrack();
  if (f) onFix({ detail: f });
}

function show() {
  initMap();
  setTimeout(() => map && map.invalidateSize(), 50);
  render();
  ui.sig = null;
  drawTrack();
  if (meter.status === 'stopped' && !paySheetOpen) openPayment();
}

function togglePanel() {
  const next = ctx.prefs.topPanel === 'speedo' ? 'map' : 'speedo';
  setPref('topPanel', next);
  ui.speedo.hidden = next !== 'speedo';
  ui.mapEl.hidden = next === 'speedo';
  ui.panelBtn.replaceChildren(icon(next === 'speedo' ? 'map' : 'speedo'));
  ui.followBtn.hidden = next === 'speedo';
  if (next === 'map') { initMap(); setTimeout(() => map.invalidateSize(), 30); }
}

function resetOdo() {
  Object.assign(odo, { dist: 0, moving: 0, max: 0, since: Date.now() });
  store.set('odo', odo);
  renderSpeedo();
}

function showAlert(msg, sticky) {
  ui.alert.hidden = false;
  ui.alert.textContent = msg;
  clearTimeout(ui.alertT);
  if (!sticky) ui.alertT = setTimeout(() => { ui.alert.hidden = true; }, 6000);
}

function onFix(e) {
  const f = e.detail;
  ui.alert.hidden = true;
  const good = f.acc <= 20, ok = f.acc <= ctx.gps.maxAcc;
  ui.gpsChip.className = 'chip gps-chip ' + (good ? 'good' : ok ? 'fair' : 'poor');
  ui.gpsChip.lastChild.textContent = (ctx.gps.simulating ? 'SIM ' : '') + '±' + Math.round(f.acc) + 'm';
  const v = speedVal(f.speedSmoothed);
  ui.speedChip.firstChild.textContent = v == null ? '–' : Math.round(v);
  ui.vSpd.textContent = v == null ? '—' : Math.round(v) + ' ' + speedUnit();
  if (!map) return;
  const ll = [f.lat, f.lng];
  if (!car) {
    car = L.marker(ll, { icon: carIcon(), interactive: false, zIndexOffset: 1000 }).addTo(map);
    accCircle = L.circle(ll, { radius: f.acc, weight: 0, fillOpacity: 0.12, interactive: false }).addTo(map);
    map.setView(ll, Math.max(map.getZoom(), 16));
  }
  car.setLatLng(ll);
  accCircle.setLatLng(ll).setRadius(Math.min(f.acc, 500));
  setCarHeading(car, f.headingSmoothed);
  if (follow) recenter(false);
}

function recenter(force) {
  ui.followBtn.classList.remove('off');
  const f = ctx.lastFix;
  if (!f || !map) return;
  const ll = [f.lat, f.lng];
  if (force) map.setView(ll, Math.max(map.getZoom(), 16), { animate: true });
  else if (!map.getBounds().pad(-0.25).contains(ll)) map.panTo(ll, { animate: true });
}

function drawTrack() {
  if (!map) return;
  const pts = currentTrack();
  if (trackLayer) { map.removeLayer(trackLayer); trackLayer = null; }
  if (meter.active || meter.status === 'stopped') {
    if (pts.length > 1) trackLayer = routeLine(pts, { color: '#ffc400', weight: 5 }).addTo(map);
  }
  if (pickupPin) { map.removeLayer(pickupPin); pickupPin = null; }
  const b = ctx.pendingBooking;
  if (b && meter.status === 'vacant' && b.pickup?.lat) pickupPin = L.marker([b.pickup.lat, b.pickup.lng], { icon: pinIcon('start', 'P') }).addTo(map);
}

/* ------------------------------------------------------------------ Render */
function currentTariff() {
  if (meter.active || meter.status === 'stopped') return meter.s.tariff;
  return nextTariff || pickTariff(ctx.tariffs, Date.now(), tariffCtx(ctx.settings));
}

function renderDuty() {
  ui.duty.textContent = ctx.duty ? 'On duty' : 'Off duty';
  ui.duty.classList.toggle('on', ctx.duty);
}

function renderClock() {
  ui.clock.textContent = new Intl.DateTimeFormat('en-GB', { timeZone: 'Europe/London', hour: '2-digit', minute: '2-digit' }).format(new Date());
  if (meter.status === 'vacant') {
    const t = currentTariff();
    if (t && !nextTariff) ui.tariffBtn.querySelector('b').textContent = t.name;
  }
}

function renderSpeedo() {
  if (ui.speedo.hidden) return;
  const f = ctx.lastFix;
  const v = f ? speedVal(f.speedSmoothed) : null;
  ui.speedoBig.textContent = v == null ? '–' : Math.round(v);
  ui.speedoUnit.textContent = speedUnit();
  ui.gauge.set(v || 0);
  ui.vMax.textContent = Math.round(speedVal(odo.max) || 0) + ' ' + speedUnit();
  ui.vAvg.textContent = odo.moving > 5 ? Math.round(speedVal(odo.dist / odo.moving)) + ' ' + speedUnit() : '—';
  ui.vOdo.textContent = dist(odo.dist);
  ui.vHead.textContent = f && f.headingSmoothed != null ? `${compass(f.headingSmoothed)} ${Math.round(f.headingSmoothed)}°` : '—';
  ui.vAlt.textContent = f && f.alt != null ? (getDistanceUnit() === 'km' ? Math.round(f.alt) + ' m' : Math.round(f.alt * 3.28084) + ' ft') : '—';
  ui.vAcc.textContent = f ? '±' + Math.round(f.acc) + ' m' : '—';
}

function render() {
  if (!ui.fare) return;
  const s = meter.s;
  const st = meter.status;
  const t = currentTariff();
  ui.status.textContent = { vacant: 'FOR HIRE', hired: 'HIRED', paused: 'PAUSED', stopped: 'STOPPED' }[st];
  ui.status.className = 'status-pill ' + st;
  document.body.classList.toggle('is-hired', st === 'hired' || st === 'paused');
  fill(ui.tariffBtn, h('small', 'Tariff'), h('b', t ? t.name : 'None'), meter.s.manualTariff || nextTariff ? h('i.man', 'manual') : null);
  ui.tariffBtn.disabled = ctx.settings.allow_tariff_override !== '1' || st === 'stopped';

  const amount = st === 'vacant' ? (t ? t.initial_pence : 0) : meter.total();
  ui.fare.lastChild.textContent = (amount / 100).toFixed(2);
  ui.fare.classList.toggle('idle', st === 'vacant');
  ui.fare.classList.toggle('paused', st === 'paused');
  const ex = meter.extrasTotal() + meter.minFareAdj();
  ui.extrasNote.textContent = st !== 'vacant' && ex ? `Meter ${money(s.fare)} + extras ${money(ex)}` : st === 'vacant' && t ? 'Initial charge' : '';
  ui.vDist.textContent = st === 'vacant' ? '—' : dist(s.distance);
  ui.vTime.textContent = st === 'vacant' ? '—' : clock(s.duration);
  ui.vWait.textContent = st === 'vacant' ? '—' : clock(s.waiting);
  renderClock();
  // Rebuild buttons only when something they show changes (not on every tick).
  const sig = [st, meter.s.extras.map(e => e.key + ':' + e.qty).join(','), ctx.extras.length, ctx.pendingBooking?.id || '', meter.s.bookingId || ''].join('|');
  if (sig !== ui.sig) {
    ui.sig = sig;
    renderJob();
    renderExtras();
    renderActions();
    if (st === 'vacant' && trackLayer) drawTrack();
  }
}

function renderJob() {
  const b = meter.active || meter.status === 'stopped' ? meter.s.booking : ctx.pendingBooking;
  ui.job.hidden = !b;
  if (!b) return;
  fill(ui.job, icon('jobs', 16), h('span', h('b', b.customer_name || 'Job'), ' · ', b.pickup?.label || ''),
    meter.status === 'vacant' ? h('button.icon-btn.sm', { type: 'button', 'aria-label': 'Remove job', onclick: () => { ctx.pendingBooking = null; ui.sig = null; render(); drawTrack(); } }, icon('close', 16)) : null);
}

function renderExtras() {
  const show = meter.status === 'hired' || meter.status === 'paused';
  ui.extras.hidden = !show;
  if (!show) return;
  clear(ui.extras);
  for (const x of ctx.extras) {
    const cur = meter.s.extras.find(e => e.id === x.id);
    ui.extras.append(h('button.extra' + (cur ? '.on' : ''), {
      type: 'button',
      onclick: () => meter.setExtra(x, +1),
      oncontextmenu: e => { e.preventDefault(); meter.setExtra(x, -1); },
    }, h('span', x.name), h('small', money(x.amount)), cur ? h('i.qty', '×' + cur.qty) : null));
  }
  ui.extras.append(h('button.extra.add', { type: 'button', onclick: customExtra }, icon('plus', 16), h('span', 'Other')));
  if (meter.s.extras.length) ui.extras.append(h('button.extra.edit', { type: 'button', onclick: editExtras }, icon('edit', 16), h('span', 'Edit')));
}

function renderActions() {
  const st = meter.status;
  const a = ui.actions;
  clear(a);
  if (st === 'vacant') {
    a.append(h('button.btn.hire', { type: 'button', onclick: hire }, icon('play'), h('span', 'HIRE')));
  } else if (st === 'hired' || st === 'paused') {
    a.append(
      st === 'hired'
        ? h('button.btn.big.secondary', { type: 'button', onclick: () => meter.pause() }, icon('pause'), h('span', 'Pause'))
        : h('button.btn.big.secondary', { type: 'button', onclick: () => meter.resume() }, icon('play'), h('span', 'Resume')),
      h('button.btn.big.stop', { type: 'button', onclick: stop }, icon('stop'), h('span', 'STOP')));
  } else if (st === 'stopped') {
    a.append(
      h('button.btn.big.secondary', { type: 'button', onclick: () => meter.unstop() }, icon('play'), h('span', 'Resume')),
      h('button.btn.big.primary', { type: 'button', onclick: openPayment }, h('span', 'Take payment')));
  }
}

/* ----------------------------------------------------------------- Actions */
function hire() {
  if (!ctx.tariffs.length) { toast('No tariffs configured.', 'error'); return; }
  if (!ctx.lastFix) toast('No GPS fix yet – distance will start counting once GPS locks on.', 'info', 5000);
  startTrip({ tariff: nextTariff || undefined, booking: ctx.pendingBooking });
  if (nextTariff) meter.s.manualTariff = true;
  nextTariff = null;
  ctx.gps.resetAnchor();
  follow = true;
  drawTrack();
  if (navigator.vibrate) navigator.vibrate(60);
}

async function stop() {
  stopTrip();
  if (navigator.vibrate) navigator.vibrate([40, 40, 40]);
}

function chooseTariff() {
  if (ctx.settings.allow_tariff_override !== '1') return;
  const cur = currentTariff();
  const s = sheet('Choose tariff', h('div.list',
    ctx.tariffs.map(t => h('button.list-item' + (cur && cur.id === t.id ? '.active' : ''), {
      type: 'button',
      onclick: () => {
        if (meter.active) meter.setTariff(t, true);
        else nextTariff = t;
        s.close();
        render();
      },
    }, h('div', h('b', t.name), h('small', `${money(t.initial_pence)} start · ${money(t.inc_pence)} per ${distNum(t.inc_m, 2)} ${getDistanceUnit()}${t.inc_s ? ` or ${t.inc_s}s` : ''}`)),
    cur && cur.id === t.id ? icon('check') : null)),
    !meter.active ? h('button.list-item', { type: 'button', onclick: () => { nextTariff = null; s.close(); render(); } }, h('div', h('b', 'Automatic'), h('small', 'Use the tariff in force by time & date'))) : null));
}

async function customExtra() {
  const name = h('input', { placeholder: 'e.g. Toll, Parking', maxlength: 60 });
  const amt = h('input', { inputmode: 'decimal', placeholder: '0.00' });
  const s = sheet('Add extra', h('form', { onsubmit: e => { e.preventDefault(); save(); } },
    h('label.field', h('span', 'Description'), name), h('label.field', h('span', 'Amount (£)'), amt)), {
    actions: [h('button.btn', { type: 'button', onclick: () => s.close() }, 'Cancel'), h('button.btn.primary', { type: 'button', onclick: save }, 'Add')],
  });
  function save() {
    const p = poundsToPence(amt.value);
    if (!name.value.trim() || p <= 0) { toast('Enter a description and amount', 'error'); return; }
    meter.setExtra({ name: name.value.trim(), amount: p }, 1);
    s.close();
  }
}

function editExtras() {
  const body = h('div.list');
  const draw = () => {
    clear(body);
    if (!meter.s.extras.length) { s.close(); return; }
    for (const e of meter.s.extras) {
      body.append(h('div.list-item', h('div', h('b', e.name), h('small', money(e.amount) + ' each')),
        h('div.stepper',
          h('button.icon-btn', { type: 'button', 'aria-label': 'Less', onclick: () => { meter.setExtra(e, -1); draw(); } }, icon('minus', 18)),
          h('b', e.qty),
          h('button.icon-btn', { type: 'button', 'aria-label': 'More', onclick: () => { meter.setExtra(e, 1); draw(); } }, icon('plus', 18)))));
    }
  };
  const s = sheet('Extras on this trip', body);
  draw();
}

/* ----------------------------------------------------------------- Payment */
function openPayment() {
  if (paySheetOpen || meter.status !== 'stopped') return;
  paySheetOpen = true;
  const s = meter.s;
  const b = s.booking;
  let tip = 0, discount = 0, method = 'cash';

  const lines = h('div.pay-lines');
  const totalEl = h('div.pay-total');
  const cashIn = h('input', { inputmode: 'decimal', placeholder: '0.00' });
  const changeEl = h('div.change');
  const cashBox = h('div.cash-box', h('label.field.inline', h('span', 'Cash received £'), cashIn), changeEl);
  const fromIn = h('input', { value: s.start?.address || '', placeholder: 'Pick-up address' });
  const toIn = h('input', { value: s.end?.address || '', placeholder: 'Drop-off address' });
  const nameIn = h('input', { value: b?.customer_name || '', placeholder: 'Optional', autocomplete: 'off' });
  const emailIn = h('input', { type: 'email', value: b?.customer_email || '', placeholder: 'Sends the receipt automatically', autocomplete: 'off', inputmode: 'email' });
  const phoneIn = h('input', { type: 'tel', value: b?.customer_phone || '', placeholder: 'Optional', autocomplete: 'off' });
  const notesIn = h('textarea', { rows: 2, placeholder: 'Optional notes for the receipt' });

  const fill = () => {
    if (!fromIn.value && s.start?.address) fromIn.value = s.start.address;
    if (!toIn.value && s.end?.address) toIn.value = s.end.address;
  };
  ctx.bus.addEventListener('addresses', fill);

  const total = () => meter.total() + tip - discount;
  const draw = () => {
    clear(lines);
    const names = [...new Set(s.tariffLog.map(t => t.name))].join(', ');
    lines.append(h('div.pl', h('span', `Meter fare (${names})`), h('b', money(s.fare))));
    if (meter.minFareAdj()) lines.append(h('div.pl', h('span', 'Minimum fare adjustment'), h('b', money(meter.minFareAdj()))));
    for (const e of s.extras) lines.append(h('div.pl', h('span', e.qty > 1 ? `${e.name} × ${e.qty}` : e.name), h('b', money(e.amount * e.qty))));
    if (tip) lines.append(h('div.pl', h('span', 'Tip'), h('b', money(tip))));
    if (discount) lines.append(h('div.pl', h('span', 'Discount'), h('b', '-' + money(discount))));
    lines.append(h('div.pl.muted', h('span', `${dist(s.distance)} · ${clock(s.duration)} · waiting ${clock(s.waiting)}`)));
    totalEl.replaceChildren(h('span', 'Total'), h('b', money(total())));
    completeBtn.lastChild.textContent = `Complete ${money(total())}`;
    cashBox.hidden = method !== 'cash';
    const rec = poundsToPence(cashIn.value);
    changeEl.textContent = rec ? (rec >= total() ? `Change: ${money(rec - total())}` : `Short by ${money(total() - rec)}`) : '';
    changeEl.className = 'change ' + (rec && rec < total() ? 'bad' : '');
  };
  cashIn.addEventListener('input', draw);

  const tipBtns = h('div.seg.wrap');
  const setTip = (v, btn) => { tip = v; tipBtns.querySelectorAll('button').forEach(x => x.classList.toggle('on', x === btn)); draw(); };
  const roundUp = () => { const t = meter.total(); const up = Math.ceil(t / 100) * 100; return up === t ? 100 : up - t; };
  [['No tip', () => 0], ['£1', () => 100], ['£2', () => 200], ['£5', () => 500], ['Round up', roundUp]].forEach(([label, fn], i) => {
    const btn = h('button' + (i === 0 ? '.on' : ''), { type: 'button', onclick: () => setTip(fn(), btn) }, label);
    tipBtns.append(btn);
  });
  const otherTip = h('button', { type: 'button', onclick: async () => {
    const amt = h('input', { inputmode: 'decimal', placeholder: '0.00' });
    const ss = sheet('Tip amount', h('label.field', h('span', '£'), amt), { actions: [h('button.btn.primary', { type: 'button', onclick: () => ss.close(poundsToPence(amt.value)) }, 'Set tip')] });
    const v = await ss.done;
    if (v != null) setTip(Math.max(0, v), otherTip);
  } }, 'Other');
  tipBtns.append(otherTip);

  const methods = h('div.seg.pay-methods');
  [['cash', 'Cash'], ['card', 'Card'], ['account', 'Account'], ['other', 'Other']].forEach(([v, label]) => {
    methods.append(h('button' + (v === method ? '.on' : ''), { type: 'button', onclick: e => { method = v; methods.querySelectorAll('button').forEach(x => x.classList.toggle('on', x === e.currentTarget)); draw(); } }, label));
  });

  const discIn = h('input', { inputmode: 'decimal', placeholder: '0.00' });
  discIn.addEventListener('input', () => { discount = Math.min(meter.total(), Math.max(0, poundsToPence(discIn.value))); draw(); });

  const completeBtn = h('button.btn.primary.block.big', { type: 'button', onclick: complete }, icon('check'), h('span', 'Complete'));

  const body = h('div.pay',
    lines, totalEl,
    h('h3', 'Payment'), methods, cashBox,
    h('h3', 'Tip'), tipBtns,
    h('details', h('summary', 'Discount, passenger & addresses'),
      h('label.field', h('span', 'Discount (£)'), discIn),
      h('label.field', h('span', 'From'), fromIn),
      h('label.field', h('span', 'To'), toIn),
      h('label.field', h('span', 'Passenger name'), nameIn),
      h('label.field', h('span', 'Passenger email'), emailIn),
      h('label.field', h('span', 'Passenger phone'), phoneIn),
      h('label.field', h('span', 'Notes'), notesIn)));

  const sh = sheet('Take payment', body, {
    actions: [
      h('button.btn.ghost', { type: 'button', onclick: async () => {
        if (await confirmDialog('Cancel this trip? It will be recorded as cancelled with no charge.', { ok: 'Cancel trip', danger: true })) {
          cancelTrip(); sh.close(); toast('Trip cancelled');
        }
      } }, 'Cancel trip'),
      completeBtn,
    ],
    onClose: () => { paySheetOpen = false; ctx.bus.removeEventListener('addresses', fill); },
  });
  if (b?.customer_email || b?.customer_name) body.querySelector('details').open = true;
  draw();

  async function complete() {
    if (emailIn.value && !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(emailIn.value.trim())) { toast('That email address looks wrong', 'error'); return; }
    completeBtn.disabled = true;
    completeBtn.lastChild.textContent = 'Saving…';
    const res = await finishTrip({
      payment_method: method, tip_pence: tip, discount_pence: discount,
      start_address: fromIn.value.trim() || null, end_address: toIn.value.trim() || null,
      passenger_name: nameIn.value.trim() || null, passenger_email: emailIn.value.trim() || null,
      passenger_phone: phoneIn.value.trim() || null, notes: notesIn.value.trim() || null,
    });
    sh.close();
    drawTrack();
    receiptSheet(res.trip || null, { offline: res.offline, snapshot: res.snapshot, pending: res.pendingPromise, emailedTo: res.emailed_to });
  }
}

export default { mount, show, hide() {} };
