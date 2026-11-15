// Connects GPS -> meter -> trip recording, and syncs trips to the server via the outbox.
import { ctx, emit } from './ctx.js';
import { outbox, post, get } from './api.js';
import { store, haversine, toast } from './util.js';
import { pickTariff, tariffCtx } from './tariff.js';

const meter = ctx.meter;
const gps = ctx.gps;

// Unsynced points and the full track of the current trip (survive reloads).
let pending = store.get('trip.pending', []);
let track = store.get('trip.track', []);
let lastRec = null;
let lastFlush = Date.now();

function persist() {
  store.set('trip.pending', pending);
  store.set('trip.track', track);
}

export function currentTrack() { return track; }

function record(fix, force = false) {
  if (meter.status !== 'hired' && !force) return;
  const now = fix.ts || Date.now();
  if (!force && lastRec) {
    const d = haversine([lastRec.lat, lastRec.lng], [fix.lat, fix.lng]);
    if (now - lastRec.ts < 3000 && d < 30) return;
  }
  lastRec = { lat: fix.lat, lng: fix.lng, ts: now };
  const seq = meter.nextSeq();
  pending.push([seq, +fix.lat.toFixed(6), +fix.lng.toFixed(6), now, fix.speed != null ? +(+fix.speed).toFixed(1) : null, fix.acc != null ? Math.round(fix.acc) : null]);
  track.push([fix.lat, fix.lng]);
  persist();
  emit('track', track);
}

function flushPoints(force = false) {
  if (!meter.s.uuid || !pending.length) return;
  if (!force && pending.length < 10 && Date.now() - lastFlush < 30000) return;
  const batch = pending.splice(0, 1500);
  outbox.add('trip.points', { uuid: meter.s.uuid, points: batch }).catch(() => {});
  lastFlush = Date.now();
  persist();
}

/* ------------------------------------------------------------ GPS wiring */
gps.addEventListener('move', e => {
  if (meter.status === 'hired') {
    meter.addDistance(e.detail.d);
    record(e.detail.fix);
  }
});

gps.addEventListener('gap', async e => {
  if (meter.status !== 'hired') return;
  const { d, from, to } = e.detail;
  meter.addGap(d);
  record({ lat: to[0], lng: to[1], ts: Date.now(), acc: null, speed: null }, true);
  // Straight lines under-measure real roads: ask the router for the road distance.
  if (d > 300 && navigator.onLine) {
    try {
      const r = await post('geo.route', { points: [from, to] });
      const extra = r.distance_m - d;
      if (extra > 0 && r.distance_m < d * 2.5) meter.addDistance(extra);
    } catch { /* keep straight-line distance */ }
  }
});

gps.addEventListener('fix', e => {
  ctx.lastFix = e.detail;
  const v = e.detail.speedSmoothed;
  if (meter.active && v != null && v > (meter.s.maxSpeed || 0)) meter.s.maxSpeed = v;
});

/* ------------------------------------------------------------ Meter clock */
let lastTariffCheck = 0;
setInterval(() => {
  if (!meter.active) return;
  meter.tick();
  const now = Date.now();
  if (now - lastTariffCheck > 20000) {
    lastTariffCheck = now;
    if (ctx.settings.tariff_mode === 'auto' && !meter.s.manualTariff && meter.status === 'hired') {
      const t = pickTariff(ctx.tariffs, now, tariffCtx(ctx.settings));
      if (t && meter.s.tariff && t.id !== meter.s.tariff.id) {
        meter.setTariff(t, false, now);
        toast(`Tariff changed to ${t.name}`, 'info');
      }
    }
    flushPoints();
  }
}, 1000);

/* --------------------------------------------------------------- Actions */
async function reverse(lat, lng) {
  try {
    const r = await get('geo.reverse', { lat, lng });
    return [r.label, r.sub && !r.label.includes(r.postcode || '~') ? r.postcode : null].filter(Boolean).join(', ');
  } catch { return null; }
}

