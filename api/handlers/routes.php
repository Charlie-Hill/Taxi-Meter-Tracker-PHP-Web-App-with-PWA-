<?php
require_once APP_ROOT . '/api/lib/receipt.php';

function route_out(array $r)
{
    return [
        'id' => (int)$r['id'],
        'user_id' => (int)$r['user_id'],
        'name' => $r['name'],
        'source' => $r['source'],
        'trip_id' => $r['trip_id'] ? (int)$r['trip_id'] : null,
        'from' => ['label' => $r['from_label'], 'lat' => $r['from_lat'] !== null ? (float)$r['from_lat'] : null, 'lng' => $r['from_lng'] !== null ? (float)$r['from_lng'] : null],
        'to' => ['label' => $r['to_label'], 'lat' => $r['to_lat'] !== null ? (float)$r['to_lat'] : null, 'lng' => $r['to_lng'] !== null ? (float)$r['to_lng'] : null],
        'waypoints' => json_decode($r['waypoints'] ?: '[]', true) ?: [],
        'polyline' => $r['polyline'],
        'distance_m' => $r['distance_m'] !== null ? (int)$r['distance_m'] : null,
        'duration_s' => $r['duration_s'] !== null ? (int)$r['duration_s'] : null,
        'shared' => (bool)$r['shared'],
        'created_at' => iso($r['created_at']),
    ];
}

function h_route_list(array $in)
{
    $u = require_user();
    $items = rows('SELECT * FROM saved_routes WHERE user_id = ? OR shared = 1 ORDER BY created_at DESC LIMIT 300', [$u['id']]);
    return ['items' => array_map('route_out', $items)];
}

function place_in($p)
{
    if (!is_array($p)) return [null, null, null];
    return [isset($p['label']) ? str_cut(trim((string)$p['label']), 255) : null, in_lat($p['lat'] ?? null), in_lng($p['lng'] ?? null)];
}

function h_route_save(array $in)
{
    $u = require_user();
    list($fl, $fa, $fo) = place_in($in['from'] ?? null);
    list($tl, $ta, $to) = place_in($in['to'] ?? null);
    $wps = [];
    foreach ((isset($in['waypoints']) && is_array($in['waypoints']) ? array_slice($in['waypoints'], 0, 8) : []) as $w) {
        list($l, $a, $o) = place_in($w);
        if ($a !== null && $o !== null) $wps[] = ['label' => $l, 'lat' => $a, 'lng' => $o];
    }
    $poly = isset($in['polyline']) && is_string($in['polyline']) && strlen($in['polyline']) < 500000 ? $in['polyline'] : null;
    $data = [
        'name' => in_str($in, 'name', 120, true),
        'from_label' => $fl, 'from_lat' => $fa, 'from_lng' => $fo,
        'to_label' => $tl, 'to_lat' => $ta, 'to_lng' => $to,
        'waypoints' => json_encode($wps, JSON_UNESCAPED_UNICODE),
        'polyline' => $poly,
        'distance_m' => in_int($in, 'distance_m'),
        'duration_s' => in_int($in, 'duration_s'),
        'shared' => is_admin($u) && in_bool($in, 'shared') ? 1 : 0,
    ];
    $id = in_int($in, 'id');
    if ($id) {
        $r = row('SELECT * FROM saved_routes WHERE id = ?', [$id]);
        if (!$r || ((int)$r['user_id'] !== (int)$u['id'] && !is_admin($u))) fail('Route not found', 404);
        update_row('saved_routes', $data, 'id = ?', [$id]);
    } else {
        $data += ['user_id' => $u['id'], 'source' => 'plan', 'created_at' => now()];
        $id = insert('saved_routes', $data);
    }
    return ['route' => route_out(row('SELECT * FROM saved_routes WHERE id = ?', [$id]))];
}

function h_route_delete(array $in)
{
    $u = require_user();
    $r = row('SELECT * FROM saved_routes WHERE id = ?', [in_int($in, 'id', 0)]);
    if (!$r || ((int)$r['user_id'] !== (int)$u['id'] && !is_admin($u))) fail('Route not found', 404);
    q('DELETE FROM saved_routes WHERE id = ?', [$r['id']]);
    return ['deleted' => true];
}

function h_route_from_trip(array $in)
{
    $u = require_user();
    $t = trip_full(in_int($in, 'trip_id', 0));
    if (!$t || (!is_admin($u) && (int)$t['driver_id'] !== (int)$u['id'])) fail('Trip not found', 404);
    $pts = trip_route_points($t);
    if (count($pts) < 2) fail('This trip has no recorded GPS track to save.', 422);
    $id = insert('saved_routes', [
        'user_id' => $u['id'],
        'name' => in_str($in, 'name', 120) ?: (($t['start_address'] ?: 'Start') . ' → ' . ($t['end_address'] ?: 'End')),
        'source' => 'trip',
        'trip_id' => $t['id'],
        'from_label' => $t['start_address'], 'from_lat' => $pts[0][0], 'from_lng' => $pts[0][1],
        'to_label' => $t['end_address'], 'to_lat' => $pts[count($pts) - 1][0], 'to_lng' => $pts[count($pts) - 1][1],
        'waypoints' => '[]',
        'polyline' => polyline_encode($pts),
        'distance_m' => (int)$t['distance_m'],
        'duration_s' => (int)$t['duration_s'],
        'shared' => 0,
        'created_at' => now(),
    ]);
    return ['route' => route_out(row('SELECT * FROM saved_routes WHERE id = ?', [$id]))];
}
