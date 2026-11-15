<?php
/**
 * Builds UK taxi receipts as PDF.
 */
require_once __DIR__ . '/pdf.php';

function trip_full($id)
{
    return row('SELECT t.*, u.name AS driver_name, u.badge_no AS driver_badge, u.phone AS driver_phone,
                       v.reg AS vehicle_reg, v.make AS vehicle_make, v.model AS vehicle_model,
                       v.colour AS vehicle_colour, v.plate_no AS vehicle_plate
                FROM trips t
                LEFT JOIN users u ON u.id = t.driver_id
                LEFT JOIN vehicles v ON v.id = t.vehicle_id
                WHERE t.id = ?', [$id]);
}

function receipt_number(array $trip)
{
    return setting('receipt_prefix', 'TX') . '-' . str_pad((string)$trip['id'], 6, '0', STR_PAD_LEFT);
}

function receipt_url(array $trip)
{
    return app_url() . '/receipt.php?t=' . $trip['receipt_token'];
}

function fmt_distance($m)
{
    if (setting('distance_unit', 'mi') === 'km') return number_format($m / 1000, 2) . ' km';
    return number_format($m / 1609.344, 2) . ' miles';
}

function fmt_duration($s)
{
    $s = (int)$s;
    $h = intdiv($s, 3600); $m = intdiv($s % 3600, 60); $sec = $s % 60;
    return $h ? sprintf('%dh %02dm', $h, $m) : sprintf('%dm %02ds', $m, $sec);
}

function payment_label($m)
{
    $map = ['cash' => 'Cash', 'card' => 'Card', 'account' => 'Account', 'app' => 'In-app', 'other' => 'Other', 'unpaid' => 'Unpaid'];
    return $map[$m] ?? ucfirst((string)$m);
}

/** Route points for drawing: from stored polyline or raw GPS points. */
function trip_route_points(array $trip)
{
    if (!empty($trip['route_polyline'])) return polyline_decode($trip['route_polyline']);
    $pts = [];
    foreach (rows('SELECT lat, lng FROM trip_points WHERE trip_id = ? ORDER BY seq', [$trip['id']]) as $p) {
        $pts[] = [(float)$p['lat'], (float)$p['lng']];
    }
    return simplify_path($pts, 6);
}

function receipt_pdf(array $trip)
{
    $pts = trip_route_points($trip);
    $measure = new Pdf();
    $measure->addPage(148, 2000);
    $h = receipt_layout($measure, $trip, $pts);
    $pdf = new Pdf();
    $pdf->title = 'Receipt ' . receipt_number($trip);
    $pdf->author = setting('company_name');
    $pdf->addPage(148, max(210, ceil($h + 10)));
    receipt_layout($pdf, $trip, $pts);
    return $pdf->output();
}

function receipt_layout(Pdf $p, array $t, array $pts)
{
    $W = 148; $M = 12; $CW = $W - 2 * $M;
    $accent = '#FFC400'; $ink = '#111111'; $muted = '#6B6B6B'; $line = '#DDDDDD';

    // Header band
    $p->fillColor($ink)->rect(0, 0, $W, 32);
    $p->fillColor($accent)->rect(0, 32, $W, 1.6);
    $p->textColor($accent)->font(16, true)->text($M, 13, setting('company_name'));
    $sub = array_filter([setting('licence_type'), setting('licensing_authority') ? 'Licensed by ' . setting('licensing_authority') : null]);
    $p->textColor('#D0D0D0')->font(7.5)->text($M, 19.5, implode(' · ', $sub));
    $contact = array_filter([setting('company_phone'), setting('company_email')]);
    $p->text($M, 24.5, implode(' · ', $contact));
    $p->textColor('#FFFFFF')->font(11, true)->text($W - $M, 13, 'RECEIPT', 'R');
    $p->textColor('#D0D0D0')->font(8)->text($W - $M, 19.5, 'No. ' . receipt_number($t), 'R');
    $p->text($W - $M, 24.5, local_time($t['ended_at'] ?: $t['started_at'], 'd M Y, H:i'), 'R');

    // Total
    $y = 46;
    $p->textColor($muted)->font(8)->text($M, $y, strtoupper($t['payment_method'] === 'unpaid' ? 'Amount due' : 'Total paid'));
    $p->textColor($ink)->font(26, true)->text($M, $y + 11, money($t['total_pence']));
    $pm = payment_label($t['payment_method']);
    $p->font(9, true);
    $pw = $p->width($pm) + 8;
    $p->fillColor('#F3F3F3')->rect($W - $M - $pw, $y + 3, $pw, 8, 'F', 2);
    $p->textColor($ink)->text($W - $M - $pw / 2, $y + 8.6, $pm, 'C');
    $y += 20;

    // Journey
    $p->fillColor($line)->rect($M, $y, $CW, 0.3);
    $y += 7;
    $p->textColor($muted)->font(7.5, true)->text($M, $y, 'JOURNEY');
    $y += 6;
    foreach ([['From', $t['start_address'], '#1DB954', $t['started_at']], ['To', $t['end_address'], '#E5484D', $t['ended_at']]] as $leg) {
        $p->fillColor($leg[2])->circle($M + 1.6, $y - 1.3, 1.6);
        $p->textColor($muted)->font(7.5)->text($M + 6, $y - 0.2, $leg[0] . ' · ' . local_time($leg[3], 'H:i'));
        $p->textColor($ink)->font(9.5, true);
        $addr = $leg[1] ?: 'Address not recorded';
        foreach (array_slice($p->wrap($addr, $CW - 6), 0, 3) as $i => $ln) {
            $p->text($M + 6, $y + 4.6 + $i * 4.4, $ln);
            $last = $i;
        }
        $y += 10 + $last * 4.4;
    }

    // Stats row
    $stats = [
        ['Distance', fmt_distance((int)$t['distance_m'])],
        ['Duration', fmt_duration((int)$t['duration_s'])],
        ['Waiting', fmt_duration((int)$t['waiting_s'])],
        ['Date', local_time($t['started_at'], 'd/m/Y')],
    ];
    $cw = $CW / 4;
    $p->fillColor('#F6F6F6')->rect($M, $y, $CW, 13, 'F', 2);
    foreach ($stats as $i => $s) {
        $cx = $M + $cw * $i + 3.5;
        $p->textColor($muted)->font(6.8)->text($cx, $y + 5, strtoupper($s[0]));
        $p->textColor($ink)->font(9, true)->text($cx, $y + 10, $s[1]);
    }
    $y += 18;

    // Route map (vector)
    if (count($pts) >= 2) {
        $mh = 52;
        receipt_map($p, $pts, $M, $y, $CW, $mh);
        $y += $mh + 7;
    }

    // Fare breakdown
    $p->textColor($muted)->font(7.5, true)->text($M, $y, 'FARE');
    $y += 6.5;
    $tariffNames = [];
    foreach (json_decode($t['tariff_log'] ?: '[]', true) ?: [] as $tl) if (!empty($tl['name'])) $tariffNames[$tl['name']] = true;
    $lines = [['Metered fare' . ($tariffNames ? ' (' . implode(', ', array_keys($tariffNames)) . ')' : ''), (int)$t['fare_pence']]];
    foreach (json_decode($t['extras_json'] ?: '[]', true) ?: [] as $e) {
        $lines[] = [($e['qty'] ?? 1) > 1 ? $e['name'] . ' × ' . $e['qty'] : $e['name'], (int)$e['amount'] * max(1, (int)($e['qty'] ?? 1))];
    }
    if ((int)$t['min_fare_adj_pence'] > 0) $lines[] = ['Minimum fare adjustment', (int)$t['min_fare_adj_pence']];
    if ((int)$t['tip_pence'] > 0) $lines[] = ['Gratuity', (int)$t['tip_pence']];
    if ((int)$t['discount_pence'] > 0) $lines[] = ['Discount', -(int)$t['discount_pence']];
    $p->font(9.5);
    foreach ($lines as $ln) {
        $p->textColor($ink)->font(9.5)->text($M, $y, $ln[0]);
        $p->text($W - $M, $y, money($ln[1]), 'R');
        $y += 5.6;
    }
    $p->fillColor($ink)->rect($M, $y - 2, $CW, 0.4);
    $y += 4.5;
    $p->font(11, true)->text($M, $y, 'Total');
    $p->text($W - $M, $y, money($t['total_pence']), 'R');
    $y += 5.5;
    $vatNo = trim((string)setting('vat_number'));
    if ($vatNo !== '') {
        $rate = (float)setting('vat_rate', 20);
        $vatable = (int)$t['total_pence'] - (int)$t['tip_pence'];
        $vat = (int)round($vatable * $rate / (100 + $rate));
        $p->textColor($muted)->font(8)->text($M, $y, sprintf('Includes VAT at %s%%', rtrim(rtrim(number_format($rate, 2), '0'), '.')));
        $p->text($W - $M, $y, money($vat), 'R');
        $y += 4.5;
        $p->text($M, $y, 'VAT registration no. ' . $vatNo);
        $y += 4.5;
    }
    $y += 4;

    // Driver & vehicle
    $p->fillColor($line)->rect($M, $y, $CW, 0.3);
    $y += 7;
    $p->textColor($muted)->font(7.5, true)->text($M, $y, 'DRIVER');
    $p->text($M + $CW / 2, $y, 'VEHICLE');
    $y += 5.5;
    $left = array_filter([$t['driver_name'], $t['driver_badge'] ? 'Badge no. ' . $t['driver_badge'] : null]);
    $veh = trim(implode(' ', array_filter([$t['vehicle_colour'], $t['vehicle_make'], $t['vehicle_model']])));
    $right = array_filter([$veh ?: null, $t['vehicle_reg'] ? 'Reg ' . strtoupper($t['vehicle_reg']) : null, $t['vehicle_plate'] ? 'Licence plate ' . $t['vehicle_plate'] : null]);
    $rows = max(count($left), count($right), 1);
    $left = array_values($left); $right = array_values($right);
    for ($i = 0; $i < $rows; $i++) {
        $p->textColor($ink)->font(9, $i === 0);
        if (isset($left[$i])) $p->text($M, $y + $i * 4.6, $left[$i]);
        if (isset($right[$i])) $p->text($M + $CW / 2, $y + $i * 4.6, $right[$i]);
    }
    $y += $rows * 4.6 + 3;

    if ($t['passenger_name'] || $t['notes']) {
        $p->fillColor($line)->rect($M, $y, $CW, 0.3);
        $y += 7;
        if ($t['passenger_name']) {
            $p->textColor($muted)->font(7.5, true)->text($M, $y, 'PASSENGER');
            $p->textColor($ink)->font(9)->text($M + 24, $y, $t['passenger_name']);
            $y += 5.5;
        }
        if ($t['notes']) {
            $p->textColor($muted)->font(7.5, true)->text($M, $y, 'NOTES');
            $p->textColor($ink)->font(9);
            foreach (array_slice($p->wrap($t['notes'], $CW - 24), 0, 6) as $ln) {
                $p->text($M + 24, $y, $ln);
                $y += 4.4;
            }
            $y += 1;
        }
    }

    // Footer
    $y += 5;
    $p->fillColor('#F6F6F6')->rect($M, $y, $CW, 0.3);
    $y += 6;
    $p->textColor($ink)->font(9, true);
    foreach ($p->wrap(setting('receipt_footer', ''), $CW) as $ln) {
        if ($ln === '') continue;
        $p->text($W / 2, $y, $ln, 'C');
        $y += 4.6;
    }
    $p->textColor($muted)->font(7.5);
    foreach ($p->wrap(implode(' · ', array_filter([setting('company_address'), setting('company_website')])), $CW) as $ln) {
        if ($ln === '') continue;
        $p->text($W / 2, $y, $ln, 'C');
        $y += 4;
    }
    $p->font(6.5)->text($W / 2, $y + 1.5, 'Ref ' . $t['uuid'], 'C');
    return $y + 4;
}

function receipt_map(Pdf $p, array $pts, $x, $y, $w, $h)
{
    $p->fillColor('#EEF1F4')->rect($x, $y, $w, $h, 'F', 2.5);
    // subtle grid
    $p->strokeColor('#E2E6EA');
    for ($gx = $x + 8; $gx < $x + $w; $gx += 8) $p->line($gx, $y + 1, $gx, $y + $h - 1, 0.15);
    for ($gy = $y + 8; $gy < $y + $h; $gy += 8) $p->line($x + 1, $gy, $x + $w - 1, $gy, 0.15);

    $minLat = $maxLat = $pts[0][0]; $minLng = $maxLng = $pts[0][1];
    foreach ($pts as $pt) {
        $minLat = min($minLat, $pt[0]); $maxLat = max($maxLat, $pt[0]);
        $minLng = min($minLng, $pt[1]); $maxLng = max($maxLng, $pt[1]);
    }
    $kx = cos(deg2rad(($minLat + $maxLat) / 2));
    $spanX = max(($maxLng - $minLng) * $kx, 1e-5);
    $spanY = max($maxLat - $minLat, 1e-5);
    $pad = 7;
    $scale = min(($w - 2 * $pad) / $spanX, ($h - 2 * $pad) / $spanY); // mm per degree(lat)
    $ox = $x + ($w - $spanX * $scale) / 2;
    $oy = $y + ($h - $spanY * $scale) / 2;
    $proj = function ($pt) use ($minLng, $maxLat, $kx, $scale, $ox, $oy) {
        return [$ox + ($pt[1] - $minLng) * $kx * $scale, $oy + ($maxLat - $pt[0]) * $scale];
    };
    $xy = array_map($proj, $pts);
    $p->strokeColor('#FFFFFF')->polyline($xy, 2.2);
    $p->strokeColor('#1F2937')->polyline($xy, 1.1);
    $s = $xy[0]; $e = $xy[count($xy) - 1];
    $p->fillColor('#FFFFFF')->circle($s[0], $s[1], 2.1);
    $p->fillColor('#1DB954')->circle($s[0], $s[1], 1.5);
    $p->fillColor('#FFFFFF')->circle($e[0], $e[1], 2.1);
    $p->fillColor('#E5484D')->circle($e[0], $e[1], 1.5);

    // Scale bar
    $mPerMm = 111320 / $scale;
    $km = setting('distance_unit', 'mi') === 'km';
    $unitM = $km ? 1000 : 1609.344;
    $target = $mPerMm * 22 / $unitM;
    $nice = 0.05;
    foreach ([0.05, 0.1, 0.25, 0.5, 1, 2, 5, 10, 20, 50] as $n) if ($n <= $target) $nice = $n;
    $len = $nice * $unitM / $mPerMm;
    $bx = $x + 4; $by = $y + $h - 4;
    $p->fillColor('#FFFFFF')->rect($bx - 1.5, $by - 5.2, $len + 3 + 16, 7, 'F', 1.2);
    $p->fillColor('#1F2937')->rect($bx, $by - 1.2, $len, 0.8);
    $p->textColor('#1F2937')->font(6.5)->text($bx + $len + 2, $by, ($nice < 1 ? rtrim(rtrim(number_format($nice, 2), '0'), '.') : $nice) . ($km ? ' km' : ' mi'));
}
