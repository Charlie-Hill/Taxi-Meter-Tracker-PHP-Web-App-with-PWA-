// Leaflet helpers (OpenStreetMap tiles configured on the server in config.php).
/* global L */
import { decodePolyline } from './util.js';

let tileCfg = null;
export function setTileConfig(cfg) { tileCfg = cfg; }

export function currentTheme() {
  const t = document.documentElement.dataset.theme;
  if (t === 'light' || t === 'dark') return t;
  return matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';
}

function tileLayer(theme) {
  const c = (tileCfg && (tileCfg[theme] || tileCfg.light)) || {
    url: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
    attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors',
    maxZoom: 19,
  };
  return L.tileLayer(c.url, {
    attribution: c.attribution,
    maxZoom: c.maxZoom || 19,
    subdomains: c.subdomains || 'abc',
    detectRetina: false,
    crossOrigin: true,
    // 'filter: dark' renders standard OSM tiles in a night palette (no API key needed).
    className: c.filter === 'dark' ? 'tiles-dark' : '',
  });
}

export function createMap(el, { center = [51.5074, -0.1278], zoom = 13, zoomControl = true } = {}) {
  const map = L.map(el, { zoomControl: false, attributionControl: true, center, zoom, tap: false });
  map.attributionControl.setPrefix(false);
  if (zoomControl && matchMedia('(pointer:fine)').matches) L.control.zoom({ position: 'bottomright' }).addTo(map);
  map._tm = { theme: null, layer: null };
  applyTheme(map);
  // Keep the map sized correctly when its container changes (tabs, rotation).
  if ('ResizeObserver' in window) new ResizeObserver(() => map.invalidateSize({ pan: false })).observe(el);
  return map;
}

export function applyTheme(map) {
  const theme = currentTheme();
  if (map._tm.theme === theme) return;
  if (map._tm.layer) map.removeLayer(map._tm.layer);
  map._tm.layer = tileLayer(theme).addTo(map);
  map._tm.theme = theme;
  map.getContainer().classList.toggle('map-dark', theme === 'dark');
}

export function carIcon() {
  return L.divIcon({
    className: 'car-marker',
    html: '<div class="car-dot"><svg viewBox="0 0 24 24" width="22" height="22"><path d="M12 2 19 21 12 17 5 21z" fill="currentColor"/></svg></div>',
    iconSize: [34, 34],
    iconAnchor: [17, 17],
  });
}

export function setCarHeading(marker, heading) {
  const el = marker.getElement && marker.getElement();
  if (!el) return;
  const d = el.querySelector('.car-dot');
  if (d) {
    d.classList.toggle('no-heading', heading == null || isNaN(heading));
    d.style.transform = `rotate(${heading || 0}deg)`;
  }
}

export function pinIcon(kind = 'start', label = '') {
  return L.divIcon({
    className: 'pin-marker pin-' + kind,
    html: `<div class="pin"><span>${label}</span></div>`,
    iconSize: [28, 36],
    iconAnchor: [14, 34],
  });
}

export function dotIcon(color = '#4da3ff', text = '') {
  return L.divIcon({
    className: 'dot-marker',
    html: `<div class="dotm" style="background:${color}">${text}</div>`,
    iconSize: [26, 26],
    iconAnchor: [13, 13],
  });
}

export function routeLine(pointsOrPolyline, opts = {}) {
  const pts = typeof pointsOrPolyline === 'string' ? decodePolyline(pointsOrPolyline) : pointsOrPolyline;
  const casing = L.polyline(pts, { color: opts.casing || '#000', weight: (opts.weight || 5) + 4, opacity: 0.35, interactive: false });
  const line = L.polyline(pts, { color: opts.color || '#ffc400', weight: opts.weight || 5, opacity: 1, interactive: false, lineCap: 'round', lineJoin: 'round' });
  return L.featureGroup([casing, line]);
}

export function fit(map, layerOrBounds, pad = 40) {
  try {
    const b = layerOrBounds.getBounds ? layerOrBounds.getBounds() : L.latLngBounds(layerOrBounds);
    if (b.isValid()) map.fitBounds(b, { padding: [pad, pad], maxZoom: 16 });
  } catch { /* empty bounds */ }
}

// Re-theme all maps when the OS theme changes.
const maps = new Set();
export function track(map) { maps.add(map); return map; }
matchMedia('(prefers-color-scheme: dark)').addEventListener?.('change', () => maps.forEach(applyTheme));
export function rethemeAll() { maps.forEach(applyTheme); }
