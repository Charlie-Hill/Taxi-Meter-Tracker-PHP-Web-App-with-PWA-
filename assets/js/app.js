// Driver/operator app entry point: auth, shell, router, background services.
import { h, $, icon, toast, clear, store, setDistanceUnit, beep, vibrate, busy, isIOS, isStandalone } from './util.js';
import { get, post, setToken, getToken, events, outbox } from './api.js';
import { ctx, setPref, isAdmin } from './ctx.js';
import { setTileConfig, rethemeAll } from './map.js';
import './trip.js';
import MeterView from './views/meter.js';
import JobsView from './views/jobs.js';
import RoutesView from './views/routes.js';
import TripsView from './views/trips.js';
import ReportsView from './views/reports.js';
import MoreView from './views/more.js';

const VIEWS = {
  meter: { label: 'Meter', icon: 'meter', view: MeterView },
  jobs: { label: 'Jobs', icon: 'jobs', view: JobsView },
  routes: { label: 'Routes', icon: 'routes', view: RoutesView },
  trips: { label: 'Trips', icon: 'trips', view: TripsView },
  reports: { label: 'Reports', icon: 'reports', view: ReportsView, desktopOnly: true },
  more: { label: 'More', icon: 'more', view: MoreView },
};

const root = $('#app');
const mounted = {};
let current = null;

/* ------------------------------------------------------------------ Theme */
export function applyThemePref() {
  const t = ctx.prefs.theme;
  document.documentElement.dataset.theme = t === 'auto' ? '' : t;
  const dark = t === 'dark' || (t === 'auto' && matchMedia('(prefers-color-scheme: dark)').matches);
  document.querySelector('meta[name=theme-color]')?.setAttribute('content', dark ? '#0b0d10' : '#ffffff');
  rethemeAll();
}
ctx.bus.addEventListener('prefs', e => { if (e.detail.k === 'theme') applyThemePref(); });
applyThemePref();

/* ------------------------------------------------------------------ Login */
function loginScreen(msg) {
  clear(root);
  const email = h('input', { type: 'email', name: 'email', autocomplete: 'username', required: true, placeholder: 'you@example.co.uk', value: store.get('lastEmail', '') });
  const pass = h('input', { type: 'password', name: 'password', autocomplete: 'current-password', required: true, placeholder: 'Password' });
  const btn = h('button.btn.primary.block', { type: 'submit' }, 'Sign in');
  const err = h('p.form-error', msg || '');
  const form = h('form.login-card', {
    onsubmit: async e => {
      e.preventDefault();
      err.textContent = '';
      busy(btn, true, 'Signing in…');
      try {
        const r = await post('auth.login', { email: email.value, password: pass.value });
        store.set('lastEmail', email.value);
        setToken(r.token);
        await boot();
      } catch (ex) {
        err.textContent = ex.message;
        busy(btn, false);
      }
    },
  },
  h('div.login-logo', h('div.taxi-sign', 'TAXI')),
  h('h1', 'Sign in'),
  h('p.muted', 'Driver & operator app'),
  h('label.field', h('span', 'Email'), email),
  h('label.field', h('span', 'Password'), pass),
  err, btn,
  isIOS() && !isStandalone() ? h('p.hint', 'Tip: tap Share → “Add to Home Screen” to install the app on your iPhone.') : null);
  root.append(h('div.login-wrap', form));
}

/* ------------------------------------------------------------------ Shell */
function buildShell() {
  clear(root);
  const nav = h('nav.nav', { 'aria-label': 'Main' },
    h('div.nav-brand', h('div.taxi-sign.sm', 'TAXI'), h('span', ctx.config.company_name || 'Taxi Meter')),
    Object.entries(VIEWS).map(([id, v]) => h('a.nav-item' + (v.desktopOnly ? '.desktop-only' : ''), { href: '#/' + id, 'data-view': id },
      icon(v.icon), h('span', v.label), h('i.badge', { hidden: true }))),
    h('div.nav-foot', h('div.nav-user', icon('user', 18), h('span', ctx.user.name))));
  const banner = h('div.netbar', { hidden: true });
  const main = h('main.main', banner);
  root.append(h('div.shell', nav, main));
  for (const id of Object.keys(VIEWS)) {
    const sec = h('section.view', { 'data-view': id, hidden: true });
    main.append(sec);
    mounted[id] = { el: sec, ready: false };
  }
  updateBadges();
  updateNetbar();
}

function updateBadges() {
  const set = (id, n) => {
    const b = root.querySelector(`.nav-item[data-view="${id}"] .badge`);
    if (!b) return;
    b.hidden = !n;
    b.textContent = n > 9 ? '9+' : String(n || '');
  };
  set('jobs', (ctx.jobs.open_jobs || 0) + (ctx.jobs.my_jobs || 0));
}

function updateNetbar() {
  const bar = root.querySelector('.netbar');
  if (!bar) return;
  const n = outbox.pending();
  const off = !navigator.onLine || offlineHint;
  bar.hidden = !off && !n;
  clear(bar);
  if (off) bar.append(icon('wifiOff', 16), h('span', n ? `Offline – ${n} update${n > 1 ? 's' : ''} saved, will sync automatically` : 'Offline – the meter keeps working'));
  else if (n) bar.append(icon('refresh', 16), h('span', `Syncing ${n} update${n > 1 ? 's' : ''}…`));
  bar.classList.toggle('warn', off);
}
let offlineHint = false;
events.addEventListener('outbox', updateNetbar);
events.addEventListener('online', e => { offlineHint = !e.detail; updateNetbar(); });
events.addEventListener('outbox-error', e => toast(`Could not save (${e.detail.error})`, 'error', 6000));
window.addEventListener('online', updateNetbar);
window.addEventListener('offline', updateNetbar);

