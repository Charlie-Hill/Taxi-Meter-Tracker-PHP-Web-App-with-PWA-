<?php
require_once APP_ROOT . '/api/lib/receipt.php';
require_once APP_ROOT . '/api/lib/mailer.php';

const PAYMENT_METHODS = ['cash', 'card', 'account', 'app', 'other', 'unpaid'];

function trip_out(array $t, $withRoute = false)
{
    $o = [
        'id' => (int)$t['id'],
        'uuid' => $t['uuid'],
        'ref' => receipt_number($t),
        'status' => $t['status'],
        'driver_id' => (int)$t['driver_id'],
        'driver_name' => $t['driver_name'] ?? null,
        'vehicle_id' => $t['vehicle_id'] ? (int)$t['vehicle_id'] : null,
        'vehicle_reg' => $t['vehicle_reg'] ?? null,
        'booking_id' => $t['booking_id'] ? (int)$t['booking_id'] : null,
        'started_at' => iso($t['started_at']),
        'ended_at' => iso($t['ended_at']),
        'start' => $t['start_lat'] !== null ? [(float)$t['start_lat'], (float)$t['start_lng']] : null,
        'end' => $t['end_lat'] !== null ? [(float)$t['end_lat'], (float)$t['end_lng']] : null,
        'start_address' => $t['start_address'],
        'end_address' => $t['end_address'],
        'distance_m' => (int)$t['distance_m'],
        'duration_s' => (int)$t['duration_s'],
        'waiting_s' => (int)$t['waiting_s'],
        'tariff_log' => json_decode($t['tariff_log'] ?: '[]', true) ?: [],
        'fare_pence' => (int)$t['fare_pence'],
        'extras' => json_decode($t['extras_json'] ?: '[]', true) ?: [],
        'extras_pence' => (int)$t['extras_pence'],
        'min_fare_adj_pence' => (int)$t['min_fare_adj_pence'],
        'tip_pence' => (int)$t['tip_pence'],
        'discount_pence' => (int)$t['discount_pence'],
        'total_pence' => (int)$t['total_pence'],
        'payment_method' => $t['payment_method'],
        'passenger_name' => $t['passenger_name'],
        'passenger_email' => $t['passenger_email'],
        'passenger_phone' => $t['passenger_phone'],
        'notes' => $t['notes'],
        'receipt_url' => $t['receipt_token'] ? receipt_url($t) : null,
        'receipt_emailed_at' => iso($t['receipt_emailed_at']),
    ];
    if ($withRoute) {
        $pts = trip_route_points($t);
        $o['polyline'] = $pts ? polyline_encode($pts) : null;
    }
    return $o;
}

function trip_for_user($id, array $u)
{
    $t = trip_full($id);
    if (!$t || (!is_admin($u) && (int)$t['driver_id'] !== (int)$u['id'])) fail('Trip not found', 404);
    return $t;
}

function valid_uuid($s)
{
    return is_string($s) && preg_match('/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i', $s);
}

function trip_by_uuid($uuid, array $u)
{
    if (!valid_uuid($uuid)) fail('Invalid trip id', 422);
    $t = row('SELECT * FROM trips WHERE uuid = ?', [strtolower($uuid)]);
    if ($t && (int)$t['driver_id'] !== (int)$u['id'] && !is_admin($u)) fail('Trip belongs to another driver', 403);
    return $t;
}

