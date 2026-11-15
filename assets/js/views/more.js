// Settings, profile, admin screens (company, email, tariffs, extras, drivers, vehicles) and live map.
/* global L */
import { h, icon, money, toast, sheet, confirmDialog, clear, empty, field, formData, busy, poundsToPence, dist, isIOS, isStandalone, timeOnly, decodePolyline, haversine, fill } from '../util.js';
import { get, post, outbox } from '../api.js';
import { ctx, setPref, setDuty, isAdmin } from '../ctx.js';
import { createMap, dotIcon, track, fit } from '../map.js';
import { describeTariff, pickTariff, tariffCtx } from '../tariff.js';

let root, page;
const DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

function mount(el) {
  root = el;
  page = h('div.page');
  root.append(page);
}

function header(title, back = true, actions = null) {
  return h('header.topbar', back ? h('a.icon-btn', { href: '#/more', 'aria-label': 'Back' }, icon('back')) : null, h('h1', title), actions ? h('div.topbar-actions', actions) : null);
}

const item = (href, ic, title, sub) => h('a.menu-item', { href }, icon(ic), h('div', h('b', title), sub ? h('small', sub) : null), icon('chevron', 18));

function menu() {
  const v = ctx.vehicles.find(x => x.id === ctx.user.vehicle_id);
  fill(page, header('More', false),
    h('div.menu',
      h('div.menu-group', h('h4', 'You'),
        item('#/more/profile', 'user', ctx.user.name, [ctx.user.badge_no ? 'Badge ' + ctx.user.badge_no : null, v ? v.reg : 'No vehicle selected'].filter(Boolean).join(' · ')),
        item('#/reports', 'reports', 'Reports & earnings', 'Takings, hours, CSV export'),
        item('#/more/app', 'sliders', 'App settings', 'Theme, screen, sounds, GPS simulator')),
      isAdmin() ? h('div.menu-group', h('h4', 'Admin'),
        item('#/more/company', 'trips', 'Company & receipts', ctx.settings.company_name),
        item('#/more/tariffs', 'meter', 'Tariffs', `${ctx.tariffs.length} active`),
        item('#/more/extras', 'plus', 'Extras', 'Luggage, airport fees, soiling…'),
        item('#/more/users', 'user', 'Drivers & users', 'Accounts and access'),
        item('#/more/vehicles', 'car', 'Vehicles', 'Registrations & plates'),
        item('#/more/email', 'mail', 'Email', ctx.settings.mail_configured ? 'Configured' : 'Not set up'),
        item('#/more/live', 'map', 'Live map', 'Drivers on duty and active jobs'),
        item('#/more/booking', 'link', 'Customer booking page', 'Share your online booking link')) : null,
      h('div.menu-group',
        h('button.menu-item', { type: 'button', onclick: () => ctx.logout() }, icon('logout'), h('div', h('b', 'Sign out'), h('small', ctx.user.email))))),
    h('p.muted.center.small', `Version ${ctx.config.version} · Map data © OpenStreetMap contributors`));
}

/* ---------------------------------------------------------------- Profile */
function profile() {
  const u = ctx.user;
  const vsel = h('select', { name: 'vehicle_id' }, h('option', { value: '' }, '— None —'), ctx.vehicles.map(v => h('option', { value: v.id, selected: v.id === u.vehicle_id }, `${v.reg} · ${[v.colour, v.make, v.model].filter(Boolean).join(' ')}`)));
  const form = h('form.form-grid',
    field('Name', h('input', { name: 'name', value: u.name, required: true })),
    field('Phone', h('input', { name: 'phone', type: 'tel', value: u.phone || '' })),
    field('Badge / licence no.', h('input', { name: 'badge_no', value: u.badge_no || '' }), 'Printed on receipts'),
    field('Vehicle', vsel, 'The vehicle you are driving today'));
  const save = h('button.btn.primary', { type: 'button', onclick: async () => {
    busy(save, true);
    try {
      const d = formData(form);
      d.vehicle_id = d.vehicle_id ? +d.vehicle_id : null;
      const r = await post('auth.profile', d);
      ctx.user = r.user;
      toast('Profile saved', 'success');
    } catch (e) { toast(e.message, 'error'); }
    busy(save, false);
  } }, 'Save profile');
  const pw = h('form.form-grid',
    field('Current password', h('input', { name: 'current', type: 'password', autocomplete: 'current-password' })),
    field('New password', h('input', { name: 'password', type: 'password', minlength: 8, autocomplete: 'new-password' }), 'At least 8 characters'));
  const pwBtn = h('button.btn', { type: 'button', onclick: async () => {
    busy(pwBtn, true);
    try { await post('auth.password', formData(pw)); pw.reset(); toast('Password changed. Other devices were signed out.', 'success'); }
    catch (e) { toast(e.message, 'error'); }
    busy(pwBtn, false);
  } }, 'Change password');
  fill(page, header('Profile'), h('section.card', form, save), h('section.card', h('h3', 'Password'), pw, pwBtn));
}

