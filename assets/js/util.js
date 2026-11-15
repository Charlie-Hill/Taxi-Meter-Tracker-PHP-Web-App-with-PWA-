// Small DOM + formatting helpers shared by the driver app and the booking page.

export const $ = (sel, root = document) => root.querySelector(sel);
export const $$ = (sel, root = document) => Array.from(root.querySelectorAll(sel));

/**
 * Hyperscript: h('button.btn.primary', {onclick, type:'button'}, 'Text', child)
 * Strings are always inserted as text (never HTML) so user data is safe.
 */
export function h(tag, attrs, ...children) {
  const m = tag.match(/^([a-z0-9-]+)?((?:[.#][\w-]+)*)$/i);
  const el = document.createElement(m[1] || 'div');
  (m[2].match(/[.#][\w-]+/g) || []).forEach(t => t[0] === '.' ? el.classList.add(t.slice(1)) : (el.id = t.slice(1)));
  if (attrs && (typeof attrs !== 'object' || attrs instanceof Node || Array.isArray(attrs))) {
    children.unshift(attrs);
    attrs = null;
  }
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === null || v === undefined || v === false) continue;
    if (k.startsWith('on') && typeof v === 'function') el.addEventListener(k.slice(2), v);
    else if (k === 'class') el.className += ' ' + v;
    else if (k === 'style' && typeof v === 'object') Object.assign(el.style, v);
    else if (k === 'html') el.innerHTML = v; // only used with trusted, static markup (icons)
    else if (k in el && typeof v !== 'string') el[k] = v;
    else el.setAttribute(k, v === true ? '' : v);
  }
  append(el, children);
  return el;
}

function append(el, kids) {
  for (const c of kids) {
    if (c === null || c === undefined || c === false) continue;
    if (Array.isArray(c)) append(el, c);
    else el.append(c instanceof Node ? c : document.createTextNode(String(c)));
  }
}

export function clear(el) { while (el.firstChild) el.removeChild(el.firstChild); return el; }
/** Replace an element's children; null/false children are skipped (native append would print "null"). */
export function fill(el, ...kids) { clear(el); append(el, kids); return el; }

/* ------------------------------------------------------------------ Icons */
const P = {
  meter: '<circle cx="12" cy="13" r="8"/><path d="M12 13l4-4M12 5V3M9 3h6"/>',
  jobs: '<path d="M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9"/><path d="M10.3 21a1.94 1.94 0 0 0 3.4 0"/>',
  routes: '<circle cx="6" cy="19" r="3"/><path d="M9 19h8.5a3.5 3.5 0 0 0 0-7h-11a3.5 3.5 0 0 1 0-7H15"/><circle cx="18" cy="5" r="3"/>',
  trips: '<path d="M4 2v20l2-1 2 1 2-1 2 1 2-1 2 1 2-1 2 1V2l-2 1-2-1-2 1-2-1-2 1-2-1-2 1Z"/><path d="M8 7h8M8 11h8M8 15h5"/>',
  reports: '<path d="M3 3v18h18"/><path d="M7 15l4-4 3 3 6-6"/>',
  more: '<circle cx="12" cy="12" r="1"/><circle cx="19" cy="12" r="1"/><circle cx="5" cy="12" r="1"/>',
  locate: '<circle cx="12" cy="12" r="3"/><path d="M12 2v3M12 19v3M2 12h3M19 12h3"/><circle cx="12" cy="12" r="7"/>',
  speedo: '<path d="M12 14l4-4"/><path d="M3.3 19a9 9 0 1 1 17.4 0"/>',
  map: '<path d="M9 4 3 6v14l6-2 6 2 6-2V4l-6 2-6-2z"/><path d="M9 4v14M15 6v14"/>',
  close: '<path d="M18 6 6 18M6 6l12 12"/>',
  share: '<path d="M12 3v13M7 8l5-5 5 5"/><path d="M5 12v7a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-7"/>',
  mail: '<rect x="3" y="5" width="18" height="14" rx="2"/><path d="m3 7 9 6 9-6"/>',
  pdf: '<path d="M14 3H6a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V9z"/><path d="M14 3v6h6M9 15h6M9 11h2"/>',
  play: '<path d="M6 4l14 8-14 8z"/>',
  pause: '<path d="M7 4h4v16H7zM13 4h4v16h-4z"/>',
  stop: '<rect x="5" y="5" width="14" height="14" rx="2"/>',
  plus: '<path d="M12 5v14M5 12h14"/>',
  minus: '<path d="M5 12h14"/>',
  trash: '<path d="M3 6h18M8 6V4h8v2M6 6l1 14h10l1-14"/>',
  edit: '<path d="M12 20h9"/><path d="M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4z"/>',
  phone: '<path d="M22 16.9v3a2 2 0 0 1-2.2 2 19.8 19.8 0 0 1-8.6-3.1 19.5 19.5 0 0 1-6-6A19.8 19.8 0 0 1 2.1 4.2 2 2 0 0 1 4.1 2h3a2 2 0 0 1 2 1.7c.1.9.4 1.8.7 2.7a2 2 0 0 1-.5 2.1L8 9.8a16 16 0 0 0 6 6l1.3-1.3a2 2 0 0 1 2.1-.4c.9.3 1.8.6 2.7.7a2 2 0 0 1 1.7 2z"/>',
  nav: '<path d="M3 11l19-9-9 19-2-8z"/>',
  check: '<path d="M20 6 9 17l-5-5"/>',
  chevron: '<path d="m9 18 6-6-6-6"/>',
  back: '<path d="m15 18-6-6 6-6"/>',
  search: '<circle cx="11" cy="11" r="7"/><path d="m21 21-4.3-4.3"/>',
  user: '<circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0 1 16 0"/>',
  car: '<path d="M5 17h14v-5l-2-5H7l-2 5z"/><circle cx="7.5" cy="17.5" r="1.5"/><circle cx="16.5" cy="17.5" r="1.5"/><path d="M5 12h14"/>',
  pin: '<path d="M12 22s7-6.2 7-12a7 7 0 0 0-14 0c0 5.8 7 12 7 12z"/><circle cx="12" cy="10" r="2.5"/>',
  star: '<path d="m12 3 2.8 5.7 6.2.9-4.5 4.4 1 6.2L12 17.3 6.5 20.2l1-6.2L3 9.6l6.2-.9z"/>',
  download: '<path d="M12 3v13M7 11l5 5 5-5M5 21h14"/>',
  link: '<path d="M10 13a5 5 0 0 0 7.5.5l3-3a5 5 0 0 0-7-7l-1.7 1.7"/><path d="M14 11a5 5 0 0 0-7.5-.5l-3 3a5 5 0 0 0 7 7l1.7-1.7"/>',
  clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
  logout: '<path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4M16 17l5-5-5-5M21 12H9"/>',
  sliders: '<path d="M4 21v-7M4 10V3M12 21v-9M12 8V3M20 21v-5M20 12V3M1 14h6M9 8h6M17 16h6"/>',
  layers: '<path d="m12 2 10 5-10 5L2 7z"/><path d="m2 17 10 5 10-5M2 12l10 5 10-5"/>',
  wifiOff: '<path d="M2 2l20 20M8.5 16.5a5 5 0 0 1 7 0M5 13a10 10 0 0 1 5.2-2.7M19 13a10 10 0 0 0-2.3-1.6M2 8.8a15 15 0 0 1 4.2-2.6M22 8.8A15 15 0 0 0 11 5"/>',
  refresh: '<path d="M21 12a9 9 0 1 1-3-6.7L21 8"/><path d="M21 3v5h-5"/>',
};

export function icon(name, size = 22) {
  const s = document.createElement('span');
  s.className = 'ico';
  s.innerHTML = `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${P[name] || ''}</svg>`;
  return s;
}

/* ------------------------------------------------------------- Formatting */
export const TZ = 'Europe/London';
let distUnit = 'mi';
export function setDistanceUnit(u) { distUnit = u === 'km' ? 'km' : 'mi'; }
export function getDistanceUnit() { return distUnit; }

export function money(p, opts = {}) {
  const v = (p || 0) / 100;
  return (v < 0 ? '-' : '') + '£' + Math.abs(v).toLocaleString('en-GB', { minimumFractionDigits: 2, maximumFractionDigits: 2, ...opts });
}
export function dist(m, dp = 2) {
  if (distUnit === 'km') return (m / 1000).toFixed(dp) + ' km';
  return (m / 1609.344).toFixed(dp) + ' mi';
}
export function distNum(m, dp = 2) { return distUnit === 'km' ? (m / 1000).toFixed(dp) : (m / 1609.344).toFixed(dp); }
export function speedUnit() { return distUnit === 'km' ? 'km/h' : 'mph'; }
export function speedVal(ms) { return ms == null ? null : (distUnit === 'km' ? ms * 3.6 : ms * 2.236936); }
export function clock(s) {
  s = Math.max(0, Math.floor(s || 0));
  const hh = Math.floor(s / 3600), mm = Math.floor((s % 3600) / 60), ss = s % 60;
  return (hh ? hh + ':' + String(mm).padStart(2, '0') : String(mm)) + ':' + String(ss).padStart(2, '0');
}
export function dur(s) {
  s = Math.round(s || 0);
  const hh = Math.floor(s / 3600), mm = Math.round((s % 3600) / 60);
  return hh ? `${hh} h ${mm} min` : `${Math.max(mm, s > 0 ? 1 : 0)} min`;
}
const fmtCache = {};
function fmt(opts) {
  const k = JSON.stringify(opts);
  return fmtCache[k] || (fmtCache[k] = new Intl.DateTimeFormat('en-GB', { timeZone: TZ, ...opts }));
}
export function dateTime(d) { return d ? fmt({ day: '2-digit', month: 'short', hour: '2-digit', minute: '2-digit' }).format(new Date(d)) : ''; }
export function timeOnly(d) { return d ? fmt({ hour: '2-digit', minute: '2-digit' }).format(new Date(d)) : ''; }
export function dateLong(d) { return d ? fmt({ weekday: 'short', day: 'numeric', month: 'short', year: 'numeric' }).format(new Date(d)) : ''; }
export function dayKey(d) {
  const p = fmt({ year: 'numeric', month: '2-digit', day: '2-digit' }).formatToParts(new Date(d));
  const g = t => p.find(x => x.type === t).value;
  return `${g('year')}-${g('month')}-${g('day')}`;
}
export function relDay(d) {
  const k = dayKey(d), today = dayKey(Date.now()), yest = dayKey(Date.now() - 86400000);
  if (k === today) return 'Today';
  if (k === yest) return 'Yesterday';
  return dateLong(d);
}
/** Local London datetime-local input value <-> epoch ms */
export function toLocalInput(ms) {
  const p = fmt({ year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23' }).formatToParts(new Date(ms));
  const g = t => p.find(x => x.type === t).value;
  return `${g('year')}-${g('month')}-${g('day')}T${g('hour')}:${g('minute')}`;
}
export function fromLocalInput(v) {
  // Interpret as Europe/London wall time.
  const [d, t] = v.split('T');
  const [y, mo, da] = d.split('-').map(Number);
  const [hh, mi] = t.split(':').map(Number);
  let guess = Date.UTC(y, mo - 1, da, hh, mi);
  for (let i = 0; i < 2; i++) {
    const shown = toLocalInput(guess);
    const [sd, st] = shown.split('T');
    const [sy, smo, sda] = sd.split('-').map(Number);
    const [sh, smi] = st.split(':').map(Number);
    guess += Date.UTC(y, mo - 1, da, hh, mi) - Date.UTC(sy, smo - 1, sda, sh, smi);
  }
  return guess;
}
export function poundsToPence(v) {
  const n = parseFloat(String(v).replace(/[£,\s]/g, ''));
  return isFinite(n) ? Math.round(n * 100) : 0;
}

/* ------------------------------------------------------------------- Geo */
export function haversine(a, b) {
  const R = 6371008.8, r = Math.PI / 180;
  const dLat = (b[0] - a[0]) * r, dLng = (b[1] - a[1]) * r;
  const s = Math.sin(dLat / 2) ** 2 + Math.cos(a[0] * r) * Math.cos(b[0] * r) * Math.sin(dLng / 2) ** 2;
  return 2 * R * Math.asin(Math.min(1, Math.sqrt(s)));
}
export function decodePolyline(str, precision = 5) {
  const f = 10 ** precision, pts = [];
  let i = 0, lat = 0, lng = 0;
  while (str && i < str.length) {
    for (let k = 0; k < 2; k++) {
      let shift = 0, res = 0, b;
      do { b = str.charCodeAt(i++) - 63; res |= (b & 0x1f) << shift; shift += 5; } while (b >= 0x20 && i < str.length);
      const d = res & 1 ? ~(res >> 1) : res >> 1;
      if (k === 0) lat += d; else lng += d;
    }
    pts.push([lat / f, lng / f]);
  }
  return pts;
}
export function encodePolyline(pts, precision = 5) {
  const f = 10 ** precision;
  let out = '', pl = 0, pg = 0;
  const enc = v => { v = v < 0 ? ~(v << 1) : v << 1; let s = ''; while (v >= 0x20) { s += String.fromCharCode((0x20 | (v & 0x1f)) + 63); v >>= 5; } return s + String.fromCharCode(v + 63); };
  for (const p of pts) {
    const la = Math.round(p[0] * f), lo = Math.round(p[1] * f);
    out += enc(la - pl) + enc(lo - pg);
    pl = la; pg = lo;
  }
  return out;
}
export function compass(deg) {
  if (deg == null || isNaN(deg)) return '—';
  return ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'][Math.round(((deg % 360) + 360) % 360 / 45) % 8];
}
export function navLinks(lat, lng, from) {
  const d = `${lat},${lng}`;
  return {
    apple: `https://maps.apple.com/?daddr=${d}&dirflg=d${from ? `&saddr=${from[0]},${from[1]}` : ''}`,
    google: `https://www.google.com/maps/dir/?api=1&destination=${d}&travelmode=driving${from ? `&origin=${from[0]},${from[1]}` : ''}`,
    waze: `https://waze.com/ul?ll=${d}&navigate=yes`,
  };
}

/* ------------------------------------------------------------------- Misc */
export function uuid() {
  if (crypto.randomUUID) return crypto.randomUUID();
  const b = crypto.getRandomValues(new Uint8Array(16));
  b[6] = (b[6] & 0x0f) | 0x40; b[8] = (b[8] & 0x3f) | 0x80;
  const x = [...b].map(v => v.toString(16).padStart(2, '0')).join('');
  return `${x.slice(0, 8)}-${x.slice(8, 12)}-${x.slice(12, 16)}-${x.slice(16, 20)}-${x.slice(20)}`;
}
export function debounce(fn, ms) {
  let t;
  return (...a) => { clearTimeout(t); t = setTimeout(() => fn(...a), ms); };
}
export const store = {
  get(k, d = null) { try { const v = localStorage.getItem('tm.' + k); return v === null ? d : JSON.parse(v); } catch { return d; } },
  set(k, v) { try { localStorage.setItem('tm.' + k, JSON.stringify(v)); } catch (e) { console.warn('storage full', e); } },
  del(k) { try { localStorage.removeItem('tm.' + k); } catch { /* ignore */ } },
};
export function isIOS() { return /iP(hone|ad|od)/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1); }
export function isStandalone() { return matchMedia('(display-mode: standalone)').matches || navigator.standalone === true; }

let audioCtx;
export function beep(freq = 880, ms = 160, times = 1) {
  try {
    audioCtx = audioCtx || new (window.AudioContext || window.webkitAudioContext)();
    for (let i = 0; i < times; i++) {
      const o = audioCtx.createOscillator(), g = audioCtx.createGain();
      const t0 = audioCtx.currentTime + i * (ms / 1000 + 0.08);
      o.frequency.value = freq; o.type = 'sine';
      g.gain.setValueAtTime(0.0001, t0);
      g.gain.exponentialRampToValueAtTime(0.25, t0 + 0.02);
      g.gain.exponentialRampToValueAtTime(0.0001, t0 + ms / 1000);
      o.connect(g).connect(audioCtx.destination);
      o.start(t0); o.stop(t0 + ms / 1000 + 0.05);
    }
  } catch { /* audio unavailable */ }
}
export function vibrate(p) { try { navigator.vibrate && navigator.vibrate(p); } catch { /* ignore */ } }

/* --------------------------------------------------------------- UI bits */
let toastWrap;
export function toast(msg, type = 'info', ms = 3200) {
  if (!toastWrap) toastWrap = document.body.appendChild(h('div.toasts', { role: 'status', 'aria-live': 'polite' }));
  const t = h('div.toast.' + type, msg);
  toastWrap.append(t);
  requestAnimationFrame(() => t.classList.add('in'));
  setTimeout(() => { t.classList.remove('in'); setTimeout(() => t.remove(), 300); }, ms);
}

/**
 * Bottom sheet / dialog. Returns {el, body, close, done}. `done` resolves with the close value.
 */
export function sheet(title, content, { actions = [], wide = false, onClose, dismissable = true } = {}) {
  let resolve;
  const done = new Promise(r => (resolve = r));
  const body = h('div.sheet-body', content);
  const foot = actions.length ? h('div.sheet-foot', actions) : null;
  const panel = h('div.sheet' + (wide ? '.wide' : ''), { role: 'dialog', 'aria-modal': 'true', 'aria-label': title || 'Dialog' },
    h('div.sheet-head', h('h2', title || ''), dismissable ? h('button.icon-btn', { type: 'button', 'aria-label': 'Close', onclick: () => close(null) }, icon('close')) : null),
    body, foot);
  const back = h('div.sheet-back', { onclick: e => { if (e.target === back && dismissable) close(null); } }, panel);
  document.body.append(back);
  document.body.classList.add('has-sheet');
  requestAnimationFrame(() => back.classList.add('in'));
  const onKey = e => { if (e.key === 'Escape' && dismissable) close(null); };
  document.addEventListener('keydown', onKey);
  function close(v) {
    document.removeEventListener('keydown', onKey);
    back.classList.remove('in');
    setTimeout(() => { back.remove(); if (!document.querySelector('.sheet-back')) document.body.classList.remove('has-sheet'); }, 220);
    onClose && onClose(v);
    resolve(v);
  }
  const first = panel.querySelector('input:not([type=hidden]),select,textarea');
  if (first && matchMedia('(pointer:fine)').matches) setTimeout(() => first.focus(), 250);
  return { el: panel, body, close, done };
}

export function confirmDialog(message, { ok = 'OK', cancel = 'Cancel', danger = false, title = '' } = {}) {
  const s = sheet(title || 'Please confirm', h('p.confirm-msg', message), {
    actions: [
      h('button.btn', { type: 'button', onclick: () => s.close(false) }, cancel),
      h('button.btn.' + (danger ? 'danger' : 'primary'), { type: 'button', onclick: () => s.close(true) }, ok),
    ],
  });
  return s.done.then(v => v === true);
}

export function promptDialog(title, { label = '', value = '', type = 'text', placeholder = '', ok = 'Save', inputmode } = {}) {
  const input = h('input', { type, value, placeholder, inputmode, autocomplete: type === 'email' ? 'email' : 'off' });
  const form = h('form', { onsubmit: e => { e.preventDefault(); s.close(input.value.trim()); } }, h('label.field', h('span', label), input));
  const s = sheet(title, form, {
    actions: [
      h('button.btn', { type: 'button', onclick: () => s.close(null) }, 'Cancel'),
      h('button.btn.primary', { type: 'button', onclick: () => s.close(input.value.trim()) }, ok),
    ],
  });
  setTimeout(() => input.focus(), 260);
  return s.done;
}

/** Form field helpers */
export function field(label, input, hint) {
  return h('label.field', h('span', label), input, hint ? h('small', hint) : null);
}
export function formData(form) {
  const o = {};
  for (const el of form.elements) {
    if (!el.name) continue;
    if (el.type === 'checkbox') o[el.name] = el.checked;
    else if (el.type === 'radio') { if (el.checked) o[el.name] = el.value; }
    else o[el.name] = el.value;
  }
  return o;
}
export function busy(btn, on, text) {
  if (!btn) return;
  if (on) { btn._kids = [...btn.childNodes]; btn.disabled = true; btn.classList.add('busy'); if (text) btn.textContent = text; }
  else { btn.disabled = false; btn.classList.remove('busy'); if (btn._kids) btn.replaceChildren(...btn._kids); btn._kids = null; }
}
export function empty(msg, ic = 'search', action = null) {
  return h('div.empty', icon(ic, 34), h('p', msg), action);
}
