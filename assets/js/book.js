// Public booking + live tracking page (book.html). No login needed.
/* global L */
import { h, icon, money, dist, dur, toast, clear, store, toLocalInput, fromLocalInput, dateTime, busy, confirmDialog, setDistanceUnit, timeOnly, fill } from './util.js';
import { get, post } from './api.js';
import { createMap, routeLine, pinIcon, carIcon, setCarHeading, fit, setTileConfig, track } from './map.js';
import { placeInput } from './search.js';

const root = document.getElementById('book');
let cfg = null, map = null, layer = null, pollTimer = null;

function bias() { if (!map) return null; const c = map.getCenter(); return [c.lat, c.lng]; }

function shell(content) {
  fill(root, 
    h('header.pub-head',
      h('a.pub-brand', { href: 'book.html' }, h('div.taxi-sign.sm', 'TAXI'), h('b', cfg.company_name)),
      cfg.company_phone ? h('a.btn.sm', { href: 'tel:' + cfg.company_phone.replace(/\s/g, '') }, icon('phone', 16), h('span', cfg.company_phone)) : null),
    h('div.pub-wrap', h('div.pub-map', { id: 'pubmap' }), h('div.pub-panel', content)),
    h('footer.pub-foot', [cfg.licence_type, cfg.licensing_authority ? 'Licensed by ' + cfg.licensing_authority : null].filter(Boolean).join(' · '), h('br'), 'Map data © OpenStreetMap contributors'));
  if (map) { map.remove(); map = null; }
  map = track(createMap(document.getElementById('pubmap'), { center: cfg.default_center, zoom: 12 }));
  layer = L.featureGroup().addTo(map);
}