/* ------------------------------------------------------------ App settings */
function appSettings() {
  const toggle = (label, key, sub) => {
    const cb = h('input', { type: 'checkbox', checked: !!ctx.prefs[key], onchange: () => setPref(key, cb.checked) });
    return h('label.switch-row', h('div', h('b', label), sub ? h('small', sub) : null), cb, h('i.switch'));
  };
  const theme = h('div.seg', ['dark', 'light', 'auto'].map(t => h('button' + (ctx.prefs.theme === t ? '.on' : ''), { type: 'button', onclick: e => { setPref('theme', t); e.currentTarget.parentNode.querySelectorAll('button').forEach(b => b.classList.toggle('on', b === e.currentTarget)); } }, t[0].toUpperCase() + t.slice(1))));
  const duty = h('input', { type: 'checkbox', checked: ctx.duty, onchange: () => setDuty(duty.checked) });
  const speedoMax = h('select', { onchange: () => setPref('speedoMax', +speedoMax.value) }, [60, 80, 100, 120, 140, 160].map(v => h('option', { value: v, selected: +ctx.prefs.speedoMax === v }, v)));

  const simRoutes = h('select', h('option', { value: '' }, 'Random demo drive near me'));
  get('route.list').then(r => r.items.filter(x => x.polyline).forEach(x => simRoutes.append(h('option', { value: x.id }, x.name)))).catch(() => {});
  const simBtn = h('button.btn', { type: 'button', onclick: async () => {
    if (ctx.gps.simulating) { ctx.gps.stopSim(); ctx.gps.start(); simBtn.lastChild.textContent = 'Start simulation'; toast('Simulation stopped'); return; }
    busy(simBtn, true);
    try {
      let pts;
      if (simRoutes.value) {
        const r = await get('route.list');
        pts = decodePolyline(r.items.find(x => x.id === +simRoutes.value).polyline);
      } else {
        const c = ctx.lastFix ? [ctx.lastFix.lat, ctx.lastFix.lng] : ctx.config.default_center;
        const ang = Math.random() * Math.PI * 2, km = 3 + Math.random() * 3;
        const dest = [c[0] + Math.cos(ang) * km / 111, c[1] + Math.sin(ang) * km / (111 * Math.cos(c[0] * Math.PI / 180))];
        const r = await post('geo.route', { points: [c, dest] });
        pts = decodePolyline(r.polyline);
      }
      ctx.gps.simulate(pts);
      toast(`Simulating a ${dist(pts.reduce((a, p, i) => i ? a + haversine(pts[i - 1], p) : 0, 0), 1)} drive`, 'success');
      location.hash = '#/meter';
    } catch (e) { toast(e.message, 'error'); }
    busy(simBtn, false);
    simBtn.lastChild.textContent = ctx.gps.simulating ? 'Stop simulation' : 'Start simulation';
  } }, icon('car', 18), h('span', ctx.gps.simulating ? 'Stop simulation' : 'Start simulation'));

  fill(page, header('App settings'),
    h('section.card', h('h3', 'Appearance'), theme, h('p.muted.small', 'Dark is easiest on the eyes when driving at night.')),
    h('section.card',
      h('label.switch-row', h('div', h('b', 'On duty'), h('small', 'Receive job alerts and share your location with dispatch')), duty, h('i.switch')),
      toggle('Keep screen awake', 'keepAwake', 'While the meter is open or running'),
      toggle('Job alert sounds', 'sounds', 'Beep and vibrate for new jobs'),
      h('div.switch-row', h('div', h('b', 'Speedometer scale'), h('small', 'Gauge maximum')), speedoMax)),
    h('section.card', h('h3', 'GPS simulator'), h('p.muted.small', 'Drive a route virtually to test the meter on a desktop or demo the app. Real GPS is paused while it runs.'),
      field('Route', simRoutes), simBtn),
    h('section.card', h('h3', 'Install on iPhone'),
      isStandalone() ? h('p', icon('check', 16), ' Installed as an app.') : h('ol.steps',
        h('li', 'Open this site in Safari.'), h('li', 'Tap the Share button.'), h('li', 'Choose “Add to Home Screen”.'), h('li', 'Open “Taxi Meter” from your home screen and allow location “While Using the App”.')),
      h('p.muted.small', 'iPhones pause web apps when the screen is locked or you switch apps. Keep the meter on screen during a hire (it keeps the screen awake). If it is interrupted, the meter fills the gap using GPS and road routing when you return.')),
    h('section.card', h('h3', 'Data on this device'),
      h('p.muted.small', `${outbox.pending()} update(s) waiting to sync.`),
      h('button.btn', { type: 'button', onclick: async () => {
        if (ctx.meter.active) { toast('Not while the meter is running', 'error'); return; }
        if (!await confirmDialog('Clear cached maps and app files? You stay signed in.', { ok: 'Clear' })) return;
        if ('caches' in window) for (const k of await caches.keys()) await caches.delete(k);
        location.reload();
      } }, icon('refresh', 18), h('span', 'Clear cache & reload'))));
}

