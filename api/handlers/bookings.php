<?php
require_once APP_ROOT . '/api/lib/booking.php';

function h_booking_list(array $in)
{
    $u = require_user();
    $scope = in_str($in, 'scope', 12) ?: 'open';
    $sel = 'SELECT b.*, u.name AS driver_name FROM bookings b LEFT JOIN users u ON u.id = b.driver_id';
    if ($scope === 'open') {
        $items = rows("$sel WHERE b.status = 'pending' AND b.driver_id IS NULL AND b.pickup_at > ? ORDER BY b.pickup_at LIMIT 100",
            [gmdate('Y-m-d H:i:s', time() - 3 * 3600)]);
    } elseif ($scope === 'mine') {
        $items = rows("$sel WHERE b.driver_id = ? AND b.status IN ('pending','accepted','en_route','arrived','on_trip') ORDER BY b.pickup_at LIMIT 100", [$u['id']]);
    } elseif ($scope === 'all' && is_admin($u)) {
        $items = rows("$sel WHERE b.status IN ('pending','accepted','en_route','arrived','on_trip') ORDER BY b.pickup_at LIMIT 300");
    } else { // history
        $where = is_admin($u) ? '1=1' : 'b.driver_id = ' . (int)$u['id'];
        $items = rows("$sel WHERE $where AND b.status IN ('completed','cancelled','no_show','rejected') ORDER BY b.pickup_at DESC LIMIT 100");
    }
    return ['items' => array_map('booking_out', $items)];
}

function booking_for_user($id, array $u, $allowOpen = true)
{
    $b = booking_get($id);
    if (!$b) fail('Booking not found', 404);
    if (is_admin($u) || (int)$b['driver_id'] === (int)$u['id']) return $b;
    if ($allowOpen && $b['status'] === 'pending' && !$b['driver_id']) return $b;
    fail('This booking has been taken by another driver.', 409, 'taken');
}

function h_booking_get(array $in)
{
    $u = require_user();
    return ['booking' => booking_out(booking_for_user(in_int($in, 'id', 0), $u))];
}

function h_booking_create(array $in)
{
    $u = require_user();
    $p = isset($in['pickup']) && is_array($in['pickup']) ? $in['pickup'] : [];
    $d = isset($in['dropoff']) && is_array($in['dropoff']) ? $in['dropoff'] : [];
    $pickupLabel = str_cut(trim((string)($p['label'] ?? '')), 255);
    if ($pickupLabel === '') fail('Enter a pick-up address', 422);
    $when = to_dt($in['pickup_at'] ?? null) ?: now();
    $pl = in_lat($p['lat'] ?? null); $pg = in_lng($p['lng'] ?? null);
    $dl = in_lat($d['lat'] ?? null); $dg = in_lng($d['lng'] ?? null);
    $quote = null;
    if ($pl !== null && $dl !== null) {
        try { $quote = booking_quote($pl, $pg, $dl, $dg, strtotime($when . ' UTC')); } catch (Throwable $e) { $quote = null; }
    }
    $assign = in_bool($in, 'assign_self');
    $driverId = $assign ? (int)$u['id'] : (is_admin($u) ? in_int($in, 'driver_id') : null);
    $id = insert('bookings', [
        'token' => token(16),
        'source' => 'phone',
        'status' => $driverId ? 'accepted' : 'pending',
        'customer_name' => in_str($in, 'customer_name', 120, true),
        'customer_phone' => in_nstr($in, 'customer_phone', 40),
        'customer_email' => in_email($in, 'customer_email'),
        'pickup_address' => $pickupLabel,
        'pickup_lat' => $pl, 'pickup_lng' => $pg,
        'dropoff_address' => isset($d['label']) ? str_cut(trim((string)$d['label']), 255) : null,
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
        'driver_id' => $driverId ?: null,
        'created_by' => $u['id'],
        'created_at' => now(),
        'updated_at' => now(),
    ]);
    $b = booking_get($id);
    booking_notify($b, $driverId ? 'accepted' : 'created');
    return ['booking' => booking_out($b)];
}

function h_booking_accept(array $in)
{
    $u = require_user();
    $id = in_int($in, 'id', 0);
    $n = q("UPDATE bookings SET status = 'accepted', driver_id = ?, updated_at = ? WHERE id = ? AND status = 'pending' AND (driver_id IS NULL OR driver_id = ?)",
        [$u['id'], now(), $id, $u['id']])->rowCount();
    if (!$n) fail('Sorry, this job has already been taken or cancelled.', 409, 'taken');
    $b = booking_get($id);
    booking_notify($b, 'accepted');
    return ['booking' => booking_out($b)];
}

function h_booking_release(array $in)
{
    $u = require_user();
    $b = booking_for_user(in_int($in, 'id', 0), $u, false);
    if (!in_array($b['status'], ['accepted', 'en_route', 'arrived'], true)) fail('This booking cannot be released now', 422);
    q("UPDATE bookings SET status = 'pending', driver_id = NULL, updated_at = ? WHERE id = ?", [now(), $b['id']]);
    return ['booking' => booking_out(booking_get($b['id']))];
}

function h_booking_status(array $in)
{
    $u = require_user();
    $b = booking_for_user(in_int($in, 'id', 0), $u, false);
    $to = in_str($in, 'status', 12, true);
    $allowed = [
        'accepted' => ['en_route', 'arrived', 'cancelled', 'no_show'],
        'en_route' => ['arrived', 'cancelled', 'no_show', 'accepted'],
        'arrived' => ['no_show', 'cancelled', 'en_route'],
        'pending' => ['cancelled', 'rejected'],
        'on_trip' => [],
    ];
    if (!in_array($to, $allowed[$b['status']] ?? [], true) && !(is_admin($u) && in_array($to, ['cancelled', 'rejected', 'completed'], true))) {
        fail('Cannot change a booking from ' . $b['status'] . ' to ' . $to, 422);
    }
    q('UPDATE bookings SET status = ?, updated_at = ? WHERE id = ?', [$to, now(), $b['id']]);
    $b = booking_get($b['id']);
    if (in_array($to, ['en_route', 'arrived', 'cancelled', 'rejected'], true)) booking_notify($b, $to);
    return ['booking' => booking_out($b)];
}

function h_booking_assign(array $in)
{
    require_admin();
    $b = booking_get(in_int($in, 'id', 0));
    if (!$b) fail('Booking not found', 404);
    $driverId = in_int($in, 'driver_id');
    if ($driverId && !val("SELECT id FROM users WHERE id = ? AND active = 1", [$driverId])) fail('Unknown driver', 422);
    $status = $driverId ? (in_array($b['status'], ['pending', 'accepted'], true) ? 'accepted' : $b['status']) : 'pending';
    q('UPDATE bookings SET driver_id = ?, status = ?, updated_at = ? WHERE id = ?', [$driverId ?: null, $status, now(), $b['id']]);
    $b = booking_get($b['id']);
    if ($driverId) booking_notify($b, 'accepted');
    return ['booking' => booking_out($b)];
}
