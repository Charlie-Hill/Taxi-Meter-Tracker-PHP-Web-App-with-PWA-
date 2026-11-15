// GPS tracking with noise filtering, plus a route simulator for testing on a desktop.
import { haversine } from './util.js';

/**
 * Events (CustomEvent.detail):
 *  fix   {lat,lng,acc,speed,heading,alt,ts,raw}  every position (for map/speedo)
 *  move  {d, fix}                               accepted movement in metres
 *  gap   {d, dt, from, to}                      resumed after a long interruption
 *  error {code, message}
 */
export class Gps extends EventTarget {
  constructor() {
    super();
    this.maxAcc = 50;
    this.watchId = null;
    this.simTimer = null;
    this.last = null;        // last accepted point (for distance)
    this.lastFix = null;     // last raw fix
    this.speed = null;       // smoothed m/s
    this.heading = null;
    this.permission = 'unknown';
  }

  get running() { return this.watchId !== null || this.simTimer !== null; }
  get simulating() { return this.simTimer !== null; }

  start() {
    if (this.running) return;
    if (!('geolocation' in navigator)) {
      this.fire('error', { code: 0, message: 'This device does not support GPS location.' });
      return;
    }
    this.watchId = navigator.geolocation.watchPosition(
      p => this.handle({
        lat: p.coords.latitude, lng: p.coords.longitude, acc: p.coords.accuracy,
        speed: p.coords.speed, heading: p.coords.heading, alt: p.coords.altitude, ts: p.timestamp || Date.now(),
      }),
      e => {
        this.permission = e.code === 1 ? 'denied' : this.permission;
        const msg = e.code === 1
          ? 'Location permission is off. On iPhone: Settings → Privacy & Security → Location Services → Safari Websites → While Using.'
          : e.code === 3 ? 'Waiting for a GPS signal…' : 'GPS is unavailable right now.';
        this.fire('error', { code: e.code, message: msg });
      },
      { enableHighAccuracy: true, maximumAge: 0, timeout: 30000 },
    );
  }

  stop() {
    if (this.watchId !== null) navigator.geolocation.clearWatch(this.watchId);
    this.watchId = null;
    this.stopSim();
  }

  /** Forget the distance anchor (call when a new trip starts). */
  resetAnchor() { this.last = this.lastFix && this.lastFix.acc <= this.maxAcc ? { ...this.lastFix } : null; }

  fire(type, detail) { this.dispatchEvent(new CustomEvent(type, { detail })); }

  handle(f) {
    this.permission = 'granted';
    const prev = this.lastFix;
    // Speed: prefer the device's Doppler speed; fall back to position delta.
    let v = f.speed != null && f.speed >= 0 ? f.speed : null;
    if (v == null && prev) {
      const dt = (f.ts - prev.ts) / 1000;
      if (dt > 0.5 && dt < 10) v = haversine([prev.lat, prev.lng], [f.lat, f.lng]) / dt;
    }
    if (v != null) this.speed = this.speed == null ? v : this.speed * 0.4 + v * 0.6;
    if (v != null && v < 0.4) this.speed = 0;
    if (f.heading != null && !isNaN(f.heading) && (v == null || v > 1)) this.heading = f.heading;
    f.speedSmoothed = this.speed;
    f.headingSmoothed = this.heading;
    this.lastFix = f;
    this.fire('fix', f);

    if (f.acc > this.maxAcc) return; // too inaccurate to measure distance
    const a = this.last;
    if (!a) { this.last = { ...f }; return; }
    const d = haversine([a.lat, a.lng], [f.lat, f.lng]);
    const dt = (f.ts - a.ts) / 1000;
    if (dt <= 0) return;

    if (dt > 15) {
      // Interrupted (screen locked / tunnel). Report the straight-line gap separately.
      this.last = { ...f };
      this.fire('gap', { d: d > Math.max(25, f.acc) ? d : 0, dt, from: [a.lat, a.lng], to: [f.lat, f.lng] });
      return;
    }
    if (d / dt > 70) return; // >156 mph: a GPS jump, ignore
    const stationary = f.speed != null && f.speed >= 0 && f.speed < 0.5;
    const threshold = Math.max(4, Math.min(f.acc, a.acc || f.acc) * 0.5);
    if (stationary && d < Math.max(15, f.acc)) return; // jitter while parked
    if (d < threshold) return;                          // wait until we've clearly moved
    this.last = { ...f };
    this.fire('move', { d, fix: f });
  }

  /* --------------------------------------------------------- Simulator */
  /**
   * Drive along `path` ([[lat,lng],...]) at realistic urban speeds with stops,
   * emitting fixes every second. For demos and testing without a real car.
   */
  simulate(path, { speedMph = 28 } = {}) {
    this.stop();
    if (!path || path.length < 2) return;
    let seg = 0, along = 0, v = 0, stopFor = 0;
    const vmax = speedMph * 0.44704;
    this.last = null; this.lastFix = null; this.speed = null;
    const step = () => {
      if (seg >= path.length - 1) { this.stopSim(); this.fire('sim-end', {}); return; }
      if (stopFor > 0) { stopFor--; v = 0; }
      else {
        if (Math.random() < 0.012) stopFor = 5 + Math.floor(Math.random() * 25); // lights/traffic
        const target = vmax * (0.6 + Math.random() * 0.5);
        v += Math.max(-3, Math.min(2, target - v));
        v = Math.max(0, v);
      }
      let remaining = v;
      while (remaining > 0 && seg < path.length - 1) {
        const segLen = haversine(path[seg], path[seg + 1]);
        if (along + remaining < segLen) { along += remaining; remaining = 0; }
        else { remaining -= segLen - along; along = 0; seg++; }
      }
      const a = path[Math.min(seg, path.length - 1)], b = path[Math.min(seg + 1, path.length - 1)];
      const segLen = haversine(a, b) || 1;
      const k = Math.min(1, along / segLen);
      const lat = a[0] + (b[0] - a[0]) * k, lng = a[1] + (b[1] - a[1]) * k;
      const heading = (Math.atan2((b[1] - a[1]) * Math.cos(a[0] * Math.PI / 180), b[0] - a[0]) * 180 / Math.PI + 360) % 360;
      this.handle({ lat, lng, acc: 5 + Math.random() * 4, speed: v, heading, alt: 60, ts: Date.now() });
    };
    this.simTimer = setInterval(step, 1000);
    step();
  }

  stopSim() {
    if (this.simTimer) clearInterval(this.simTimer);
    this.simTimer = null;
  }
}

export const gps = new Gps();