/* ----------------------------------------------------------------- Company */
function company() {
  const s = ctx.settings;
  const inp = (name, attrs = {}) => h('input', { name, value: s[name] ?? '', ...attrs });
  const sel = (name, opts) => h('select', { name }, opts.map(([v, l]) => h('option', { value: v, selected: String(s[name]) === v }, l)));
  const chk = name => h('input', { type: 'checkbox', name, checked: s[name] === '1' });
  const form = h('form.form-grid',
    h('h3.full', 'Business'),
    field('Company / trading name', inp('company_name', { required: true })),
    field('Phone', inp('company_phone', { type: 'tel' })),
    field('Email', inp('company_email', { type: 'email' })),
    field('Website', inp('company_website')),
    h('label.field.full', h('span', 'Address'), inp('company_address')),
    field('Licence type', sel('licence_type', [['Hackney Carriage', 'Hackney Carriage'], ['Private Hire', 'Private Hire'], ['Hackney Carriage & Private Hire', 'Both']])),
    field('Licensing authority', inp('licensing_authority', { placeholder: 'e.g. Leeds City Council' })),
    h('h3.full', 'Receipts'),
    field('Receipt number prefix', inp('receipt_prefix', { maxlength: 8 })),
    field('VAT registration no.', inp('vat_number'), 'Leave blank if not VAT registered'),
    field('VAT rate %', inp('vat_rate', { inputmode: 'decimal' })),
    h('label.field.full', h('span', 'Receipt footer'), h('textarea', { name: 'receipt_footer', rows: 2 }, s.receipt_footer || '')),
    h('label.check.full', chk('auto_email_receipts'), h('span', 'Email receipts automatically when a passenger email is entered')),
    h('h3.full', 'Meter'),
    field('Tariff switching', sel('tariff_mode', [['start', 'Tariff at start of hire applies to whole journey'], ['auto', 'Switch automatically at tariff times']])),
    field('Bank holidays', sel('bank_holiday_region', [['england-and-wales', 'England & Wales'], ['scotland', 'Scotland'], ['northern-ireland', 'Northern Ireland']])),
    h('label.field.full', h('span', 'Extra holiday dates (Tariff 3)'), inp('extra_holidays', { placeholder: 'YYYY-MM-DD, YYYY-MM-DD' }), h('small', 'One-off bank holidays, e.g. royal events')),
    h('label.check.full', chk('allow_tariff_override'), h('span', 'Drivers may change tariff manually')),
    field('Distance unit', sel('distance_unit', [['mi', 'Miles'], ['km', 'Kilometres']])),
    field('Max GPS error used for distance (m)', inp('gps_max_accuracy', { inputmode: 'numeric' })),
    h('h3.full', 'Online booking'),
    h('label.check.full', chk('booking_enabled'), h('span', 'Accept bookings from the public booking page')),
    h('label.field.full', h('span', 'Message on booking page'), h('textarea', { name: 'booking_notice_text', rows: 2 }, s.booking_notice_text || '')),
    field('Default map latitude', inp('default_lat', { inputmode: 'decimal' })),
    field('Default map longitude', inp('default_lng', { inputmode: 'decimal' })));
  const save = h('button.btn.primary', { type: 'button', onclick: () => saveSettings(form, save) }, 'Save settings');
  fill(page, header('Company & receipts'), h('section.card', form, save));
}