export function startTrip({ tariff, booking = null } = {}) {
  const t = tariff || pickTariff(ctx.tariffs, Date.now(), tariffCtx(ctx.settings));
  if (!t) { toast('No tariffs are set up. Ask your administrator.', 'error'); return; }
  const f = ctx.lastFix && Date.now() - ctx.lastFix.ts < 60000 ? ctx.lastFix : null;
  const start = f ? { lat: f.lat, lng: f.lng, address: booking?.pickup?.label || null } : (booking?.pickup?.lat ? { lat: booking.pickup.lat, lng: booking.pickup.lng, address: booking.pickup.label } : null);
  meter.hire(t, { booking, start });
  pending = []; track = []; lastRec = null;
  gps.resetAnchor();
  if (f) record(f, true);
  persist();
  const s = meter.s;
  outbox.add('trip.start', {
    uuid: s.uuid, started_at: s.startedAt, booking_id: s.bookingId, vehicle_id: ctx.user.vehicle_id,
    start_lat: start?.lat, start_lng: start?.lng, start_address: start?.address,
    tariff_log: s.tariffLog,
  }).catch(() => {});
  if (start && !start.address) reverse(start.lat, start.lng).then(a => { if (a && meter.s.start) { meter.s.start.address = a; meter.save(); emit('addresses'); } });
  if (booking) ctx.pendingBooking = null;
}

export function stopTrip() {
  const f = ctx.lastFix && Date.now() - ctx.lastFix.ts < 60000 ? ctx.lastFix : null;
  if (f && meter.status === 'hired') record(f, true);
  const end = f ? { lat: f.lat, lng: f.lng, address: null } : null;
  meter.stop(end);
  if (end) reverse(end.lat, end.lng).then(a => { if (a && meter.s.end) { meter.s.end.address = a; meter.save(); emit('addresses'); } });
  if (!meter.s.start?.address && meter.s.start) reverse(meter.s.start.lat, meter.s.start.lng).then(a => { if (a) { meter.s.start.address = a; meter.save(); emit('addresses'); } });
  flushPoints(true);
}

/**
 * Complete the trip with payment details. Resolves with the server result, or
 * {offline:true} if it has been queued to sync later.
 */
export async function finishTrip(pay) {
  const s = meter.s;
  flushPoints(true);
  const payload = {
    uuid: s.uuid, started_at: s.startedAt, ended_at: s.endedAt || Date.now(),
    booking_id: s.bookingId, vehicle_id: ctx.user.vehicle_id,
    start_lat: s.start?.lat, start_lng: s.start?.lng, start_address: pay.start_address ?? s.start?.address,
    end_lat: s.end?.lat, end_lng: s.end?.lng, end_address: pay.end_address ?? s.end?.address,
    distance_m: Math.round(s.distance), duration_s: Math.round(s.duration), waiting_s: Math.round(s.waiting),
    tariff_log: s.tariffLog.map(({ id, name, code, at }) => ({ id, name, code, at })),
    fare_pence: s.fare, min_fare_adj_pence: meter.minFareAdj(),
    extras: s.extras.map(e => ({ name: e.name, amount: e.amount, qty: e.qty })),
    tip_pence: pay.tip_pence || 0, discount_pence: pay.discount_pence || 0,
    payment_method: pay.payment_method, passenger_name: pay.passenger_name, passenger_email: pay.passenger_email,
    passenger_phone: pay.passenger_phone, notes: pay.notes,
  };
  const p = outbox.add('trip.finish', payload);
  const snapshot = { ...payload, total_pence: meter.total() + payload.tip_pence - payload.discount_pence, track: [...track] };
  meter.reset();
  pending = []; track = []; lastRec = null; persist();
  emit('trip-finished');
  // Wait briefly for the server; if offline the outbox keeps it safe.
  const timeout = new Promise(r => setTimeout(() => r({ offline: true }), 12000));
  const res = await Promise.race([p.then(r => ({ ...r, offline: false })), timeout]);
  return { ...res, snapshot, pendingPromise: p };
}

export function cancelTrip() {
  const uuid = meter.s.uuid;
  if (uuid) outbox.add('trip.cancel', { uuid }).catch(() => {});
  meter.reset();
  pending = []; track = []; lastRec = null; persist();
}
