<?php
/**
 * Booking helpers shared by the public booking page and the driver app.
 */
require_once __DIR__ . '/mailer.php';

const BOOKING_ACTIVE = ['pending', 'accepted', 'en_route', 'arrived', 'on_trip'];

function booking_out(array $b, $full = true)
{
    $o = [
        'id' => (int)$b['id'],
        'status' => $b['status'],
        'source' => $b['source'],
        'pickup' => ['label' => $b['pickup_address'], 'lat' => $b['pickup_lat'] !== null ? (float)$b['pickup_lat'] : null, 'lng' => $b['pickup_lng'] !== null ? (float)$b['pickup_lng'] : null],
        'dropoff' => ['label' => $b['dropoff_address'], 'lat' => $b['dropoff_lat'] !== null ? (float)$b['dropoff_lat'] : null, 'lng' => $b['dropoff_lng'] !== null ? (float)$b['dropoff_lng'] : null],
        'pickup_at' => iso($b['pickup_at']),
        'passengers' => (int)$b['passengers'],
        'luggage' => (int)$b['luggage'],
        'notes' => $b['notes'],
        'quote_pence' => $b['quote_pence'] !== null ? (int)$b['quote_pence'] : null,
        'quote_high_pence' => $b['quote_high_pence'] !== null ? (int)$b['quote_high_pence'] : null,
        'distance_m' => $b['distance_m'] !== null ? (int)$b['distance_m'] : null,
        'duration_s' => $b['duration_s'] !== null ? (int)$b['duration_s'] : null,
        'polyline' => $b['route_polyline'],
        'driver_id' => $b['driver_id'] ? (int)$b['driver_id'] : null,
        'driver_name' => $b['driver_name'] ?? null,
        'trip_id' => $b['trip_id'] ? (int)$b['trip_id'] : null,
        'created_at' => iso($b['created_at']),
        'updated_at' => iso($b['updated_at']),
    ];
    if ($full) {
        $o['customer_name'] = $b['customer_name'];
        $o['customer_phone'] = $b['customer_phone'];
        $o['customer_email'] = $b['customer_email'];
        $o['token'] = $b['token'];
        $o['track_url'] = app_url() . '/book.html#t=' . $b['token'];
    }
    return $o;
}

function booking_get($id)
{
    return row('SELECT b.*, u.name AS driver_name FROM bookings b LEFT JOIN users u ON u.id = b.driver_id WHERE b.id = ?', [$id]);
}

/** Route + fare range between two points at a given time. */
function booking_quote($pLat, $pLng, $dLat, $dLng, $ts = null)
{
    $route = geo_route([[$pLat, $pLng], [$dLat, $dLng]]);
    $t = pick_tariff(tariffs_active(), $ts);
    if (!$t) fail('No tariffs have been configured yet.', 503);
    $low = estimate_fare($t, $route['distance_m'], $route['duration_s']);
    $high = estimate_fare($t, $route['distance_m'] * 1.05, $route['duration_s'] * 1.5);
    return $route + [
        'fare_low' => $low,
        'fare_high' => max($high, $low),
        'tariff' => ['id' => $t['id'], 'name' => $t['name'], 'code' => $t['code']],
    ];
}

function booking_status_label($s)
{
    $m = [
        'pending' => 'Waiting for a driver', 'accepted' => 'Driver assigned', 'en_route' => 'Driver on the way',
        'arrived' => 'Driver has arrived', 'on_trip' => 'On your journey', 'completed' => 'Journey complete',
        'cancelled' => 'Cancelled', 'no_show' => 'Marked as no-show', 'rejected' => 'Could not be fulfilled',
    ];
    return $m[$s] ?? $s;
}

/** Email the customer about a booking event (best effort, deferred). */
function booking_notify(array $b, $event)
{
    if (!$b['customer_email'] || !mail_configured()) return;
    defer(function () use ($b, $event) {
        $b = booking_get($b['id']);
        $e = function ($s) { return htmlspecialchars((string)$s, ENT_QUOTES, 'UTF-8'); };
        $url = app_url() . '/book.html#t=' . $b['token'];
        $when = local_time($b['pickup_at'], 'D j M Y, H:i');
        if ($event === 'created') {
            $subject = 'Booking received - ' . $when;
            $lead = 'Thanks, we have received your booking. We will let you know when a driver accepts it.';
        } elseif ($event === 'accepted') {
            $v = $b['driver_id'] ? row('SELECT v.* FROM users u JOIN vehicles v ON v.id = u.vehicle_id WHERE u.id = ?', [$b['driver_id']]) : null;
            $subject = 'Your taxi is confirmed - ' . $when;
            $lead = 'Good news: ' . explode(' ', (string)$b['driver_name'])[0] . ' will pick you up.' .
                ($v ? ' Look out for a ' . trim($v['colour'] . ' ' . $v['make'] . ' ' . $v['model']) . ' (' . strtoupper($v['reg']) . ').' : '');
        } else {
            $subject = 'Booking update: ' . booking_status_label($b['status']);
            $lead = 'Your booking status is now: ' . booking_status_label($b['status']) . '.';
        }
        $html = '<div style="font-family:-apple-system,Segoe UI,Helvetica,Arial,sans-serif;max-width:520px;margin:auto;padding:20px">' .
            '<h2 style="margin:0 0 12px">' . $e(setting('company_name')) . '</h2><p>' . $e($lead) . '</p>' .
            '<p><b>Pick-up:</b> ' . $e($b['pickup_address']) . '<br><b>When:</b> ' . $e($when) .
            ($b['dropoff_address'] ? '<br><b>Destination:</b> ' . $e($b['dropoff_address']) : '') . '</p>' .
            '<p><a href="' . $e($url) . '" style="display:inline-block;background:#FFC400;color:#111;padding:12px 18px;border-radius:8px;text-decoration:none;font-weight:700">Track your booking</a></p>' .
            '<p style="color:#666;font-size:12px">' . $e(setting('company_phone')) . '</p></div>';
        $text = $lead . "\n\nPick-up: {$b['pickup_address']}\nWhen: $when\n" . ($b['dropoff_address'] ? "Destination: {$b['dropoff_address']}\n" : '') . "\nTrack: $url";
        send_mail($b['customer_email'], $subject, $html, $text);
    });
}