async function saveSettings(form, btn) {
  busy(btn, true);
  try {
    const d = formData(form);
    for (const k of Object.keys(d)) if (typeof d[k] === 'boolean') d[k] = d[k] ? '1' : '0';
    await post('settings.save', { settings: d });
    await ctx.refreshBootstrap();
    toast('Settings saved', 'success');
  } catch (e) { toast(e.message, 'error'); }
  busy(btn, false);
}

/* ------------------------------------------------------------------- Email */
function email() {
  const s = ctx.settings;
  const inp = (name, attrs = {}) => h('input', { name, value: s[name] ?? '', ...attrs });
  const transport = h('select', { name: 'mail_transport', onchange: () => { smtp.hidden = transport.value !== 'smtp'; } },
    h('option', { value: 'mail', selected: s.mail_transport !== 'smtp' }, 'Server mail (PHP mail)'),
    h('option', { value: 'smtp', selected: s.mail_transport === 'smtp' }, 'SMTP (recommended)'));
  const smtp = h('div.form-grid.full', { hidden: s.mail_transport !== 'smtp' },
    field('SMTP host', inp('smtp_host', { placeholder: 'smtp.gmail.com / smtp.office365.com' })),
    field('Port', inp('smtp_port', { inputmode: 'numeric' })),
    field('Security', h('select', { name: 'smtp_secure' }, [['tls', 'STARTTLS (587)'], ['ssl', 'SSL/TLS (465)'], ['none', 'None (25)']].map(([v, l]) => h('option', { value: v, selected: s.smtp_secure === v }, l)))),
    field('Username', inp('smtp_user', { autocomplete: 'off' })),
    field('Password', h('input', { name: 'smtp_pass', type: 'password', autocomplete: 'new-password', placeholder: s.smtp_pass_set ? '•••••••• (unchanged)' : '' }), 'For Gmail/Microsoft 365 use an app password'));
  const form = h('form.form-grid',
    field('From address', inp('mail_from', { type: 'email', placeholder: s.company_email || 'receipts@yourdomain.co.uk' })),
    field('From name', inp('mail_from_name', { placeholder: s.company_name })),
    field('Send using', transport), smtp);
  const save = h('button.btn.primary', { type: 'button', onclick: () => saveSettings(form, save) }, 'Save');
  const test = h('button.btn', { type: 'button', onclick: async () => {
    busy(test, true);
    try { const r = await post('mail.test', {}); toast(`Test email sent to ${r.to}`, 'success'); } catch (e) { toast(e.message, 'error', 8000); }
    busy(test, false);
  } }, icon('mail', 18), h('span', 'Send test email'));
  fill(page, header('Email'), h('section.card', h('p.muted.small', 'Used to email PDF receipts and booking confirmations. Save first, then send a test.'), form, h('div.row', save, test)));
}

/* ----------------------------------------------------------------- Tariffs */
async function tariffs() {
  fill(page, header('Tariffs', true, h('button.btn.sm.primary', { type: 'button', onclick: () => editTariff() }, icon('plus', 16), h('span', 'Add'))), h('div.skeleton'));
  const r = await get('tariff.list');
  const now = pickTariff(ctx.tariffs, Date.now(), tariffCtx(ctx.settings));
  const list = h('div.card-list');
  for (const t of r.items) {
    list.append(h('button.list-item', { type: 'button', onclick: () => editTariff(t) },
      h('div', h('b', t.name, t.is_default ? h('i.tag', 'default') : null, now && now.id === t.id ? h('i.tag.ok', 'in force now') : null, !t.active ? h('i.tag.bad', 'off') : null),
        h('small', describeTariff(t, ctx.config.distance_unit)),
        h('small.muted', rulesText(t.rules) || 'No time rules (used when nothing else applies)')),
      icon('chevron', 18)));
  }
  fill(page, header('Tariffs', true, h('button.btn.sm.primary', { type: 'button', onclick: () => editTariff() }, icon('plus', 16), h('span', 'Add'))),
    h('p.muted.small.pad', 'Copy the figures from your council tariff card. The highest-priority tariff whose time rule matches is used; otherwise the default.'),
    list);
}

function rulesText(rules) {
  return (rules || []).map(r => {
    const when = r.holiday ? 'Bank holidays' : r.date ? `${r.date.split('-').reverse().join('/')}` : (r.days.length === 7 ? 'Every day' : r.days.map(d => DAYS[d]).join(', '));
    return `${when} ${r.from}–${r.to}`;
  }).join(' · ');
}

