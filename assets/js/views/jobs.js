// Jobs / bookings: accept web bookings, progress them, start the meter, create phone bookings.
import { h, icon, money, dist, dur, toast, sheet, confirmDialog, clear, empty, dateTime, relDay, timeOnly, navLinks, toLocalInput, fromLocalInput, busy, field, fill } from '../util.js';
import { get, post } from '../api.js';
import { ctx, isAdmin } from '../ctx.js';
import { placeInput } from '../search.js';

let root, listEl, tabs, scope = 'open', drivers = null;

const STATUS = {
  pending: ['Waiting', 'warn'], accepted: ['Accepted', 'info'], en_route: ['On the way', 'info'], arrived: ['Arrived', 'ok'],
  on_trip: ['On meter', 'ok'], completed: ['Completed', 'muted'], cancelled: ['Cancelled', 'bad'], no_show: ['No-show', 'bad'], rejected: ['Rejected', 'bad'],
};

function mount(el) {
  root = el;
  listEl = h('div.job-list');
  const tabDefs = [['open', 'Open'], ['mine', 'My jobs'], ...(isAdmin() ? [['all', 'All']] : []), ['history', 'History']];
  tabs = h('div.seg.tabs', tabDefs.map(([v, l]) => h('button' + (v === scope ? '.on' : ''), { type: 'button', 'data-scope': v, onclick: () => { scope = v; syncTabs(); load(); } }, l)));
  root.append(h('div.page',
    h('header.topbar', h('h1', 'Jobs'), h('div.topbar-actions',
      h('button.icon-btn', { type: 'button', 'aria-label': 'Refresh', onclick: load }, icon('refresh')),
      h('button.btn.sm.primary', { type: 'button', onclick: () => openBookingForm() }, icon('plus', 16), h('span', 'New booking')))),
    tabs, listEl));
  ctx.bus.addEventListener('jobs-changed', () => { if (ctx.view === 'jobs') load(); });
  setInterval(() => { if (ctx.view === 'jobs' && !document.hidden) load(true); }, 20000);
}

function syncTabs() { tabs.querySelectorAll('button').forEach(b => b.classList.toggle('on', b.dataset.scope === scope)); }

let seq = 0;
async function load(quiet = false) {
  const my = ++seq;
  if (!quiet) fill(listEl, h('div.skeleton'), h('div.skeleton'));
  try {
    const r = await get('booking.list', { scope });
    if (my !== seq) return;
    clear(listEl);
    if (!r.items.length) {
      listEl.append(empty({ open: 'No open jobs right now. New web bookings appear here.', mine: 'You have no accepted jobs.', all: 'No active bookings.', history: 'No past bookings.' }[scope], 'jobs'));
      return;
    }
    let day = null;
    for (const b of r.items) {
      const d = relDay(b.pickup_at);
      if (d !== day) { day = d; listEl.append(h('div.group-head', h('span', d))); }
      listEl.append(card(b));
    }
  } catch (e) {
    if (!quiet) fill(listEl, empty(e.message, 'wifiOff', h('button.btn', { type: 'button', onclick: () => load() }, 'Try again')));
  }
}