/* ----------------------------------------------------------------- Router */
function route() {
  if (!ctx.user) return;
  const parts = (location.hash.replace(/^#\/?/, '') || 'meter').split('/');
  let id = parts[0];
  if (!VIEWS[id]) id = 'meter';
  const m = mounted[id];
  if (!m) return;
  if (current && current !== id) {
    mounted[current].el.hidden = true;
    VIEWS[current].view.hide?.();
  }
  if (!m.ready) { VIEWS[id].view.mount(m.el); m.ready = true; }
  m.el.hidden = false;
  current = id;
  ctx.view = id;
  root.querySelectorAll('.nav-item').forEach(a => a.classList.toggle('active', a.dataset.view === id || (id === 'reports' && a.dataset.view === 'more' && innerWidth < 900)));
  VIEWS[id].view.show?.(parts.slice(1));
  document.body.dataset.view = id;
  wakeLock();
}
window.addEventListener('hashchange', route);

/* ------------------------------------------------------ Background services */
let pingTimer = null;
let lastSig = null;
async function ping() {
  if (!ctx.user || document.hidden) return;
  const f = ctx.lastFix && Date.now() - ctx.lastFix.ts < 60000 ? ctx.lastFix : null;
  const status = ctx.meter.active || ctx.meter.status === 'stopped' ? 'busy' : ctx.duty ? 'available' : 'offline';
  try {
    const r = await post('driver.ping', {
      status,
      lat: f && ctx.duty ? f.lat : null, lng: f && ctx.duty ? f.lng : null,
      heading: f ? f.headingSmoothed : null, speed: f ? f.speedSmoothed : null, acc: f ? f.acc : null,
    });
    const seen = store.get('seenJob', 0);
    if (r.newest_open_id && r.newest_open_id > seen) {
      store.set('seenJob', r.newest_open_id);
      if (seen && ctx.duty) {
        toast('New job available', 'info', 6000);
        if (ctx.prefs.sounds) { beep(988, 140, 3); vibrate([200, 100, 200]); }
        ctx.bus.dispatchEvent(new Event('jobs-changed'));
      }
    }
    if (lastSig !== null && r.my_sig !== lastSig) ctx.bus.dispatchEvent(new Event('jobs-changed'));
    lastSig = r.my_sig;
    ctx.jobs = r;
    updateBadges();
  } catch { /* offline: try again later */ }
}

let lock = null;
async function wakeLock() {
  const want = ctx.prefs.keepAwake && !document.hidden && (ctx.meter.active || ctx.view === 'meter');
  try {
    if (want && !lock && 'wakeLock' in navigator) {
      lock = await navigator.wakeLock.request('screen');
      lock.addEventListener('release', () => { lock = null; });
    } else if (!want && lock) {
      await lock.release();
      lock = null;
    }
  } catch { lock = null; }
}
document.addEventListener('visibilitychange', () => { wakeLock(); if (!document.hidden) ping(); });
ctx.meter.addEventListener('hired', wakeLock);
ctx.meter.addEventListener('reset', wakeLock);
ctx.bus.addEventListener('prefs', wakeLock);
ctx.bus.addEventListener('duty', ping);

/* ------------------------------------------------------------------- Boot */
export async function refreshBootstrap() {
  const d = await get('bootstrap');
  Object.assign(ctx, { user: d.user, config: d.config, settings: d.settings, tariffs: d.tariffs, extras: d.extras, vehicles: d.vehicles });
  setDistanceUnit(d.config.distance_unit);
  setTileConfig(d.config.tiles);
  ctx.gps.maxAcc = +d.settings.gps_max_accuracy || 50;
  store.set('boot', d);
  return d;
}
ctx.refreshBootstrap = refreshBootstrap;

async function boot() {
  if (!getToken()) return loginScreen();
  try {
    await refreshBootstrap();
  } catch (e) {
    if (e.status === 401) { setToken(null); return loginScreen(); }
    // Offline start: use the last known configuration so the meter still works.
    const cached = store.get('boot');
    if (!cached) return loginScreen(e.message);
    Object.assign(ctx, { user: cached.user, config: cached.config, settings: cached.settings, tariffs: cached.tariffs, extras: cached.extras, vehicles: cached.vehicles });
    setDistanceUnit(cached.config.distance_unit);
    setTileConfig(cached.config.tiles);
    offlineHint = true;
  }
  buildShell();
  ctx.gps.start();
  ctx.gps.addEventListener('sim-end', () => { toast('Simulation finished'); ctx.gps.start(); });
  route();
  clearInterval(pingTimer);
  ping();
  pingTimer = setInterval(ping, 15000);
  outbox.flush();
}

export async function logout() {
  if (ctx.meter.active) { toast('Stop the meter before signing out.', 'error'); return; }
  try { await post('auth.logout'); } catch { /* ignore */ }
  setToken(null);
  store.del('boot');
  ctx.user = null;
  ctx.gps.stop();
  location.hash = '';
  location.reload();
}
ctx.logout = logout;
ctx.isAdmin = isAdmin;
ctx.setPref = setPref;

events.addEventListener('auth-lost', () => {
  if (ctx.meter.active) { toast('Session expired – sign in again after this trip.', 'error', 8000); return; }
  setToken(null);
  loginScreen('Your session has expired. Please sign in again.');
});

if ('serviceWorker' in navigator) {
  window.addEventListener('load', () => navigator.serviceWorker.register('sw.js').catch(() => {}));
  navigator.serviceWorker.addEventListener?.('controllerchange', () => {
    if (!ctx.meter.active) toast('App updated', 'info');
  });
}

boot();
