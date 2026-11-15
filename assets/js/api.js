// API client + persistent offline outbox (trip data is never lost when signal drops).
import { store, uuid } from './util.js';

const BASE = new URL('api/', document.baseURI).href;
export const events = new EventTarget();
let token = store.get('token');

export class ApiError extends Error {
  constructor(message, status = 0, code = null) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

export function setToken(t) {
  token = t;
  if (t) store.set('token', t); else store.del('token');
}
export function getToken() { return token; }

function qs(obj) {
  const p = new URLSearchParams();
  for (const [k, v] of Object.entries(obj || {})) if (v !== undefined && v !== null && v !== '') p.append(k, v);
  return p.toString();
}

async function request(route, body, { method, signal, raw } = {}) {
  const m = method || (body ? 'POST' : 'GET');
  let url = BASE + '?r=' + encodeURIComponent(route);
  if (m === 'GET' && body) { const s = qs(body); if (s) url += '&' + s; }
  const headers = { Accept: 'application/json' };
  if (m === 'POST') headers['Content-Type'] = 'application/json';
  if (token) headers['X-Auth-Token'] = token;
  let res;
  try {
    res = await fetch(url, { method: m, headers, body: m === 'POST' ? JSON.stringify(body || {}) : undefined, signal, cache: 'no-store' });
  } catch (e) {
    if (e.name === 'AbortError') throw e;
    throw new ApiError("You're offline or the server can't be reached.", 0, 'offline');
  }
  if (raw && res.ok) return res;
  let j = null;
  try { j = await res.json(); } catch { /* not JSON */ }
  if (!res.ok || !j || !j.ok) {
    const err = new ApiError((j && j.error) || `Server error (${res.status})`, res.status, j && j.code);
    if (res.status === 401 && token) events.dispatchEvent(new CustomEvent('auth-lost'));
    throw err;
  }
  return j.data;
}

export const api = (route, body, opts) => request(route, body, opts);
export const get = (route, params, opts) => request(route, params || null, { ...opts, method: 'GET' });
export const post = (route, body, opts) => request(route, body || {}, { ...opts, method: 'POST' });

/** Fetch a binary (PDF/CSV) as a Blob. */
export async function blob(route, params) {
  const res = await request(route, params, { method: 'GET', raw: true });
  return res.blob();
}

/* ----------------------------------------------------------------- Outbox */
const waiters = new Map();
let items = store.get('outbox', []);
let flushing = false;
let retryTimer = null;

function save() {
  store.set('outbox', items);
  events.dispatchEvent(new CustomEvent('outbox', { detail: { pending: items.length } }));
}

export const outbox = {
  /** Queue a write. Resolves with the server result when (eventually) delivered. */
  add(route, body) {
    const item = { id: uuid(), route, body, at: Date.now(), tries: 0 };
    items.push(item);
    save();
    const p = new Promise((resolve, reject) => waiters.set(item.id, { resolve, reject }));
    p.itemId = item.id;
    outbox.flush();
    return p;
  },
  pending() { return items.length; },
  has(pred) { return items.some(pred); },
  async flush() {
    if (flushing || !items.length || !token) return;
    flushing = true;
    clearTimeout(retryTimer);
    try {
      while (items.length) {
        const it = items[0];
        try {
          const res = await request(it.route, it.body, { method: 'POST' });
          items.shift();
          save();
          waiters.get(it.id)?.resolve(res);
          waiters.delete(it.id);
          events.dispatchEvent(new CustomEvent('online', { detail: true }));
        } catch (e) {
          if (e.status === 0 || e.status >= 500 || e.status === 429 || e.status === 401) {
            it.tries++;
            save();
            if (e.status === 0) events.dispatchEvent(new CustomEvent('online', { detail: false }));
            retryTimer = setTimeout(() => outbox.flush(), Math.min(60000, 3000 * 2 ** Math.min(it.tries, 4)));
            break;
          }
          // Permanent rejection (validation) - drop it so the queue can't jam.
          items.shift();
          save();
          console.warn('Outbox item rejected', it.route, e);
          waiters.get(it.id)?.reject(e);
          waiters.delete(it.id);
          events.dispatchEvent(new CustomEvent('outbox-error', { detail: { route: it.route, error: e.message } }));
        }
      }
    } finally {
      flushing = false;
    }
  },
};

window.addEventListener('online', () => outbox.flush());
setInterval(() => outbox.flush(), 20000);
document.addEventListener('visibilitychange', () => { if (!document.hidden) outbox.flush(); });
