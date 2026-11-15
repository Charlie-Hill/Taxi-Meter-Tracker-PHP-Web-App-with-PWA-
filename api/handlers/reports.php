<?php

function h_report_summary(array $in)
{
    $u = require_user();
    list($from, $to) = local_range(in_str($in, 'from', 10), in_str($in, 'to', 10));
    $where = "t.status = 'completed' AND t.started_at >= ? AND t.started_at < ?";
    $params = [$from, $to];
    if (!is_admin($u)) {
        $where .= ' AND t.driver_id = ?'; $params[] = $u['id'];
    } elseif ($d = in_int($in, 'driver_id')) {
        $where .= ' AND t.driver_id = ?'; $params[] = $d;
    }
    $tot = row("SELECT COUNT(*) AS trips, COALESCE(SUM(total_pence),0) AS total, COALESCE(SUM(fare_pence),0) AS fare,
                       COALESCE(SUM(extras_pence + min_fare_adj_pence),0) AS extras, COALESCE(SUM(tip_pence),0) AS tips,
                       COALESCE(SUM(discount_pence),0) AS discounts, COALESCE(SUM(distance_m),0) AS distance,
                       COALESCE(SUM(duration_s),0) AS duration, COALESCE(SUM(waiting_s),0) AS waiting
                FROM trips t WHERE $where", $params);
    $byPay = rows("SELECT COALESCE(payment_method,'other') AS method, COUNT(*) AS trips, SUM(total_pence) AS total
                   FROM trips t WHERE $where GROUP BY method ORDER BY total DESC", $params);

    // Daily + hourly breakdown in local time (computed in PHP: no MySQL tz tables needed).
    $daily = []; $hourly = array_fill(0, 24, 0);
    $tz = new DateTimeZone(cfg('timezone', 'Europe/London'));
    foreach (rows("SELECT started_at, total_pence, distance_m FROM trips t WHERE $where", $params) as $r) {
        $d = new DateTime($r['started_at'], new DateTimeZone('UTC'));
        $d->setTimezone($tz);
        $k = $d->format('Y-m-d');
        if (!isset($daily[$k])) $daily[$k] = ['date' => $k, 'trips' => 0, 'total' => 0, 'distance' => 0];
        $daily[$k]['trips']++;
        $daily[$k]['total'] += (int)$r['total_pence'];
        $daily[$k]['distance'] += (int)$r['distance_m'];
        $hourly[(int)$d->format('G')] += (int)$r['total_pence'];
    }
    ksort($daily);

    $byDriver = [];
    if (is_admin($u)) {
        $byDriver = rows("SELECT t.driver_id, u.name, COUNT(*) AS trips, SUM(t.total_pence) AS total, SUM(t.distance_m) AS distance
                          FROM trips t JOIN users u ON u.id = t.driver_id WHERE $where GROUP BY t.driver_id, u.name ORDER BY total DESC", $params);
    }
    $int = function ($rs) { return array_map(function ($r) { foreach ($r as $k => $v) if (is_numeric($v) && $k !== 'name') $r[$k] = (int)$v; return $r; }, $rs); };
    return [
        'totals' => array_map('intval', $tot),
        'by_payment' => $int($byPay),
        'daily' => array_values($daily),
        'hourly' => $hourly,
        'by_driver' => $int($byDriver),
    ];
}