function editTariff(t = null) {
  t = t || { name: 'Tariff ' + (ctx.tariffs.length + 1), code: String(ctx.tariffs.length + 1), initial_pence: 300, initial_m: 402, inc_pence: 20, inc_m: 161, inc_s: 36, min_fare_pence: 0, rules: [], priority: 0, is_default: false, active: true, sort: 0 };
  const yd = m => Math.round(m / 0.9144);
  const unitIn = (name, v) => h('input', { name, value: v, inputmode: 'decimal' });
  const f = {
    name: h('input', { value: t.name }),
    code: h('input', { value: t.code, maxlength: 10 }),
    initial: unitIn('initial', (t.initial_pence / 100).toFixed(2)),
    initial_yd: unitIn('initial_yd', yd(t.initial_m)),
    inc: unitIn('inc', t.inc_pence),
    inc_yd: unitIn('inc_yd', yd(t.inc_m)),
    inc_s: unitIn('inc_s', t.inc_s),
    min: unitIn('min', (t.min_fare_pence / 100).toFixed(2)),
    priority: h('input', { type: 'number', value: t.priority }),
    sort: h('input', { type: 'number', value: t.sort }),
    is_default: h('input', { type: 'checkbox', checked: t.is_default }),
    active: h('input', { type: 'checkbox', checked: t.active }),
  };
  const rules = (t.rules || []).map(r => ({ ...r }));
  const rulesEl = h('div.rules');
  const drawRules = () => {
    clear(rulesEl);
    rules.forEach((r, i) => {
      const type = r.holiday ? 'holiday' : r.date ? 'date' : 'weekly';
      const typeSel = h('select', { onchange: () => { const v = typeSel.value; delete r.holiday; delete r.date; delete r.days; if (v === 'holiday') r.holiday = true; else if (v === 'date') r.date = '12-25'; else r.days = [1, 2, 3, 4, 5]; drawRules(); } },
        [['weekly', 'Days of week'], ['holiday', 'Bank holidays'], ['date', 'Fixed date']].map(([v, l]) => h('option', { value: v, selected: v === type }, l)));
      const from = h('input', { type: 'time', value: r.from || '00:00', onchange: () => { r.from = from.value; } });
      const toVal = r.to === '24:00' ? '23:59' : (r.to || '23:59');
      const to = h('input', { type: 'time', value: toVal, onchange: () => { r.to = to.value === '23:59' ? '24:00' : to.value; } });
      let detail = null;
      if (type === 'weekly') detail = h('div.days', DAYS.map((d, di) => h('label.day', h('input', { type: 'checkbox', checked: r.days.includes(di), onchange: e => { r.days = e.target.checked ? [...new Set([...r.days, di])].sort() : r.days.filter(x => x !== di); } }), h('span', d[0] + d[1]))));
      if (type === 'date') detail = h('input', { value: r.date, placeholder: 'MM-DD', pattern: '\\d{2}-\\d{2}', onchange: e => { r.date = e.target.value; } });
      rulesEl.append(h('div.rule', h('div.row', typeSel, h('button.icon-btn', { type: 'button', 'aria-label': 'Remove rule', onclick: () => { rules.splice(i, 1); drawRules(); } }, icon('trash', 18))),
        detail, h('div.row.times', h('span', 'from'), from, h('span', 'to'), to)));
    });
    rulesEl.append(h('button.btn.sm.ghost', { type: 'button', onclick: () => { rules.push({ days: [0, 1, 2, 3, 4, 5, 6], from: '22:00', to: '06:00' }); drawRules(); } }, icon('plus', 16), h('span', 'Add time rule')));
  };
  drawRules();
  const preview = h('p.muted.small');
  const updatePreview = () => {
    const tt = collect();
    const perMile = Math.round(1609.344 / tt.inc_m * tt.inc_pence);
    const chSpeed = tt.inc_s ? (tt.inc_m / tt.inc_s * 2.236936).toFixed(1) : null;
    preview.textContent = `≈ ${money(perMile)} per mile after the initial charge` + (chSpeed ? `; waiting time charged below ${chSpeed} mph (${money(Math.round(3600 / tt.inc_s * tt.inc_pence))}/hour)` : '');
  };
  const collect = () => ({
    id: t.id, name: f.name.value, code: f.code.value,
    initial_pence: poundsToPence(f.initial.value), initial_m: Math.round(parseFloat(f.initial_yd.value || 0) * 0.9144),
    inc_pence: parseInt(f.inc.value || '20', 10), inc_m: Math.max(1, Math.round(parseFloat(f.inc_yd.value || 0) * 0.9144)), inc_s: parseInt(f.inc_s.value || '0', 10),
    min_fare_pence: poundsToPence(f.min.value), rules, priority: +f.priority.value || 0, sort: +f.sort.value || 0,
    is_default: f.is_default.checked, active: f.active.checked,
  });
  ['initial_yd', 'inc', 'inc_yd', 'inc_s'].forEach(k => f[k].addEventListener('input', updatePreview));
  updatePreview();
  const save = h('button.btn.primary', { type: 'button', onclick: async () => {
    busy(save, true);
    try { await post('tariff.save', collect()); await ctx.refreshBootstrap(); s.close(); toast('Tariff saved', 'success'); tariffs(); }
    catch (e) { toast(e.message, 'error'); busy(save, false); }
  } }, 'Save tariff');
  const s = sheet(t.id ? 'Edit tariff' : 'New tariff', h('div.form-grid',
    field('Name', f.name), field('Code (shown on meter)', f.code),
    field('Initial charge (£)', f.initial), field('…covers first (yards)', f.initial_yd, '1 mile = 1760 yards'),
    field('Increment (pence)', f.inc), field('…per (yards)', f.inc_yd),
    field('…or per seconds waiting', f.inc_s, '0 = no waiting charge'), field('Minimum fare (£)', f.min),
    h('div.full', preview),
    h('h3.full', 'When this tariff applies'), h('div.full', rulesEl),
    field('Priority', f.priority, 'Higher wins when rules overlap'), field('Display order', f.sort),
    h('label.check', f.is_default, h('span', 'Default tariff')), h('label.check', f.active, h('span', 'Active'))),
    {
      wide: true,
      actions: [
        t.id ? h('button.btn.ghost', { type: 'button', onclick: async () => {
          if (!await confirmDialog(`Turn off ${t.name}?`, { ok: 'Turn off', danger: true })) return;
          await post('tariff.delete', { id: t.id }); await ctx.refreshBootstrap(); s.close(); tariffs();
        } }, 'Turn off') : null,
        save,
      ].filter(Boolean),
    });
}

