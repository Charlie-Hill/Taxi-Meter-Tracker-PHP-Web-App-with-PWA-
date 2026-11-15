<?php
/**
 * Unauthenticated endpoints used by the customer booking/tracking page.
 */
require_once APP_ROOT . '/api/lib/booking.php';
require_once APP_ROOT . '/api/handlers/app.php';

function h_public_config(array $in)
{
    return client_config() + [
        'company_email' => setting('company_email'),
        'booking_notice_text' => setting('booking_notice_text'),
        'licence_type' => setting('licence_type'),
        'licensing_authority' => setting('licensing_authority'),
    ];
}

function h_public_quote(array $in)
{
    rate_limit('quote:' . client_ip(), 40, 600);
    $pl = in_lat($in['pickup']['lat'] ?? null); $pg = in_lng($in['pickup']['lng'] ?? null);
    $dl = in_lat($in['dropoff']['lat'] ?? null); $dg = in_lng($in['dropoff']['lng'] ?? null);
    if ($pl === null || $pg === null || $dl === null || $dg === null) fail('Choose a pick-up and destination', 422);
    if (haversine($pl, $pg, $dl, $dg) > 800000) fail('That journey is too long to quote online - please call us.', 422);
    $ts = isset($in['pickup_at']) ? strtotime((string)to_dt($in['pickup_at']) . ' UTC') : time();
    return booking_quote($pl, $pg, $dl, $dg, $ts ?: time());
}

function h_public_book(array $in)
{
    if (setting('booking_enabled') !== '1') fail('Online booking is currently unavailable. Please call us.', 503);
    if (!empty($in['website'])) fail('Booking rejected', 422); // honeypot
    rate_limit('book:' . client_ip(), 6, 1800);

    $name = in_str($in, 'customer_name', 120, true);
    $phone = in_str($in, 'customer_phone', 40, true);
    if (strlen(preg_replace('/\D/', '', $phone)) < 10) fail('Please enter a valid phone number so the driver can contact you.', 422);
    $email = in_email($in, 'customer_email');
    $p = isset($in['pickup']) && is_array($in['pickup']) ? $in['pickup'] : [];
    $d = isset($in['dropoff']) && is_array($in['dropoff']) ? $in['dropoff'] : [];
    $pl = in_lat($p['lat'] ?? null); $pg = in_lng($p['lng'] ?? null);
    if ($pl === null || $pg === null || empty($p['label'])) fail('Choose your pick-up location from the list or the map.', 422);
    $dl = in_lat($d['lat'] ?? null); $dg = in_lng($d['lng'] ?? null);

    $when = to_dt($in['pickup_at'] ?? null) ?: now();
    $ts = strtotime($when . ' UTC');
    if ($ts < time() - 600) $when = now();
    if ($ts > time() + 90 * 86400) fail('Bookings can be made up to 90 days ahead.', 422);

    $quote = null;
    if ($dl !== null && $dg !== null) {
        try { $quote = booking_quote($pl, $pg, $dl, $dg, strtotime($when . ' UTC')); } catch (Throwable $e) { $quote = null; }
    }
    $token = token(16);
    $id = insert('bookings', [
        'token' => $token,
        'source' => 'web',
        'status' => 'pending',
        'customer_name' => $name,
        'customer_phone' => $phone,
        'customer_email' => $email,
        'pickup_address' => str_cut(trim((string)$p['label']), 255),
        'pickup_lat' => $pl, 'pickup_lng' => $pg,
        'dropoff_address' => !empty($d['label']) ? str_cut(trim((string)$d['label']), 255) : null,
        'dropoff_lat' => $dl, 'dropoff_lng' => $dg,
        'pickup_at' => $when,
        'passengers' => in_int($in, 'passengers', 1, 1, 16),
        'luggage' => in_int($in, 'luggage', 0, 0, 20),
        'notes' => in_nstr($in, 'notes', 500),
        'quote_pence' => $quote ? $quote['fare_low'] : null,
        'quote_high_pence' => $quote ? $quote['fare_high'] : null,
        'distance_m' => $quote ? $quote['distance_m'] : null,
        'duration_s' => $quote ? $quote['duration_s'] : null,
        'route_polyline' => $quote ? $quote['polyline'] : null,
        'created_at' => now(),
        'updated_at' => now(),
    ]);
    booking_notify(booking_get($id), 'created');
    return ['token' => $token];
}

