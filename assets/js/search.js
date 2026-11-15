// Address / place / postcode search box with type-ahead results (Photon + postcodes.io via the API).
import { h, icon, debounce, clear } from './util.js';
import { get } from './api.js';

/**
 * placeInput({placeholder, value, bias: () => [lat,lng], onSelect(place), extras: [{label, icon, onClick}]})
 * Returns {el, set(place), get(), focus()}
 */
export function placeInput({ placeholder = 'Search address or postcode', value = null, bias, onSelect, extras = [], dotClass = '' } = {}) {
  let place = value;
  let ctrl = null;
  let active = -1;
  let results = [];
  const input = h('input', { type: 'search', placeholder, autocomplete: 'off', autocapitalize: 'words', spellcheck: false, enterkeyhint: 'search', 'aria-autocomplete': 'list' });
  const list = h('div.ac-list', { role: 'listbox' });
  const wrap = h('div.ac', h('span.ac-dot' + (dotClass ? '.' + dotClass : '')), input, list);
  if (place) input.value = place.label;

  const render = (items, loading = false, err = '') => {
    clear(list);
    results = items;
    active = -1;
    for (const x of extras) {
      list.append(h('button.ac-item.ac-extra', { type: 'button', onmousedown: e => e.preventDefault(), onclick: () => { close(); x.onClick(); } },
        icon(x.icon || 'locate', 18), h('div', h('b', x.label))));
    }
    if (loading) list.append(h('div.ac-note', 'Searching…'));
    if (err) list.append(h('div.ac-note', err));
    items.forEach((r, i) => list.append(h('button.ac-item', { type: 'button', role: 'option', onmousedown: e => e.preventDefault(), onclick: () => choose(i) },
      icon(r.type === 'postcode' ? 'mail' : 'pin', 18), h('div', h('b', r.label), r.sub ? h('small', r.sub) : null))));
    wrap.classList.toggle('open', list.children.length > 0 && document.activeElement === input);
  };

  const search = debounce(async q => {
    if (ctrl) ctrl.abort();
    if (q.length < 3) { render([]); return; }
    ctrl = new AbortController();
    render(results, true);
    try {
      const b = bias ? bias() : null;
      const r = await get('geo.search', { q, lat: b ? b[0] : '', lng: b ? b[1] : '' }, { signal: ctrl.signal });
      render(r.results, false, r.results.length ? '' : 'No matches. Try a postcode or street name.');
    } catch (e) {
      if (e.name !== 'AbortError') render([], false, e.message);
    }
  }, 320);

  function choose(i) {
    const r = results[i];
    if (!r) return;
    set({ label: r.sub && r.type !== 'postcode' ? `${r.label}, ${r.sub.split(',')[0]}` : r.label + (r.sub ? ', ' + r.sub.split(',').pop().trim() : ''), lat: r.lat, lng: r.lng });
    close();
    input.blur();
    onSelect && onSelect(place);
  }
  function close() { wrap.classList.remove('open'); }
  function set(p) { place = p; input.value = p ? p.label : ''; }

  input.addEventListener('input', () => { place = null; search(input.value.trim()); });
  input.addEventListener('focus', () => { input.select(); render(results); });
  input.addEventListener('blur', () => setTimeout(close, 150));
  input.addEventListener('keydown', e => {
    const items = [...list.querySelectorAll('.ac-item')];
    if (e.key === 'ArrowDown') { active = Math.min(items.length - 1, active + 1); e.preventDefault(); }
    else if (e.key === 'ArrowUp') { active = Math.max(0, active - 1); e.preventDefault(); }
    else if (e.key === 'Enter') { e.preventDefault(); (items[active] || items.find(x => !x.classList.contains('ac-extra')))?.click(); return; }
    else if (e.key === 'Escape') { close(); return; }
    items.forEach((x, i) => x.classList.toggle('active', i === active));
  });

  return { el: wrap, set, get: () => place, focus: () => input.focus(), input };
}