function set_driver_status($uid, $status)
{
    q('INSERT INTO driver_status (user_id, status, updated_at) VALUES (?, ?, ?)
       ON DUPLICATE KEY UPDATE status = VALUES(status), updated_at = VALUES(updated_at)', [$uid, $status, now()]);
}

/** Create the trip if it does not exist yet (idempotent). */
function trip_ensure(array $in, array $u)
{
    $uuid = strtolower((string)($in['uuid'] ?? ''));
    $t = trip_by_uuid($uuid, $u);
    if ($t) return $t;
    $vehicleId = in_int($in, 'vehicle_id', $u['vehicle_id'] ? (int)$u['vehicle_id'] : null);
    if ($vehicleId && !val('SELECT id FROM vehicles WHERE id = ?', [$vehicleId])) $vehicleId = null;
    $bookingId = in_int($in, 'booking_id');
    if ($bookingId) {
        $b = row('SELECT * FROM bookings WHERE id = ?', [$bookingId]);
        if (!$b || ($b['driver_id'] && (int)$b['driver_id'] !== (int)$u['id'] && !is_admin($u))) $bookingId = null;
    }
    $start = to_dt($in['started_at'] ?? null) ?: now();
    $id = insert('trips', [
        'uuid' => $uuid,
        'driver_id' => $u['id'],
        'vehicle_id' => $vehicleId,
        'booking_id' => $bookingId,
        'status' => 'active',
        'started_at' => $start,
        'start_lat' => in_lat($in['start_lat'] ?? null),
        'start_lng' => in_lng($in['start_lng'] ?? null),
        'start_address' => in_nstr($in, 'start_address', 255),
        'tariff_log' => json_encode(isset($in['tariff_log']) && is_array($in['tariff_log']) ? $in['tariff_log'] : []),
        'created_at' => now(),
        'updated_at' => now(),
    ]);
    if ($bookingId) {
        q("UPDATE bookings SET status = 'on_trip', trip_id = ?, driver_id = COALESCE(driver_id, ?), updated_at = ? WHERE id = ?",
            [$id, $u['id'], now(), $bookingId]);
    }
    set_driver_status($u['id'], 'busy');
    return row('SELECT * FROM trips WHERE id = ?', [$id]);
}

function h_trip_start(array $in)
{
    $u = require_user();
    $t = trip_ensure($in, $u);
    return ['id' => (int)$t['id'], 'uuid' => $t['uuid']];
}

function h_trip_points(array $in)
{
    $u = require_user();
    $t = trip_by_uuid($in['uuid'] ?? '', $u);
    if (!$t) $t = trip_ensure($in, $u);
    $pts = isset($in['points']) && is_array($in['points']) ? array_slice($in['points'], 0, 3000) : [];
    $vals = []; $params = [];
    foreach ($pts as $p) {
        if (!is_array($p) || count($p) < 4) continue;
        $lat = in_lat($p[1]); $lng = in_lng($p[2]);
        if ($lat === null || $lng === null || !is_numeric($p[0]) || !is_numeric($p[3])) continue;
        $vals[] = '(?,?,?,?,?,?,?)';
        array_push($params, $t['id'], (int)$p[0], $lat, $lng, (int)$p[3],
            isset($p[4]) && is_numeric($p[4]) ? (float)$p[4] : null,
            isset($p[5]) && is_numeric($p[5]) ? (float)$p[5] : null);
        if (count($vals) >= 500) {
            q('INSERT IGNORE INTO trip_points (trip_id, seq, lat, lng, ts, speed, acc) VALUES ' . implode(',', $vals), $params);
            $vals = []; $params = [];
        }
    }
    if ($vals) q('INSERT IGNORE INTO trip_points (trip_id, seq, lat, lng, ts, speed, acc) VALUES ' . implode(',', $vals), $params);
    return ['stored' => count($pts)];
}

function h_trip_finish(array $in)
{
    $u = require_user();
    $t = trip_ensure($in, $u);
    if ($t['status'] === 'completed') {
        return ['trip' => trip_out(trip_full($t['id']), false), 'emailed' => false];
    }

    $extras = [];
    $extrasPence = 0;
    foreach ((isset($in['extras']) && is_array($in['extras']) ? $in['extras'] : []) as $e) {
        if (!is_array($e) || empty($e['name'])) continue;
        $amt = (int)($e['amount'] ?? 0);
        $qty = max(1, min(99, (int)($e['qty'] ?? 1)));
        if ($amt < 0 || $amt > 100000) continue;
        $extras[] = ['name' => str_cut($e['name'], 60), 'amount' => $amt, 'qty' => $qty];
        $extrasPence += $amt * $qty;
    }
    $fare = in_int($in, 'fare_pence', 0, 0, 10000000);
    $minAdj = in_int($in, 'min_fare_adj_pence', 0, 0, 1000000);
    $tip = in_int($in, 'tip_pence', 0, 0, 1000000);
    $discount = in_int($in, 'discount_pence', 0, 0, 10000000);
    $total = max(0, $fare + $extrasPence + $minAdj + $tip - $discount);
    $pm = in_str($in, 'payment_method', 12);
    if (!in_array($pm, PAYMENT_METHODS, true)) $pm = 'cash';
    $email = in_email($in, 'passenger_email');

    // Compact the stored GPS track into a polyline for maps and receipts.
    $pts = [];
    foreach (rows('SELECT lat, lng FROM trip_points WHERE trip_id = ? ORDER BY seq', [$t['id']]) as $p) $pts[] = [(float)$p['lat'], (float)$p['lng']];
    $poly = count($pts) >= 2 ? polyline_encode(simplify_path($pts, 5)) : null;

    update_row('trips', [
        'status' => 'completed',
        'ended_at' => to_dt($in['ended_at'] ?? null) ?: now(),
        'end_lat' => in_lat($in['end_lat'] ?? null),
        'end_lng' => in_lng($in['end_lng'] ?? null),
        'start_address' => in_nstr($in, 'start_address', 255) ?: $t['start_address'],
        'end_address' => in_nstr($in, 'end_address', 255),
        'distance_m' => in_int($in, 'distance_m', 0, 0, 5000000),
        'duration_s' => in_int($in, 'duration_s', 0, 0, 864000),
        'waiting_s' => in_int($in, 'waiting_s', 0, 0, 864000),
        'tariff_log' => json_encode(isset($in['tariff_log']) && is_array($in['tariff_log']) ? array_slice($in['tariff_log'], 0, 20) : []),
        'fare_pence' => $fare,
        'extras_json' => json_encode($extras, JSON_UNESCAPED_UNICODE),
        'extras_pence' => $extrasPence,
        'min_fare_adj_pence' => $minAdj,
        'tip_pence' => $tip,
        'discount_pence' => $discount,
        'total_pence' => $total,
        'payment_method' => $pm,
        'passenger_name' => in_nstr($in, 'passenger_name', 120),
        'passenger_email' => $email,
        'passenger_phone' => in_nstr($in, 'passenger_phone', 40),
        'notes' => in_nstr($in, 'notes', 500),
        'route_polyline' => $poly,
        'receipt_token' => $t['receipt_token'] ?: token(16),
        'updated_at' => now(),
    ], 'id = ?', [$t['id']]);

    if ($t['booking_id']) {
        q("UPDATE bookings SET status = 'completed', updated_at = ? WHERE id = ?", [now(), $t['booking_id']]);
    }
    set_driver_status($u['id'], 'available');

    $full = trip_full($t['id']);
    $to = $email;
    if (!$to && $t['booking_id']) $to = val('SELECT customer_email FROM bookings WHERE id = ?', [$t['booking_id']]);
    $willEmail = $to && setting('auto_email_receipts') === '1' && mail_configured();
    if ($willEmail) {
        defer(function () use ($full, $to) { email_receipt($full, $to); });
    }
    return ['trip' => trip_out($full, false), 'emailed' => (bool)$willEmail, 'emailed_to' => $willEmail ? $to : null];
}

function h_trip_cancel(array $in)
{
    $u = require_user();
    $t = trip_by_uuid($in['uuid'] ?? '', $u);
    if (!$t) return ['cancelled' => true];
    if ($t['status'] === 'completed') fail('A completed trip cannot be cancelled', 422);
    q("UPDATE trips SET status = 'cancelled', ended_at = ?, updated_at = ? WHERE id = ?", [now(), now(), $t['id']]);
    if ($t['booking_id']) q("UPDATE bookings SET status = 'arrived', trip_id = NULL, updated_at = ? WHERE id = ? AND status = 'on_trip'", [now(), $t['booking_id']]);
    set_driver_status($u['id'], 'available');
    return ['cancelled' => true];
}

function trip_filters(array $in, array $u)
{
    list($from, $to) = local_range(in_str($in, 'from', 10), in_str($in, 'to', 10));
    $where = ['t.started_at >= ?', 't.started_at < ?'];
    $params = [$from, $to];
    $status = in_str($in, 'status', 12) ?: 'completed';
    if ($status !== 'all') { $where[] = 't.status = ?'; $params[] = $status; }
    if (!is_admin($u)) {
        $where[] = 't.driver_id = ?'; $params[] = $u['id'];
    } elseif ($d = in_int($in, 'driver_id')) {
        $where[] = 't.driver_id = ?'; $params[] = $d;
    }
    $qq = in_str($in, 'q', 100);
    if ($qq !== '') {
        $like = '%' . str_replace(['%', '_'], ['\\%', '\\_'], $qq) . '%';
        $where[] = '(t.start_address LIKE ? OR t.end_address LIKE ? OR t.passenger_name LIKE ? OR t.passenger_email LIKE ? OR t.id = ?)';
        array_push($params, $like, $like, $like, $like, (int)preg_replace('/\D/', '', $qq));
    }
    return [implode(' AND ', $where), $params];
}

function h_trip_list(array $in)
{
    $u = require_user();
    list($where, $params) = trip_filters($in, $u);
    $limit = in_int($in, 'limit', 50, 1, 200);
    $offset = in_int($in, 'offset', 0, 0);
    $items = rows("SELECT t.*, u.name AS driver_name, v.reg AS vehicle_reg FROM trips t
                   LEFT JOIN users u ON u.id = t.driver_id LEFT JOIN vehicles v ON v.id = t.vehicle_id
                   WHERE $where ORDER BY t.started_at DESC LIMIT $limit OFFSET $offset", $params);
    $tot = row("SELECT COUNT(*) AS n, COALESCE(SUM(total_pence),0) AS total, COALESCE(SUM(distance_m),0) AS dist
                FROM trips t WHERE $where", $params);
    return [
        'items' => array_map(function ($t) { return trip_out($t); }, $items),
        'count' => (int)$tot['n'],
        'total_pence' => (int)$tot['total'],
        'distance_m' => (int)$tot['dist'],
    ];
}

function h_trip_get(array $in)
{
    $u = require_user();
    $t = trip_for_user(in_int($in, 'id', 0), $u);
    return ['trip' => trip_out($t, true)];
}

function h_trip_update(array $in)
{
    $u = require_user();
    $t = trip_for_user(in_int($in, 'id', 0), $u);
    if (!is_admin($u) && strtotime($t['started_at'] . ' UTC') < time() - 7 * 86400) {
        fail('Trips older than 7 days can only be changed by an administrator.', 403);
    }
    $data = [];
    foreach (['passenger_name' => 120, 'passenger_phone' => 40, 'notes' => 500, 'start_address' => 255, 'end_address' => 255] as $k => $max) {
        if (array_key_exists($k, $in)) $data[$k] = in_nstr($in, $k, $max);
    }
    if (array_key_exists('passenger_email', $in)) $data['passenger_email'] = in_email($in, 'passenger_email');
    if (isset($in['payment_method']) && in_array($in['payment_method'], PAYMENT_METHODS, true)) $data['payment_method'] = $in['payment_method'];
    if (array_key_exists('tip_pence', $in)) {
        $tip = in_int($in, 'tip_pence', 0, 0, 1000000);
        $data['tip_pence'] = $tip;
        $data['total_pence'] = max(0, $t['fare_pence'] + $t['extras_pence'] + $t['min_fare_adj_pence'] + $tip - $t['discount_pence']);
    }
    $data['updated_at'] = now();
    update_row('trips', $data, 'id = ?', [$t['id']]);
    return ['trip' => trip_out(trip_full($t['id']), true)];
}

function h_trip_email(array $in)
{
    $u = require_user();
    $t = trip_for_user(in_int($in, 'id', 0), $u);
    if ($t['status'] !== 'completed') fail('Only completed trips have receipts', 422);
    $to = in_email($in, 'email', true);
    rate_limit('mail:' . $u['id'], 30, 3600);
    email_receipt($t, $to);
    return ['sent' => true, 'to' => $to];
}

function h_trip_pdf(array $in)
{
    $u = require_user();
    $t = trip_for_user(in_int($in, 'id', 0), $u);
    if ($t['status'] !== 'completed') fail('Only completed trips have receipts', 422);
    $pdf = receipt_pdf($t);
    header('Content-Type: application/pdf');
    header('Content-Disposition: inline; filename="receipt-' . receipt_number($t) . '.pdf"');
    header('Content-Length: ' . strlen($pdf));
    header('Cache-Control: private, no-store');
    echo $pdf;
    exit;
}

function h_trip_delete(array $in)
{
    require_admin();
    $id = in_int($in, 'id', 0);
    q('DELETE FROM trip_points WHERE trip_id = ?', [$id]);
    q('UPDATE bookings SET trip_id = NULL WHERE trip_id = ?', [$id]);
    q('UPDATE saved_routes SET trip_id = NULL WHERE trip_id = ?', [$id]);
    q('DELETE FROM trips WHERE id = ?', [$id]);
    return ['deleted' => true];
}

function h_trip_csv(array $in)
{
    $u = require_user();
    list($where, $params) = trip_filters($in, $u);
    $items = rows("SELECT t.*, u.name AS driver_name, v.reg AS vehicle_reg FROM trips t
                   LEFT JOIN users u ON u.id = t.driver_id LEFT JOIN vehicles v ON v.id = t.vehicle_id
                   WHERE $where ORDER BY t.started_at", $params);
    header('Content-Type: text/csv; charset=utf-8');
    header('Content-Disposition: attachment; filename="trips-' . date('Ymd') . '.csv"');
    $out = fopen('php://output', 'w');
    fwrite($out, "\xEF\xBB\xBF");
    fputcsv($out, ['Receipt', 'Status', 'Date', 'Start', 'End', 'Driver', 'Vehicle', 'From', 'To', 'Distance (mi)', 'Duration (min)',
        'Waiting (min)', 'Meter fare', 'Extras', 'Min fare adj', 'Tip', 'Discount', 'Total', 'Payment', 'Passenger', 'Email', 'Notes']);
    foreach ($items as $t) {
        fputcsv($out, [
            receipt_number($t), $t['status'], local_time($t['started_at'], 'Y-m-d'), local_time($t['started_at'], 'H:i'),
            local_time($t['ended_at'], 'H:i'), $t['driver_name'], $t['vehicle_reg'], $t['start_address'], $t['end_address'],
            round($t['distance_m'] / 1609.344, 2), round($t['duration_s'] / 60, 1), round($t['waiting_s'] / 60, 1),
            number_format($t['fare_pence'] / 100, 2, '.', ''), number_format($t['extras_pence'] / 100, 2, '.', ''),
            number_format($t['min_fare_adj_pence'] / 100, 2, '.', ''), number_format($t['tip_pence'] / 100, 2, '.', ''),
            number_format($t['discount_pence'] / 100, 2, '.', ''), number_format($t['total_pence'] / 100, 2, '.', ''),
            $t['payment_method'], $t['passenger_name'], $t['passenger_email'], $t['notes'],
        ]);
    }
    fclose($out);
    exit;
}