function h_public_track(array $in)
{
    $tok = in_str($in, 't', 32);
    if (!preg_match('/^[a-f0-9]{32}$/', $tok)) fail('Booking not found', 404);
    rate_limit('track:' . client_ip(), 120, 600);
    $b = row('SELECT b.*, u.name AS driver_name FROM bookings b LEFT JOIN users u ON u.id = b.driver_id WHERE b.token = ?', [$tok]);
    if (!$b) fail('Booking not found', 404);
    $out = booking_out($b, false);
    $out['status_label'] = booking_status_label($b['status']);
    $out['customer_name'] = $b['customer_name'];
    $out['driver_name'] = $b['driver_name'] ? explode(' ', $b['driver_name'])[0] : null;
    $out['driver'] = null;
    $out['vehicle'] = null;
    $out['eta_s'] = null;
    $out['receipt_url'] = null;
    $out['can_cancel'] = in_array($b['status'], ['pending', 'accepted'], true);
    $out['company_phone'] = setting('company_phone');

    if ($b['driver_id']) {
        $v = row('SELECT v.* FROM users u JOIN vehicles v ON v.id = u.vehicle_id WHERE u.id = ?', [$b['driver_id']]);
        if ($v) $out['vehicle'] = ['desc' => trim($v['colour'] . ' ' . $v['make'] . ' ' . $v['model']), 'reg' => strtoupper($v['reg']), 'plate_no' => $v['plate_no']];
        if (in_array($b['status'], ['accepted', 'en_route', 'arrived', 'on_trip'], true)) {
            $ds = row('SELECT * FROM driver_status WHERE user_id = ? AND updated_at > ? AND lat IS NOT NULL',
                [$b['driver_id'], gmdate('Y-m-d H:i:s', time() - 300)]);
            if ($ds) {
                $out['driver'] = ['lat' => (float)$ds['lat'], 'lng' => (float)$ds['lng'], 'heading' => $ds['heading'] !== null ? (float)$ds['heading'] : null, 'updated_at' => iso($ds['updated_at'])];
                $target = $b['status'] === 'on_trip' ? [$b['dropoff_lat'], $b['dropoff_lng']] : [$b['pickup_lat'], $b['pickup_lng']];
                if ($target[0] !== null && in_array($b['status'], ['accepted', 'en_route', 'on_trip'], true)) {
                    try {
                        // Rounded to ~100 m so repeated polls hit the route cache.
                        $r = geo_route([[round($ds['lat'], 3), round($ds['lng'], 3)], [(float)$target[0], (float)$target[1]]]);
                        $out['eta_s'] = $r['duration_s'];
                    } catch (Throwable $e) {
                        $out['eta_s'] = (int)(haversine($ds['lat'], $ds['lng'], $target[0], $target[1]) * 1.3 / 9);
                    }
                }
            }
        }
    }
    if ($b['status'] === 'completed' && $b['trip_id']) {
        $rt = val('SELECT receipt_token FROM trips WHERE id = ?', [$b['trip_id']]);
        if ($rt) $out['receipt_url'] = app_url() . '/receipt.php?t=' . $rt;
    }
    return $out;
}

function h_public_cancel(array $in)
{
    $tok = in_str($in, 't', 32);
    $b = preg_match('/^[a-f0-9]{32}$/', $tok) ? row('SELECT * FROM bookings WHERE token = ?', [$tok]) : null;
    if (!$b) fail('Booking not found', 404);
    if (!in_array($b['status'], ['pending', 'accepted'], true)) fail('This booking can no longer be cancelled online. Please call us.', 422);
    q("UPDATE bookings SET status = 'cancelled', updated_at = ? WHERE id = ?", [now(), $b['id']]);
    return ['cancelled' => true];
}