/* ------------------------------------------------------------------ Extras */
async function extras() {
  fill(page, header('Extras'), h('div.skeleton'));
  const r = await get('extra.list');
  const list = h('div.card-list');
  r.items.forEach(x => list.append(h('button.list-item', { type: 'button', onclick: () => editExtra(x) }, h('div', h('b', x.name, !x.active ? h('i.tag.bad', 'off') : null), h('small', money(x.amount))), icon('chevron', 18))));
  fill(page, header('Extras', true, h('button.btn.sm.primary', { type: 'button', onclick: () => editExtra() }, icon('plus', 16), h('span', 'Add'))),
    h('p.muted.small.pad', 'One-tap charges added on the meter (tap to add, long-press to remove). Note: card surcharges on consumer payments are not allowed in the UK.'),
    r.items.length ? list : empty('No extras yet.', 'plus'));
}

function editExtra(x = null) {
  x = x || { name: '', amount: 50, active: true, sort: 0 };
  const name = h('input', { value: x.name, maxlength: 60 });
  const amt = h('input', { value: (x.amount / 100).toFixed(2), inputmode: 'decimal' });
  const sort = h('input', { type: 'number', value: x.sort });
  const active = h('input', { type: 'checkbox', checked: x.active });
  const s = sheet(x.id ? 'Edit extra' : 'New extra', h('div.form-grid', field('Name', name), field('Amount (£)', amt), field('Order', sort), h('label.check', active, h('span', 'Active'))), {
    actions: [
      x.id ? h('button.btn.ghost', { type: 'button', onclick: async () => { await post('extra.delete', { id: x.id }); await ctx.refreshBootstrap(); s.close(); extras(); } }, 'Delete') : null,
      h('button.btn.primary', { type: 'button', onclick: async () => {
        try { await post('extra.save', { id: x.id, name: name.value, amount: poundsToPence(amt.value), sort: +sort.value, active: active.checked }); await ctx.refreshBootstrap(); s.close(); extras(); }
        catch (e) { toast(e.message, 'error'); }
      } }, 'Save'),
    ].filter(Boolean),
  });
}