/* ---------------------------------------------------------------- Booking */
function bookingForm() {
  let quoteData = null;
  const quoteEl = h('div.quote-box', { hidden: true });
  const locate = box => {
    if (!navigator.geolocation) { toast('Location is not available on this device', 'error'); return; }
    toast('Finding your location…');
    navigator.geolocation.getCurrentPosition(async p => {
      const { latitude: lat, longitude: lng } = p.coords;
      box.set({ label: 'My location', lat, lng });
      update();
      try { const r = await get('geo.reverse', { lat, lng }); box.set({ label: r.label + (r.postcode && !r.label.includes(r.postcode) ? ', ' + r.postcode : ''), lat, lng }); } catch { /* keep */ }
    }, () => toast('Could not get your location. Please type your address.', 'error'), { enableHighAccuracy: true, timeout: 15000 });
  };
  const pickup = placeInput({ placeholder: 'Pick-up address or postcode', dotClass: 'g', bias, onSelect: update, extras: [{ label: 'Use my current location', icon: 'locate', onClick: () => locate(pickup) }] });
  const dropoff = placeInput({ placeholder: 'Where to?', dotClass: 'r', bias, onSelect: update });
  const whenMode = h('div.seg',
    h('button.on', { type: 'button', onclick: e => setWhen('now', e.currentTarget) }, 'Now'),
    h('button', { type: 'button', onclick: e => setWhen('later', e.currentTarget) }, 'Later'));
  const when = h('input', { type: 'datetime-local', hidden: true, value: toLocalInput(Date.now() + 3600000), min: toLocalInput(Date.now()), onchange: update });
  let mode = 'now';
  function setWhen(m, btn) { mode = m; whenMode.querySelectorAll('button').forEach(b => b.classList.toggle('on', b === btn)); when.hidden = m !== 'later'; update(); }
  const name = h('input', { name: 'customer_name', autocomplete: 'name', required: true });
  const phone = h('input', { name: 'customer_phone', type: 'tel', autocomplete: 'tel', required: true, placeholder: '07…' });
  const email = h('input', { name: 'customer_email', type: 'email', autocomplete: 'email', placeholder: 'For confirmation & receipt (optional)' });
  const pax = h('select', [1, 2, 3, 4, 5, 6, 7, 8].map(n => h('option', { value: n }, n)));
  const bags = h('select', [0, 1, 2, 3, 4, 5, 6].map(n => h('option', { value: n }, n)));
  const notes = h('textarea', { rows: 2, maxlength: 500, placeholder: 'Flight number, house name, child seat…' });
  const honey = h('input', { name: 'website', tabindex: -1, autocomplete: 'off' });
  const submit = h('button.btn.primary.block.big', { type: 'submit' }, 'Book taxi');
  const saved = store.get('myBookings', []);

  const pickAt = () => mode === 'now' ? Date.now() : fromLocalInput(when.value);

  async function update() {
    layer.clearLayers();
    const p = pickup.get(), d = dropoff.get();
    if (p) layer.addLayer(L.marker([p.lat, p.lng], { icon: pinIcon('start', 'A') }));
    if (d) layer.addLayer(L.marker([d.lat, d.lng], { icon: pinIcon('end', 'B') }));
    if (p || d) fit(map, layer, 50);
    if (!p || !d) { quoteEl.hidden = true; quoteData = null; return; }
    quoteEl.hidden = false;
    fill(quoteEl, h('div.skeleton'));
    try {
      const q = quoteData = await post('public.quote', { pickup: p, dropoff: d, pickup_at: pickAt() });
      layer.addLayer(routeLine(q.polyline));
      fit(map, layer, 50);
      fill(quoteEl, 
        h('div.quote-main', h('small', 'Estimated fare'), h('b', q.fare_low === q.fare_high ? money(q.fare_low) : `${money(q.fare_low)} – ${money(q.fare_high)}`)),
        h('div.quote-sub', `${dist(q.distance_m, 1)} · about ${dur(q.duration_s)} · ${q.tariff.name}`),
        h('small.muted', 'Metered fare; the final price depends on the route and traffic.'));
    } catch (e) { fill(quoteEl, h('p.form-error', e.message)); }
  }

  const form = h('form.book-form', {
    onsubmit: async e => {
      e.preventDefault();
      const p = pickup.get();
      if (!p) { toast('Choose your pick-up from the list, or use your location', 'error'); pickup.focus(); return; }
      busy(submit, true, 'Booking…');
      try {
        const r = await post('public.book', {
          pickup: p, dropoff: dropoff.get(), pickup_at: pickAt(), customer_name: name.value, customer_phone: phone.value,
          customer_email: email.value, passengers: pax.value, luggage: bags.value, notes: notes.value, website: honey.value,
        });
        const list = store.get('myBookings', []);
        list.unshift({ t: r.token, at: Date.now(), label: p.label });
        store.set('myBookings', list.slice(0, 10));
        store.set('customer', { name: name.value, phone: phone.value, email: email.value });
        location.hash = '#t=' + r.token;
      } catch (ex) { toast(ex.message, 'error', 6000); busy(submit, false); }
    },
  },
  h('h1', 'Book a taxi'),
  cfg.booking_notice_text ? h('p.notice', cfg.booking_notice_text) : null,
  h('div.stack', pickup.el, dropoff.el),
  quoteEl,
  h('div.field', h('span', 'When'), whenMode, when),
  h('div.form-grid',
    h('label.field', h('span', 'Passengers'), pax),
    h('label.field', h('span', 'Large bags'), bags),
    h('label.field.full', h('span', 'Your name'), name),
    h('label.field', h('span', 'Mobile number'), phone),
    h('label.field', h('span', 'Email'), email),
    h('label.field.full', h('span', 'Notes for the driver'), notes)),
  h('label.hp', { 'aria-hidden': 'true' }, 'Leave empty', honey),
  submit,
  saved.length ? h('div.my-bookings', h('h3', 'Your recent bookings'), saved.map(b => h('a.list-item', { href: '#t=' + b.t }, h('div', h('b', b.label), h('small', dateTime(b.at))), icon('chevron', 18)))) : null);

  const c = store.get('customer');
  if (c) { name.value = c.name || ''; phone.value = c.phone || ''; email.value = c.email || ''; }
  if (!cfg.booking_enabled) {
    return h('div', h('h1', 'Online booking is closed'), h('p', 'Please call us to book.'), cfg.company_phone ? h('a.btn.primary.block.big', { href: 'tel:' + cfg.company_phone.replace(/\s/g, '') }, icon('phone'), h('span', 'Call ' + cfg.company_phone)) : null);
  }
  return form;
}

/* --------------------------------------------------------------- Tracking */
const STEPS = [['pending', 'Requested'], ['accepted', 'Driver assigned'], ['en_route', 'On the way'], ['arrived', 'Arrived'], ['on_trip', 'On your journey'], ['completed', 'Complete']];