function card(b) {
  const [label, tone] = STATUS[b.status] || [b.status, 'muted'];
  const soon = new Date(b.pickup_at).getTime() - Date.now() < 15 * 60000;
  const mine = b.driver_id === ctx.user.id;
  const f = ctx.lastFix;
  const away = f && b.pickup.lat ? dist(Math.hypot((b.pickup.lat - f.lat) * 111320, (b.pickup.lng - f.lng) * 111320 * Math.cos(f.lat * Math.PI / 180)), 1) + ' away' : null;
  const act = h('div.job-actions');
  const btn = (text, ic, fn, cls = '') => h('button.btn' + cls, { type: 'button', onclick: async e => { const el = e.currentTarget; busy(el, true); try { await fn(); } finally { busy(el, false); } } }, ic ? icon(ic, 18) : null, h('span', text));
  const nav = b.pickup.lat ? navLinks(b.pickup.lat, b.pickup.lng) : null;
  const navTo = b.dropoff.lat ? navLinks(b.dropoff.lat, b.dropoff.lng) : null;

  if (b.status === 'pending' && !b.driver_id) act.append(btn('Accept', 'check', () => setStatus(b, 'accept'), '.primary'));
  if (mine && b.status === 'accepted') act.append(btn('On my way', 'car', () => setStatus(b, 'en_route'), '.primary'));
  if (mine && b.status === 'en_route') act.append(btn('Arrived', 'pin', () => setStatus(b, 'arrived'), '.primary'));
  if (mine && ['accepted', 'en_route', 'arrived'].includes(b.status)) act.append(btn('Start meter', 'play', () => startMeter(b), b.status === 'arrived' ? '.primary' : ''));
  if (b.status === 'on_trip' && mine) act.append(h('a.btn.primary', { href: '#/meter' }, icon('meter', 18), h('span', 'Open meter')));
  if ((mine || isAdmin()) && b.customer_phone && b.status !== 'completed') act.append(h('a.btn', { href: 'tel:' + b.customer_phone.replace(/\s/g, '') }, icon('phone', 18), h('span', 'Call')));
  if (nav && ['accepted', 'en_route'].includes(b.status) && mine) act.append(h('a.btn', { href: nav.google, target: '_blank', rel: 'noopener' }, icon('nav', 18), h('span', 'Navigate')));
  if (navTo && b.status === 'on_trip' && mine) act.append(h('a.btn', { href: navTo.google, target: '_blank', rel: 'noopener' }, icon('nav', 18), h('span', 'To destination')));
  if (mine && ['accepted', 'en_route', 'arrived'].includes(b.status)) {
    act.append(h('button.btn.ghost', { type: 'button', onclick: () => moreActions(b) }, icon('more', 18)));
  }
  if (isAdmin() && ['pending', 'accepted', 'en_route', 'arrived'].includes(b.status)) act.append(btn('Assign', 'user', () => assign(b)));
  if (isAdmin() && ['pending', 'accepted'].includes(b.status) && !mine) act.append(btn('Cancel', 'close', () => setStatus(b, 'cancelled'), '.ghost'));

  return h('article.job-card.' + tone + (soon && b.status === 'pending' ? '.soon' : ''),
    h('div.job-head',
      h('div.job-when', h('b', timeOnly(b.pickup_at)), h('small', relDay(b.pickup_at))),
      h('span.badge-status.' + tone, label),
      b.quote_pence ? h('div.job-quote', b.quote_high_pence && b.quote_high_pence !== b.quote_pence ? `${money(b.quote_pence)}–${money(b.quote_high_pence)}` : money(b.quote_pence)) : null),
    h('div.legs',
      h('div.leg', h('i.dot.g'), h('div', h('b', b.pickup.label), away && b.status === 'pending' ? h('small', away) : null)),
      b.dropoff.label ? h('div.leg', h('i.dot.r'), h('div', h('b', b.dropoff.label), b.distance_m ? h('small', `${dist(b.distance_m, 1)} · ${dur(b.duration_s)}`) : null)) : null),
    h('div.job-meta',
      h('span', icon('user', 14), ' ', b.customer_name),
      h('span', `${b.passengers} pax`), b.luggage ? h('span', `${b.luggage} bags`) : null,
      b.driver_name && !mine ? h('span', icon('car', 14), ' ', b.driver_name) : null,
      h('span.muted', b.source === 'web' ? 'Online' : 'Phone')),
    b.notes ? h('p.job-notes', b.notes) : null,
    act);
}

async function setStatus(b, status) {
  try {
    if (status === 'accept') {
      await post('booking.accept', { id: b.id });
      toast('Job accepted', 'success');
      scope = 'mine'; syncTabs();
    } else {
      if (['cancelled', 'no_show'].includes(status) && !await confirmDialog(status === 'no_show' ? 'Mark the passenger as a no-show?' : 'Cancel this booking?', { ok: 'Yes', danger: true })) return;
      await post('booking.status', { id: b.id, status });
    }
    load();
  } catch (e) { toast(e.message, 'error'); load(); }
}

function startMeter(b) {
  if (ctx.meter.active) { toast('The meter is already running', 'error'); return; }
  ctx.pendingBooking = b;
  location.hash = '#/meter';
  toast('Press HIRE when the passenger is on board', 'info', 4000);
}

function moreActions(b) {
  const s = sheet('Job options', h('div.list',
    h('button.list-item', { type: 'button', onclick: async () => { s.close(); await setStatus(b, 'no_show'); } }, h('div', h('b', 'Passenger no-show'), h('small', 'Close the job as a no-show'))),
    h('button.list-item', { type: 'button', onclick: async () => {
      s.close();
      try { await post('booking.release', { id: b.id }); toast('Job released back to the open list'); load(); } catch (e) { toast(e.message, 'error'); }
    } }, h('div', h('b', 'Release job'), h('small', 'Give it back so another driver can accept it'))),
    h('button.list-item', { type: 'button', onclick: async () => { s.close(); await setStatus(b, 'cancelled'); } }, h('div', h('b', 'Cancel booking'), h('small', 'The customer asked to cancel')))));
}

