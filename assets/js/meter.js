// Taxi meter engine (UK hackney carriage style).
//
// Fare = initial charge (covers the first `initial_m` metres), then `inc_pence` for each
// further `inc_m` metres OR `inc_s` seconds - whichever accrues faster. Below the
// "change speed" (inc_m / inc_s) the meter is effectively charging for time.
//
// Implementation: progress is measured in "distance-equivalent metres". Each tick advances
// by max(distance travelled, elapsed seconds × change speed). `credit` is the prepaid
// distance remaining; when it runs out the next increment drops ("or part thereof").
import { store, uuid } from './util.js';

const KEY = 'meter';

export class Meter extends EventTarget {
  constructor() {
    super();
    this.s = store.get(KEY) || Meter.blank();
    this.tariffs = [];
  }

  static blank() {
    return {
      status: 'vacant', uuid: null, startedAt: null, endedAt: null, lastTick: null,
      tariff: null, manualTariff: false, credit: 0, fare: 0,
      distance: 0, duration: 0, waiting: 0, pendingDist: 0,
      gapTime: 0, gapDist: 0, gapSince: 0, gapResolved: false,
      extras: [], tariffLog: [], bookingId: null, booking: null,
      start: null, end: null, maxSpeed: 0, seq: 0,
    };
  }

  get status() { return this.s.status; }
  get active() { return this.s.status === 'hired' || this.s.status === 'paused'; }

  save() { store.set(KEY, this.s); }
  emit(type = 'change') { this.dispatchEvent(new Event(type)); }

  hire(tariff, { booking = null, start = null, now = Date.now() } = {}) {
    if (this.active) return;
    const s = this.s = Meter.blank();
    s.status = 'hired';
    s.uuid = uuid();
    s.startedAt = now;
    s.lastTick = now;
    s.tariff = tariff;
    s.fare = tariff.initial_pence;
    s.credit = tariff.initial_m;
    s.tariffLog = [{ id: tariff.id, name: tariff.name, code: tariff.code, at: now }];
    s.booking = booking;
    s.bookingId = booking ? booking.id : null;
    s.start = start;
    this.save();
    this.emit('hired');
    this.emit();
  }

  setTariff(t, manual = false, now = Date.now()) {
    const s = this.s;
    if (!s.tariff || s.tariff.id === t.id) { if (manual) s.manualTariff = true; return; }
    // Keep prepaid credit (already charged distance) when switching tariff.
    s.tariff = t;
    if (manual) s.manualTariff = true;
    s.tariffLog.push({ id: t.id, name: t.name, code: t.code, at: now });
    this.save();
    this.emit('tariff');
    this.emit();
  }

  /** Distance from accepted GPS movement (metres). */
  addDistance(m) {
    if (this.s.status !== 'hired' || !(m > 0)) return;
    if (this.s.gapTime > 0 && !this.s.gapResolved) this.s.gapDist += m;
    else this.s.pendingDist += m;
  }

  /** GPS reports it was interrupted (app suspended / signal lost) and moved `m` metres meanwhile. */
  addGap(m) {
    const s = this.s;
    if (s.status !== 'hired') return;
    if (s.gapTime > 0) { s.gapDist += m; s.gapResolved = true; }
    else s.pendingDist += m;
  }

  advance(adv) {
    const s = this.s, t = s.tariff;
    s.credit -= adv;
    let guard = 0;
    while (s.credit < -1e-6 && guard++ < 100000) {
      s.fare += t.inc_pence;
      s.credit += t.inc_m;
    }
  }

  tick(now = Date.now()) {
    const s = this.s;
    if (!s.lastTick) s.lastTick = now;
    const dt = (now - s.lastTick) / 1000;
    if (dt <= 0) return;
    s.lastTick = now;
    if (s.status !== 'hired') { s.pendingDist = 0; return; }
    const t = s.tariff;
    const cross = t.inc_s > 0 ? t.inc_m / t.inc_s : 0;

    if (dt > 8) {
      // The app was suspended (e.g. iPhone screen locked). Wait for GPS to tell us
      // how far we went before charging the gap, so it isn't counted twice.
      s.duration += dt;
      s.gapTime += dt;
      s.gapSince = now;
      this.save();
      return;
    }
    if (s.gapTime > 0 && !s.gapResolved && now - s.gapSince <= 20000) {
      // Still waiting for the first GPS fix after the gap: fold this tick into the gap.
      s.gapTime += dt;
      s.duration += dt;
      s.gapDist += s.pendingDist;
      s.pendingDist = 0;
      this.save();
      this.emit();
      return;
    }
    if (s.gapTime > 0) {
      const timeAdv = s.gapTime * cross;
      if (timeAdv > s.gapDist) s.waiting += s.gapTime;
      s.distance += s.gapDist;
      this.advance(Math.max(s.gapDist, timeAdv));
      s.gapTime = 0; s.gapDist = 0; s.gapResolved = false;
    }

    const d = s.pendingDist;
    s.pendingDist = 0;
    s.distance += d;
    s.duration += dt;
    const timeAdv = dt * cross;
    let adv = d;
    if (timeAdv > d) { adv = timeAdv; s.waiting += dt; }
    this.advance(adv);
    this.save();
    this.emit();
  }

  pause(now = Date.now()) {
    if (this.s.status !== 'hired') return;
    this.tick(now);
    this.s.status = 'paused';
    this.save();
    this.emit();
  }

  resume(now = Date.now()) {
    if (this.s.status !== 'paused') return;
    this.s.status = 'hired';
    this.s.lastTick = now;
    this.save();
    this.emit();
  }

  stop(end = null, now = Date.now()) {
    if (!this.active) return;
    if (this.s.status === 'hired') this.tick(now);
    const s = this.s;
    if (s.gapTime > 0) { // settle any outstanding gap
      const cross = s.tariff.inc_s > 0 ? s.tariff.inc_m / s.tariff.inc_s : 0;
      s.distance += s.gapDist;
      this.advance(Math.max(s.gapDist, s.gapTime * cross));
      s.gapTime = 0; s.gapDist = 0;
    }
    s.status = 'stopped';
    s.endedAt = now;
    s.end = end;
    this.save();
    this.emit('stopped');
    this.emit();
  }

  /** Driver pressed STOP by mistake. */
  unstop(now = Date.now()) {
    if (this.s.status !== 'stopped') return;
    this.s.status = 'hired';
    this.s.lastTick = now;
    this.s.endedAt = null;
    this.save();
    this.emit();
  }

  reset() {
    this.s = Meter.blank();
    this.save();
    this.emit('reset');
    this.emit();
  }

  setExtra(extra, delta) {
    const list = this.s.extras;
    const key = extra.id ? 'id:' + extra.id : 'name:' + extra.name + ':' + extra.amount;
    let e = list.find(x => x.key === key);
    if (!e && delta > 0) list.push(e = { key, id: extra.id || null, name: extra.name, amount: extra.amount, qty: 0 });
    if (!e) return;
    e.qty = Math.max(0, e.qty + delta);
    this.s.extras = list.filter(x => x.qty > 0);
    this.save();
    this.emit();
  }

  extrasTotal() { return this.s.extras.reduce((a, e) => a + e.amount * e.qty, 0); }

  minFareAdj() {
    const min = this.s.tariff?.min_fare_pence || 0;
    return Math.max(0, min - this.s.fare);
  }

  /** Fare shown on the meter (incl. extras). */
  total() { return this.s.fare + this.minFareAdj() + this.extrasTotal(); }

  nextSeq() { return ++this.s.seq; }
}
