// Receipt actions: share PDF (iOS share sheet), email, text, open, save route.
import { h, icon, money, toast, sheet, promptDialog, busy, clear, dist, clock, fill } from '../util.js';
import { blob, post } from '../api.js';
import { ctx } from '../ctx.js';

function pdfName(trip) { return `receipt-${trip.ref}.pdf`; }

/** Prefetch the PDF so the share sheet can open inside the tap (Safari requires it). */
function prefetch(trip) {
  if (!trip._pdf) trip._pdf = blob('trip.pdf', { id: trip.id }).then(b => new File([b], pdfName(trip), { type: 'application/pdf' })).catch(e => { trip._pdf = null; throw e; });
  return trip._pdf;
}

export async function sharePdf(trip, btn) {
  let file = trip._pdfFile;
  try {
    if (!file) { busy(btn, true); file = trip._pdfFile = await prefetch(trip); busy(btn, false); }
    if (navigator.canShare && navigator.canShare({ files: [file] })) {
      await navigator.share({ files: [file], title: `Receipt ${trip.ref}`, text: `${ctx.config.company_name} receipt ${trip.ref} – ${money(trip.total_pence)}` });
      return;
    }
    if (navigator.share && trip.receipt_url) {
      await navigator.share({ title: `Receipt ${trip.ref}`, text: `Your receipt from ${ctx.config.company_name}`, url: trip.receipt_url });
      return;
    }
    downloadFile(file);
  } catch (e) {
    busy(btn, false);
    if (e.name === 'AbortError') return;
    if (e.name === 'NotAllowedError' && trip.receipt_url && navigator.share) {
      // Lost the tap gesture while downloading: share the link instead.
      try { await navigator.share({ title: `Receipt ${trip.ref}`, url: trip.receipt_url }); } catch { /* cancelled */ }
      return;
    }
    toast(e.message || 'Could not share the receipt', 'error');
  }
}

function downloadFile(file) {
  const url = URL.createObjectURL(file);
  const a = h('a', { href: url, download: file.name });
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 30000);
}

export async function emailReceipt(trip) {
  const to = await promptDialog('Email receipt', { label: 'Passenger email', type: 'email', value: trip.passenger_email || '', ok: 'Send', inputmode: 'email' });
  if (!to) return;
  try {
    await post('trip.email', { id: trip.id, email: to });
    trip.passenger_email = to;
    toast(`Receipt sent to ${to}`, 'success');
  } catch (e) {
    if (e.code === 'mail_not_configured' || e.code === 'mail_failed') {
      // Fall back to the phone's own mail app with a link to the PDF.
      const body = `Hello,\n\nHere is your receipt ${trip.ref} for ${money(trip.total_pence)}:\n${trip.receipt_url}\n\nThank you,\n${ctx.config.company_name}`;
      location.href = `mailto:${encodeURIComponent(to)}?subject=${encodeURIComponent('Your receipt ' + trip.ref)}&body=${encodeURIComponent(body)}`;
      if (e.code === 'mail_failed') toast('Server email failed – opened your mail app instead', 'info', 5000);
    } else toast(e.message, 'error');
  }
}

export function textReceipt(trip) {
  const body = `Your ${ctx.config.company_name} receipt ${trip.ref} (${money(trip.total_pence)}): ${trip.receipt_url}`;
  const to = trip.passenger_phone ? trip.passenger_phone.replace(/\s/g, '') : '';
  location.href = `sms:${to}${/iP(hone|ad)/.test(navigator.userAgent) ? '&' : '?'}body=${encodeURIComponent(body)}`;
}

export async function copyLink(trip) {
  try { await navigator.clipboard.writeText(trip.receipt_url); toast('Receipt link copied', 'success'); }
  catch { promptDialog('Receipt link', { value: trip.receipt_url, ok: 'Done' }); }
}

export async function saveRouteFromTrip(trip) {
  const name = await promptDialog('Save route', { label: 'Route name', value: [trip.start_address, trip.end_address].filter(Boolean).map(s => s.split(',')[0]).join(' → ') || 'Saved route' });
  if (!name) return;
  try { await post('route.fromTrip', { trip_id: trip.id, name }); toast('Route saved', 'success'); }
  catch (e) { toast(e.message, 'error'); }
}

/** Buttons used on the receipt sheet and the trip detail page. */
export function receiptButtons(trip, { compact = false } = {}) {
  prefetch(trip).then(f => { trip._pdfFile = f; }).catch(() => {});
  const shareBtn = h('button.btn.primary', { type: 'button', onclick: () => sharePdf(trip, shareBtn) }, icon('share', 18), h('span', 'Share PDF'));
  return h('div.receipt-actions' + (compact ? '.compact' : ''),
    shareBtn,
    h('button.btn', { type: 'button', onclick: () => emailReceipt(trip) }, icon('mail', 18), h('span', 'Email')),
    h('button.btn', { type: 'button', onclick: () => textReceipt(trip) }, icon('phone', 18), h('span', 'Text link')),
    h('a.btn', { href: trip.receipt_url, target: '_blank', rel: 'noopener' }, icon('pdf', 18), h('span', 'Open PDF')),
    h('button.btn', { type: 'button', onclick: () => copyLink(trip) }, icon('link', 18), h('span', 'Copy link')),
    h('button.btn', { type: 'button', onclick: () => saveRouteFromTrip(trip) }, icon('star', 18), h('span', 'Save route')));
}

/** Shown after completing a trip. */
export function receiptSheet(trip, { offline = false, snapshot = null, pending = null, emailedTo = null } = {}) {
  const body = h('div.receipt-done');
  const draw = (t, waiting) => {
    const total = t ? t.total_pence : snapshot.total_pence;
    fill(body,
      h('div.done-tick', icon('check', 36)),
      h('div.done-total', money(total)),
      h('p.muted', t ? `Receipt ${t.ref} · ${dist(t.distance_m)} · ${clock(t.duration_s)}` : `${dist(snapshot.distance_m)} · ${clock(snapshot.duration_s)}`),
      emailedTo ? h('p.ok-note', icon('mail', 16), ` Receipt is being emailed to ${emailedTo}`) : null,
      waiting ? h('p.warn-note', icon('wifiOff', 16), ' Saved on this phone. The receipt will be ready as soon as you are back online.') : null,
      t ? receiptButtons(t) : null);
  };
  draw(trip, offline || !trip);
  const s = sheet('Trip complete', body, {
    actions: [h('button.btn.primary.block', { type: 'button', onclick: () => s.close() }, 'New hire')],
  });
  if ((offline || !trip) && pending) {
    pending.then(r => { if (r && r.trip) { emailedTo = r.emailed_to; draw(r.trip, false); toast('Trip synced – receipt ready', 'success'); } }).catch(() => {});
  }
  return s;
}