/* ------------------------------------------------------------------- Users */
async function users() {
  fill(page, header('Drivers & users'), h('div.skeleton'));
  const r = await get('user.list');
  const list = h('div.card-list');
  r.items.forEach(u => list.append(h('button.list-item', { type: 'button', onclick: () => editUser(u) },
    h('div', h('b', u.name, u.role === 'admin' ? h('i.tag', 'admin') : null, !u.active ? h('i.tag.bad', 'disabled') : null, u.live_status && u.live_status !== 'offline' ? h('i.tag.ok', u.live_status) : null),
      h('small', [u.email, u.badge_no ? 'Badge ' + u.badge_no : null, ctx.vehicles.find(v => v.id === u.vehicle_id)?.reg].filter(Boolean).join(' · '))), icon('chevron', 18))));
  fill(page, header('Drivers & users', true, h('button.btn.sm.primary', { type: 'button', onclick: () => editUser() }, icon('plus', 16), h('span', 'Add'))), list);
}

function editUser(u = null) {
  u = u || { name: '', email: '', phone: '', badge_no: '', role: 'driver', vehicle_id: null, active: true };
  const form = h('form.form-grid',
    field('Name', h('input', { name: 'name', value: u.name, required: true })),
    field('Email (sign-in)', h('input', { name: 'email', type: 'email', value: u.email, required: true })),
    field('Phone', h('input', { name: 'phone', type: 'tel', value: u.phone || '' })),
    field('Badge / licence no.', h('input', { name: 'badge_no', value: u.badge_no || '' })),
    field('Role', h('select', { name: 'role' }, h('option', { value: 'driver', selected: u.role === 'driver' }, 'Driver'), h('option', { value: 'admin', selected: u.role === 'admin' }, 'Administrator'))),
    field('Vehicle', h('select', { name: 'vehicle_id' }, h('option', { value: '' }, '— None —'), ctx.vehicles.map(v => h('option', { value: v.id, selected: v.id === u.vehicle_id }, v.reg)))),
    field(u.id ? 'New password' : 'Password', h('input', { name: 'password', type: 'password', autocomplete: 'new-password', minlength: 8, placeholder: u.id ? 'Leave blank to keep' : 'At least 8 characters' })),
    h('label.check', h('input', { type: 'checkbox', name: 'active', checked: u.active }), h('span', 'Account active')));
  const s = sheet(u.id ? 'Edit user' : 'New user', form, {
    wide: true,
    actions: [h('button.btn.primary', { type: 'button', onclick: async () => {
      try { await post('user.save', { ...formData(form), id: u.id }); s.close(); toast('Saved', 'success'); users(); }
      catch (e) { toast(e.message, 'error'); }
    } }, 'Save')],
  });
}

/* ---------------------------------------------------------------- Vehicles */
async function vehicles() {
  fill(page, header('Vehicles'), h('div.skeleton'));
  const r = await get('vehicle.list');
  const list = h('div.card-list');
  r.items.forEach(v => list.append(h('button.list-item', { type: 'button', onclick: () => editVehicle(v) },
    h('div', h('b', v.reg, !v.active ? h('i.tag.bad', 'off road') : null, v.wheelchair ? h('i.tag', 'WAV') : null),
      h('small', [[v.colour, v.make, v.model].filter(Boolean).join(' '), v.plate_no ? 'Plate ' + v.plate_no : null, v.seats + ' seats'].filter(Boolean).join(' · '))), icon('chevron', 18))));
  fill(page, header('Vehicles', true, h('button.btn.sm.primary', { type: 'button', onclick: () => editVehicle() }, icon('plus', 16), h('span', 'Add'))),
    r.items.length ? list : empty('No vehicles yet.', 'car'));
}

function editVehicle(v = null) {
  v = v || { reg: '', make: '', model: '', colour: '', plate_no: '', seats: 4, wheelchair: false, active: true };
  const form = h('form.form-grid',
    field('Registration', h('input', { name: 'reg', value: v.reg, required: true, style: { textTransform: 'uppercase' } })),
    field('Council plate no.', h('input', { name: 'plate_no', value: v.plate_no || '' })),
    field('Make', h('input', { name: 'make', value: v.make || '' })),
    field('Model', h('input', { name: 'model', value: v.model || '' })),
    field('Colour', h('input', { name: 'colour', value: v.colour || '' })),
    field('Passenger seats', h('input', { name: 'seats', type: 'number', min: 1, max: 16, value: v.seats })),
    h('label.check', h('input', { type: 'checkbox', name: 'wheelchair', checked: v.wheelchair }), h('span', 'Wheelchair accessible')),
    h('label.check', h('input', { type: 'checkbox', name: 'active', checked: v.active }), h('span', 'In service')));
  const s = sheet(v.id ? 'Edit vehicle' : 'New vehicle', form, {
    wide: true,
    actions: [h('button.btn.primary', { type: 'button', onclick: async () => {
      try { await post('vehicle.save', { ...formData(form), id: v.id }); await ctx.refreshBootstrap(); s.close(); toast('Saved', 'success'); vehicles(); }
      catch (e) { toast(e.message, 'error'); }
    } }, 'Save')],
  });
}