async function assign(b) {
  if (!drivers) drivers = (await get('user.list')).items.filter(u => u.active);
  const sel = h('select', h('option', { value: '' }, '— Unassigned (open) —'), drivers.map(d => h('option', { value: d.id, selected: d.id === b.driver_id }, `${d.name}${d.live_status && d.live_status !== 'offline' ? ' · ' + d.live_status : ''}`)));
  const s = sheet('Assign driver', field('Driver', sel), {
    actions: [h('button.btn.primary', { type: 'button', onclick: async () => {
      try { await post('booking.assign', { id: b.id, driver_id: sel.value || null }); s.close(); toast('Booking updated', 'success'); load(); } catch (e) { toast(e.message, 'error'); }
    } }, 'Save')],
  });
}

/** New phone booking (also used from the route planner). */
export function openBookingForm(prefill = {}) {
  const pickup = placeInput({ placeholder: 'Pick-up address or postcode', value: prefill.pickup || null, dotClass: 'g', bias: () => ctx.lastFix ? [ctx.lastFix.lat, ctx.lastFix.lng] : null, onSelect: quote });
  const dropoff = placeInput({ placeholder: 'Destination (optional)', value: prefill.dropoff || null, dotClass: 'r', bias: () => ctx.lastFix ? [ctx.lastFix.lat, ctx.lastFix.lng] : null, onSelect: quote });
  const name = h('input', { required: true, autocomplete: 'off' });
  const phone = h('input', { type: 'tel', autocomplete: 'off' });
  const email = h('input', { type: 'email', autocomplete: 'off', placeholder: 'For confirmation & receipt' });
  const when = h('input', { type: 'datetime-local', value: toLocalInput(prefill.pickup_at || Date.now() + 15 * 60000), onchange: quote });
  const pax = h('input', { type: 'number', min: 1, max: 16, value: 1 });
  const bags = h('input', { type: 'number', min: 0, max: 20, value: 0 });
  const notes = h('textarea', { rows: 2, placeholder: 'e.g. flight number, door number, child seat' });
  const mine = h('input', { type: 'checkbox', checked: true });
  const quoteEl = h('div.quote-line');
  async function quote() {
    const p = pickup.get(), d = dropoff.get();
    if (!p || !d) { quoteEl.textContent = ''; return; }
    quoteEl.textContent = 'Getting a quote…';
    try {
      const q = await post('public.quote', { pickup: p, dropoff: d, pickup_at: fromLocalInput(when.value) });
      quoteEl.textContent = `${dist(q.distance_m, 1)} · ${dur(q.duration_s)} · estimate ${money(q.fare_low)}–${money(q.fare_high)} (${q.tariff.name})`;
    } catch (e) { quoteEl.textContent = e.message; }
  }
  const save = h('button.btn.primary', { type: 'button', onclick: async () => {
    if (!pickup.get() && !pickup.input.value.trim()) { toast('Enter a pick-up address', 'error'); return; }
    if (!name.value.trim()) { toast('Enter the customer name', 'error'); return; }
    busy(save, true);
    try {
      const p = pickup.get() || { label: pickup.input.value.trim() };
      const d = dropoff.get() || (dropoff.input.value.trim() ? { label: dropoff.input.value.trim() } : null);
      await post('booking.create', {
        pickup: p, dropoff: d, customer_name: name.value, customer_phone: phone.value, customer_email: email.value,
        pickup_at: fromLocalInput(when.value), passengers: pax.value, luggage: bags.value, notes: notes.value, assign_self: mine.checked,
      });
      s.close();
      toast('Booking created', 'success');
      scope = mine.checked ? 'mine' : 'open';
      if (ctx.view === 'jobs') { syncTabs(); load(); } else location.hash = '#/jobs';
    } catch (e) { toast(e.message, 'error'); busy(save, false); }
  } }, 'Create booking');
  const s = sheet('New booking', h('div.form-grid',
    h('div.field.full', h('span', 'Pick-up'), pickup.el),
    h('div.field.full', h('span', 'Destination'), dropoff.el),
    h('div.full', quoteEl),
    field('Pick-up time', when),
    field('Customer name', name), field('Phone', phone), field('Email', email),
    field('Passengers', pax), field('Luggage', bags),
    h('label.field.full', h('span', 'Notes'), notes),
    h('label.check.full', mine, h('span', 'Assign to me'))), { actions: [save], wide: true });
  if (prefill.pickup && prefill.dropoff) quote();
}

function show() { load(); }

export default { mount, show };
