// Route planner (OSRM) with fare estimates, saved routes, and hand-off to sat-nav apps.
/* global L */
import { h, icon, money, dist, dur, toast, sheet, confirmDialog, promptDialog, clear, empty, navLinks, toLocalInput, fromLocalInput, decodePolyline, busy, fill } from '../util.js';
import { get, post } from '../api.js';
import { ctx } from '../ctx.js';
import { createMap, routeLine, pinIcon, fit, track } from '../map.js';
import { placeInput } from '../search.js';
import { pickTariff, tariffCtx, estimateFare } from '../tariff.js';
import { openBookingForm } from './jobs.js';

let root, map, layers, fromBox, toBox, vias = [], viaWrap, resultEl, savedEl, whenIn, tabs;
let current = null; // {from, to, vias, route}
let picking = null;
let loadedRoute = null;

function bias() {
  const f = ctx.lastFix;
  if (f) return [f.lat, f.lng];
  if (map) { const c = map.getCenter(); return [c.lat, c.lng]; }
  return null;
}

function useMyLocation(box) {
  const f = ctx.lastFix;
  if (!f) { toast('No GPS position yet', 'error'); return; }
  box.set({ label: 'Current location', lat: f.lat, lng: f.lng });
  get('geo.reverse', { lat: f.lat, lng: f.lng }).then(r => { if (box.get()?.label === 'Current location') { box.set({ label: r.label, lat: f.lat, lng: f.lng }); } }).catch(() => {});
  plan();
}

function pickOnMap(box) {
  picking = box;
  map.getContainer().classList.add('picking');
  toast('Tap the map to choose a point', 'info');
  if (innerWidth < 900) root.querySelector('.routes-map').scrollIntoView({ behavior: 'smooth' });
}

function makeBox(placeholder, cls) {
  let box;
  box = placeInput({
    placeholder, bias, dotClass: cls,
    onSelect: () => plan(),
    extras: [
      { label: 'Use my current location', icon: 'locate', onClick: () => useMyLocation(box) },
      { label: 'Choose on the map', icon: 'pin', onClick: () => pickOnMap(box) },
    ],
  });
  return box;
}

function mount(el) {
  root = el;
  fromBox = makeBox('Pick-up: address or postcode', 'g');
  toBox = makeBox('Destination', 'r');
  viaWrap = h('div.vias');
  whenIn = h('input', { type: 'datetime-local', value: toLocalInput(Date.now()), onchange: () => current && renderResult() });
  resultEl = h('div.route-result');
  savedEl = h('div.saved-list');
  const plannerPane = h('div.pane', { 'data-pane': 'plan' },
    h('div.planner',
      fromBox.el, viaWrap, toBox.el,
      h('div.row.planner-tools',
        h('button.btn.sm.ghost', { type: 'button', onclick: addVia }, icon('plus', 16), h('span', 'Add stop')),
        h('button.btn.sm.ghost', { type: 'button', onclick: swap }, icon('refresh', 16), h('span', 'Swap')),
        h('button.btn.sm.ghost', { type: 'button', onclick: reset }, icon('close', 16), h('span', 'Clear'))),
      h('label.field.inline', h('span', 'Leaving'), whenIn)),
    resultEl);
  const savedPane = h('div.pane', { 'data-pane': 'saved', hidden: true }, savedEl);
  tabs = h('div.seg.tabs',
    h('button.on', { type: 'button', onclick: e => tab('plan', e.currentTarget) }, 'Plan'),
    h('button', { type: 'button', onclick: e => tab('saved', e.currentTarget) }, 'Saved'));
  root.append(h('div.split',
    h('div.split-side', h('header.topbar', h('h1', 'Routes')), tabs, plannerPane, savedPane),
    h('div.split-map.routes-map')));
}

function tab(name, btn) {
  tabs.querySelectorAll('button').forEach(b => b.classList.toggle('on', b === btn));
  root.querySelector('[data-pane=plan]').hidden = name !== 'plan';
  root.querySelector('[data-pane=saved]').hidden = name !== 'saved';
  if (name === 'saved') loadSaved();
}

