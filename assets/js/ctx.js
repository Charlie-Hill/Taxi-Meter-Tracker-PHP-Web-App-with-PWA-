// Shared application state (kept in one place so views don't import each other).
import { store } from './util.js';
import { Meter } from './meter.js';
import { gps } from './gps.js';

const DEFAULT_PREFS = {
  theme: 'dark',        // dark | light | auto
  keepAwake: true,      // screen wake lock while the meter / speedo is visible or hired
  sounds: true,         // new job alerts
  speedoMax: 80,        // gauge max (mph or km/h)
  mapFollow: true,
  topPanel: 'map',      // map | speedo
};

export const ctx = {
  user: null,
  settings: {},
  config: {},
  tariffs: [],
  extras: [],
  vehicles: [],
  meter: new Meter(),
  gps,
  bus: new EventTarget(),
  prefs: { ...DEFAULT_PREFS, ...store.get('prefs', {}) },
  duty: store.get('duty', true),
  jobs: { open_jobs: 0, my_jobs: 0 },
  view: null,
  pendingBooking: null, // booking chosen in Jobs to start on the meter
  navigate(path) { location.hash = '#/' + path; },
};

export function setPref(k, v) {
  ctx.prefs[k] = v;
  store.set('prefs', ctx.prefs);
  ctx.bus.dispatchEvent(new CustomEvent('prefs', { detail: { k, v } }));
}

export function setDuty(on) {
  ctx.duty = !!on;
  store.set('duty', ctx.duty);
  ctx.bus.dispatchEvent(new Event('duty'));
}

export const isAdmin = () => ctx.user && ctx.user.role === 'admin';
export const emit = (type, detail) => ctx.bus.dispatchEvent(new CustomEvent(type, { detail }));
export const on = (type, fn) => ctx.bus.addEventListener(type, fn);
export function vehicleById(id) { return ctx.vehicles.find(v => v.id === id) || null; }
export function tariffById(id) { return ctx.tariffs.find(t => t.id === id) || null; }
