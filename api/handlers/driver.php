<?php

/**
 * Heartbeat from the driver app: stores position/status and returns job counts
 * so the app can alert the driver about new bookings without a second request.
 */
function h_driver_ping(array $in)
{
    $u = require_user();
    $status = in_str($in, 'status', 10);
    if (!in_array($status, ['offline', 'available', 'busy'], true)) $status = 'available';
    $lat = in_lat($in['lat'] ?? null);
    $lng = in_lng($in['lng'] ?? null);
    if ($lat !== null && $lng !== null) {
        q('INSERT INTO driver_status (user_id, status, lat, lng, heading, speed, acc, updated_at) VALUES (?,?,?,?,?,?,?,?)
           ON DUPLICATE KEY UPDATE status = VALUES(status), lat = VALUES(lat), lng = VALUES(lng), heading = VALUES(heading),
           speed = VALUES(speed), acc = VALUES(acc), updated_at = VALUES(updated_at)',
            [$u['id'], $status, $lat, $lng, in_float($in, 'heading'), in_float($in, 'speed'), in_float($in, 'acc'), now()]);
    } else {
        q('INSERT INTO driver_status (user_id, status, updated_at) VALUES (?,?,?)
           ON DUPLICATE KEY UPDATE status = VALUES(status), updated_at = VALUES(updated_at)', [$u['id'], $status, now()]);
    }
    $open = row("SELECT COUNT(*) AS n, MAX(id) AS newest FROM bookings WHERE status = 'pending' AND driver_id IS NULL AND pickup_at > ?",
        [gmdate('Y-m-d H:i:s', time() - 3 * 3600)]);
    $mine = (int)val("SELECT COUNT(*) FROM bookings WHERE driver_id = ? AND status IN ('accepted','en_route','arrived')", [$u['id']]);
    $mineSig = (string)val("SELECT MAX(CONCAT(updated_at, '#', id)) FROM bookings WHERE driver_id = ?", [$u['id']]);
    return [
        'open_jobs' => (int)$open['n'],
        'newest_open_id' => $open['newest'] ? (int)$open['newest'] : null,
        'my_jobs' => $mine,
        'my_sig' => $mineSig,
        'server_time' => time() * 1000,
    ];
}

function h_live(array $in)
{
    require_admin();
    $drivers = rows("SELECT d.*, u.name, v.reg FROM driver_status d JOIN users u ON u.id = d.user_id
                     LEFT JOIN vehicles v ON v.id = u.vehicle_id
                     WHERE d.status <> 'offline' AND d.updated_at > ? ORDER BY u.name", [gmdate('Y-m-d H:i:s', time() - 900)]);
    $bookings = rows("SELECT b.*, u.name AS driver_name FROM bookings b LEFT JOIN users u ON u.id = b.driver_id
                      WHERE b.status IN ('pending','accepted','en_route','arrived','on_trip') ORDER BY b.pickup_at LIMIT 200");
    require_once APP_ROOT . '/api/lib/booking.php';
    return [
        'drivers' => array_map(function ($d) {
            return [
                'id' => (int)$d['user_id'], 'name' => $d['name'], 'reg' => $d['reg'], 'status' => $d['status'],
                'lat' => $d['lat'] !== null ? (float)$d['lat'] : null, 'lng' => $d['lng'] !== null ? (float)$d['lng'] : null,
                'heading' => $d['heading'] !== null ? (float)$d['heading'] : null,
                'speed' => $d['speed'] !== null ? (float)$d['speed'] : null,
                'updated_at' => iso($d['updated_at']),
            ];
        }, $drivers),
        'bookings' => array_map('booking_out', $bookings),
    ];
}