function initMap() {
  if (map) return;
  const f = ctx.lastFix;
  map = track(createMap(root.querySelector('.routes-map'), { center: f ? [f.lat, f.lng] : ctx.config.default_center, zoom: f ? 14 : 12 }));
  layers = L.featureGroup().addTo(map);
  map.on('click', async e => {
    if (!picking) return;
    const box = picking;
    picking = null;
    map.getContainer().classList.remove('picking');
    const { lat, lng } = e.latlng;
    box.set({ label: `${lat.toFixed(5)}, ${lng.toFixed(5)}`, lat, lng });
    plan();
    try { const r = await get('geo.reverse', { lat, lng }); box.set({ label: r.label || box.get().label, lat, lng }); } catch { /* keep coords */ }
  });
}

function addVia(p) {
  if (vias.length >= 3) { toast('Up to 3 stops', 'info'); return; }
  const box = makeBox('Stop', 'b');
  const row = h('div.via-row', box.el, h('button.icon-btn', { type: 'button', 'aria-label': 'Remove stop', onclick: () => { vias = vias.filter(v => v !== box); row.remove(); plan(); } }, icon('close', 18)));
  if (p && p.lat) box.set(p);
  vias.push(box);
  viaWrap.append(row);
}

function swap() {
  const a = fromBox.get(), b = toBox.get();
  fromBox.set(b); toBox.set(a);
  plan();
}

function reset() {
  fromBox.set(null); toBox.set(null);
  vias = []; clear(viaWrap);
  current = null; loadedRoute = null;
  clear(resultEl);
  layers && layers.clearLayers();
}

let planSeq = 0;
async function plan() {
  const a = fromBox.get(), b = toBox.get();
  drawPins();
  if (!a || !b) return;
  const stops = vias.map(v => v.get()).filter(Boolean);
  const pts = [a, ...stops, b].map(p => [p.lat, p.lng]);
  const seq = ++planSeq;
  fill(resultEl, h('div.skeleton'));
  try {
    const r = await post('geo.route', { points: pts });
    if (seq !== planSeq) return;
    current = { from: a, to: b, vias: stops, route: r };
    renderResult();
    drawRoute(r.polyline);
  } catch (e) {
    fill(resultEl, h('p.form-error', e.message));
  }
}

function drawPins() {
  if (!layers) return;
  layers.clearLayers();
  const a = fromBox.get(), b = toBox.get();
  if (a) layers.addLayer(L.marker([a.lat, a.lng], { icon: pinIcon('start', 'A') }));
  vias.map(v => v.get()).filter(Boolean).forEach((p, i) => layers.addLayer(L.marker([p.lat, p.lng], { icon: pinIcon('via', String(i + 1)) })));
  if (b) layers.addLayer(L.marker([b.lat, b.lng], { icon: pinIcon('end', 'B') }));
  if (a || b) fit(map, layers, 50);
}

function drawRoute(poly) {
  drawPins();
  const line = routeLine(poly);
  layers.addLayer(line);
  fit(map, layers, 50);
}

function renderResult() {
  if (!current) return;
  const r = current.route;
  const when = whenIn.value ? fromLocalInput(whenIn.value) : Date.now();
  const t = pickTariff(ctx.tariffs, when, tariffCtx(ctx.settings));
  const low = t ? estimateFare(t, r.distance_m, r.duration_s) : null;
  const high = t ? Math.max(low, estimateFare(t, r.distance_m * 1.05, r.duration_s * 1.5)) : null;
  const nav = navLinks(current.to.lat, current.to.lng, [current.from.lat, current.from.lng]);
  fill(resultEl, 
    h('div.result-card',
      h('div.result-main',
        h('div', h('small', 'Distance'), h('b', dist(r.distance_m, 1))),
        h('div', h('small', 'Drive time'), h('b', dur(r.duration_s))),
        h('div', h('small', t ? `Estimate · ${t.name}` : 'Estimate'), h('b', low == null ? '—' : low === high ? money(low) : `${money(low)}–${money(high)}`))),
      h('p.muted.small', 'Estimate assumes normal traffic. The meter decides the actual fare.'),
      h('div.result-actions',
        h('button.btn.primary', { type: 'button', onclick: saveCurrent }, icon('star', 18), h('span', loadedRoute ? 'Update saved route' : 'Save route')),
        h('button.btn', { type: 'button', onclick: () => openBookingForm({ pickup: current.from, dropoff: current.to, pickup_at: when }) }, icon('jobs', 18), h('span', 'Create booking')),
        h('a.btn', { href: nav.apple, target: '_blank', rel: 'noopener' }, icon('nav', 18), h('span', 'Apple Maps')),
        h('a.btn', { href: nav.google, target: '_blank', rel: 'noopener' }, icon('nav', 18), h('span', 'Google Maps')),
        h('a.btn', { href: nav.waze, target: '_blank', rel: 'noopener' }, icon('nav', 18), h('span', 'Waze')))));
}