function trackingView(token) {
  const panel = h('div.track');
  shell(panel);
  let carMarker = null, drawnRoute = false;
  async function poll() {
    let b;
    try { b = await get('public.track', { t: token }); }
    catch (e) {
      if (e.status === 404) { clearInterval(pollTimer); fill(panel, h('h1', 'Booking not found'), h('a.btn', { href: 'book.html' }, 'Make a new booking')); }
      return;
    }
    const idx = STEPS.findIndex(s => s[0] === b.status);
    const ended = ['completed', 'cancelled', 'no_show', 'rejected'].includes(b.status);
    fill(panel, 
      h('div.track-status.' + b.status, h('small', 'Booking for ' + b.customer_name), h('h1', b.status_label),
        b.eta_s != null && ['accepted', 'en_route'].includes(b.status) ? h('p.eta', `Arriving in about ${Math.max(1, Math.round(b.eta_s / 60))} min`) : null,
        b.eta_s != null && b.status === 'on_trip' ? h('p.eta', `About ${Math.max(1, Math.round(b.eta_s / 60))} min to your destination`) : null),
      idx >= 0 ? h('ol.steps-line', STEPS.map((s, i) => h('li' + (i < idx ? '.done' : i === idx ? '.now' : ''), s[1]))) : null,
      b.vehicle ? h('div.vehicle-card',
        h('div', h('small', 'Your driver'), h('b', b.driver_name || 'Assigned'), h('span', b.vehicle.desc)),
        h('div.plate', b.vehicle.reg)) : null,
      h('div.legs',
        h('div.leg', h('i.dot.g'), h('div', h('small', 'Pick-up · ' + dateTime(b.pickup_at)), h('b', b.pickup.label))),
        b.dropoff.label ? h('div.leg', h('i.dot.r'), h('div', h('small', 'Destination'), h('b', b.dropoff.label))) : null),
      b.quote_pence ? h('p.muted', `Estimated fare ${b.quote_high_pence && b.quote_high_pence !== b.quote_pence ? `${money(b.quote_pence)} – ${money(b.quote_high_pence)}` : money(b.quote_pence)}`) : null,
      b.receipt_url ? h('a.btn.primary.block', { href: b.receipt_url, target: '_blank', rel: 'noopener' }, icon('pdf'), h('span', 'View receipt (PDF)')) : null,
      h('div.row.track-actions',
        b.company_phone ? h('a.btn', { href: 'tel:' + b.company_phone.replace(/\s/g, '') }, icon('phone', 18), h('span', 'Call us')) : null,
        b.can_cancel ? h('button.btn.ghost', { type: 'button', onclick: async () => {
          if (!await confirmDialog('Cancel this booking?', { ok: 'Cancel booking', cancel: 'Keep it', danger: true })) return;
          try { await post('public.cancel', { t: token }); poll(); } catch (e) { toast(e.message, 'error'); }
        } }, 'Cancel booking') : null,
        h('a.btn.ghost', { href: 'book.html' }, 'New booking')),
      h('p.muted.small', ended ? '' : `Updated ${timeOnly(Date.now())} · this page refreshes automatically`));

    // Map
    if (!drawnRoute) {
      layer.clearLayers();
      if (b.pickup.lat != null) layer.addLayer(L.marker([b.pickup.lat, b.pickup.lng], { icon: pinIcon('start', 'A') }));
      if (b.dropoff.lat != null) layer.addLayer(L.marker([b.dropoff.lat, b.dropoff.lng], { icon: pinIcon('end', 'B') }));
      if (b.polyline) layer.addLayer(routeLine(b.polyline));
      fit(map, layer, 50);
      drawnRoute = true;
    }
    if (b.driver && !ended) {
      const ll = [b.driver.lat, b.driver.lng];
      if (!carMarker) { carMarker = L.marker(ll, { icon: carIcon(), zIndexOffset: 1000 }).addTo(map); fit(map, [ll, [b.pickup.lat, b.pickup.lng]], 60); }
      else carMarker.setLatLng(ll);
      setCarHeading(carMarker, b.driver.heading);
    } else if (carMarker) { map.removeLayer(carMarker); carMarker = null; }
    if (ended) clearInterval(pollTimer);
  }
  clearInterval(pollTimer);
  poll();
  pollTimer = setInterval(() => { if (!document.hidden) poll(); }, 8000);
}

function route() {
  const m = location.hash.match(/t=([a-f0-9]{32})/);
  clearInterval(pollTimer);
  if (m) trackingView(m[1]);
  else { const f = bookingForm(); shell(f); }
}

(async function init() {
  try {
    cfg = await get('config');
  } catch (e) {
    fill(root, h('div.pub-error', h('h1', 'Sorry'), h('p', e.message)));
    return;
  }
  document.title = `Book a taxi · ${cfg.company_name}`;
  setDistanceUnit(cfg.distance_unit);
  setTileConfig(cfg.tiles);
  window.addEventListener('hashchange', route);
  route();
})();