/* ------------------------------------------------------------ Booking link */
function bookingLink() {
  const url = ctx.config.app_url + '/book.html';
  fill(page, header('Customer booking page'),
    h('section.card',
      h('p', 'Customers can get an instant quote, book a taxi and track their driver live at:'),
      h('p.linkbox', h('a', { href: url, target: '_blank', rel: 'noopener' }, url)),
      h('div.row',
        h('button.btn.primary', { type: 'button', onclick: async () => { try { await navigator.clipboard.writeText(url); toast('Link copied', 'success'); } catch { toast(url); } } }, icon('link', 18), h('span', 'Copy link')),
        navigator.share ? h('button.btn', { type: 'button', onclick: () => navigator.share({ title: ctx.config.company_name, url }).catch(() => {}) }, icon('share', 18), h('span', 'Share')) : null),
      h('p.muted.small', ctx.settings.booking_enabled === '1' ? 'Online booking is ON. New bookings appear under Jobs for all on-duty drivers.' : 'Online booking is currently OFF (Company & receipts → Online booking).')));
}

/* ---------------------------------------------------------------- Live map */
let liveMap = null, liveTimer = null, liveLayer = null, liveFitted = false;
function live() {
  const mapEl = h('div.live-map');
  const listEl = h('div.live-list');
  fill(page, header('Live map', true, h('button.icon-btn', { type: 'button', 'aria-label': 'Refresh', onclick: refresh }, icon('refresh'))), mapEl, listEl);
  if (liveMap) { liveMap.remove(); liveMap = null; }
  liveFitted = false;
  requestAnimationFrame(() => {
    liveMap = track(createMap(mapEl, { center: ctx.config.default_center, zoom: 11 }));
    liveLayer = L.featureGroup().addTo(liveMap);
    refresh();
  });
  clearInterval(liveTimer);
  liveTimer = setInterval(() => { if (location.hash === '#/more/live' && !document.hidden) refresh(); else clearInterval(liveTimer); }, 10000);
  async function refresh() {
    try {
      const r = await get('live');
      liveLayer.clearLayers();
      clear(listEl);
      const colors = { available: '#2ecc71', busy: '#ffc400', offline: '#8b93a1' };
      r.drivers.forEach(d => {
        if (d.lat != null) liveLayer.addLayer(L.marker([d.lat, d.lng], { icon: dotIcon(colors[d.status] || '#4da3ff', d.name.slice(0, 1)) }).bindTooltip(`${d.name} · ${d.reg || ''} · ${d.status} · ${timeOnly(d.updated_at)}`));
      });
      r.bookings.forEach(b => { if (b.pickup.lat != null) liveLayer.addLayer(L.circleMarker([b.pickup.lat, b.pickup.lng], { radius: 7, color: '#4da3ff', weight: 3, fillOpacity: 0.3 }).bindTooltip(`${b.customer_name} · ${timeOnly(b.pickup_at)} · ${b.status}`)); });
      if (!liveFitted && liveLayer.getLayers().length) { fit(liveMap, liveLayer, 40); liveFitted = true; }
      listEl.append(h('h3', `${r.drivers.length} driver${r.drivers.length === 1 ? '' : 's'} on duty · ${r.bookings.length} active booking${r.bookings.length === 1 ? '' : 's'}`),
        r.drivers.length ? h('div.card-list', r.drivers.map(d => h('div.list-item', h('div', h('b', d.name), h('small', `${d.reg || 'No vehicle'} · last seen ${timeOnly(d.updated_at)}`)), h('i.tag' + (d.status === 'available' ? '.ok' : ''), d.status)))) : empty('No drivers on duty.', 'car'));
    } catch (e) { toast(e.message, 'error'); }
  }
}

function show(args) {
  const sub = args[0] || '';
  const adminOnly = ['company', 'email', 'tariffs', 'extras', 'users', 'vehicles', 'live', 'booking'];
  if (adminOnly.includes(sub) && !isAdmin()) { location.hash = '#/more'; return; }
  const run = { profile, app: appSettings, company, email, tariffs, extras, users, vehicles, live, booking: bookingLink }[sub] || menu;
  Promise.resolve(run()).catch(e => fill(page, header('Error'), empty(e.message, 'wifiOff')));
  window.scrollTo(0, 0);
}

export default { mount, show };