async function saveCurrent() {
  if (!current) return;
  const def = loadedRoute?.name || `${current.from.label.split(',')[0]} → ${current.to.label.split(',')[0]}`;
  const name = await promptDialog(loadedRoute ? 'Update route' : 'Save route', { label: 'Name', value: def });
  if (!name) return;
  try {
    const r = await post('route.save', {
      id: loadedRoute?.source === 'plan' ? loadedRoute.id : null,
      name, from: current.from, to: current.to, waypoints: current.vias,
      polyline: current.route.polyline, distance_m: current.route.distance_m, duration_s: current.route.duration_s,
    });
    loadedRoute = r.route;
    toast('Route saved', 'success');
    renderResult();
  } catch (e) { toast(e.message, 'error'); }
}

async function loadSaved() {
  fill(savedEl, h('div.skeleton'), h('div.skeleton'));
  try {
    const r = await get('route.list');
    clear(savedEl);
    if (!r.items.length) { savedEl.append(empty('No saved routes yet. Plan a route and tap “Save route”, or save one from a completed trip.', 'routes')); return; }
    for (const rt of r.items) {
      savedEl.append(h('div.saved-item',
        h('button.saved-main', { type: 'button', onclick: () => openSaved(rt) },
          h('div', h('b', rt.name), rt.source === 'trip' ? h('i.tag', 'recorded') : null, rt.shared ? h('i.tag', 'shared') : null),
          h('small.muted', [rt.distance_m ? dist(rt.distance_m, 1) : null, rt.duration_s ? dur(rt.duration_s) : null, rt.from.label?.split(',')[0] + ' → ' + rt.to.label?.split(',')[0]].filter(Boolean).join(' · '))),
        h('button.icon-btn', { type: 'button', 'aria-label': 'Delete route', onclick: async () => {
          if (!await confirmDialog(`Delete “${rt.name}”?`, { ok: 'Delete', danger: true })) return;
          try { await post('route.delete', { id: rt.id }); loadSaved(); } catch (e) { toast(e.message, 'error'); }
        } }, icon('trash', 18))));
    }
  } catch (e) { fill(savedEl, empty(e.message, 'wifiOff')); }
}

function openSaved(rt) {
  loadedRoute = rt;
  reset();
  loadedRoute = rt;
  fromBox.set({ label: rt.from.label || 'Start', lat: rt.from.lat, lng: rt.from.lng });
  toBox.set({ label: rt.to.label || 'End', lat: rt.to.lat, lng: rt.to.lng });
  rt.waypoints.forEach(w => addVia(w));
  tab('plan', tabs.firstChild);
  if (rt.polyline) {
    current = { from: fromBox.get(), to: toBox.get(), vias: rt.waypoints, route: { polyline: rt.polyline, distance_m: rt.distance_m || 0, duration_s: rt.duration_s || 0 } };
    renderResult();
    drawRoute(rt.polyline);
  } else plan();
}

/** Public helper: get a saved route's points (used by the GPS simulator). */
export async function routePoints(id) {
  const r = await get('route.list');
  const rt = r.items.find(x => x.id === id);
  return rt && rt.polyline ? decodePolyline(rt.polyline) : null;
}

function show() {
  initMap();
  setTimeout(() => map.invalidateSize(), 50);
  if (!fromBox.get() && ctx.lastFix && !current) useMyLocation(fromBox);
}

export default { mount, show };
