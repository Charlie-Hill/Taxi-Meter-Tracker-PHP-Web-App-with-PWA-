<?php
/**
 * Geo helpers and cached proxies for open map services:
 *  - Photon (komoot) for type-ahead place search (OSM data)
 *  - postcodes.io for UK postcodes (Open Government Licence)
 *  - Nominatim for reverse geocoding (OSM data, 1 req/s policy)
 *  - OSRM for driving routes
 */

function haversine($lat1, $lng1, $lat2, $lng2)
{
    $r = 6371008.8;
    $p1 = deg2rad($lat1); $p2 = deg2rad($lat2);
    $dp = $p2 - $p1; $dl = deg2rad($lng2 - $lng1);
    $a = sin($dp / 2) ** 2 + cos($p1) * cos($p2) * sin($dl / 2) ** 2;
    return 2 * $r * asin(min(1, sqrt($a)));
}

function polyline_encode(array $pts, $precision = 5)
{
    $f = 10 ** $precision;
    $out = '';
    $pl = 0; $pg = 0;
    foreach ($pts as $p) {
        $la = (int)round($p[0] * $f); $lo = (int)round($p[1] * $f);
        foreach ([$la - $pl, $lo - $pg] as $v) {
            $v = $v < 0 ? ~($v << 1) : ($v << 1);
            while ($v >= 0x20) {
                $out .= chr((0x20 | ($v & 0x1f)) + 63);
                $v >>= 5;
            }
            $out .= chr($v + 63);
        }
        $pl = $la; $pg = $lo;
    }
    return $out;
}

function polyline_decode($str, $precision = 5)
{
    $f = 10 ** $precision;
    $pts = []; $i = 0; $la = 0; $lo = 0; $len = strlen((string)$str);
    while ($i < $len) {
        foreach ([0, 1] as $k) {
            $shift = 0; $res = 0;
            do {
                $b = ord($str[$i++]) - 63;
                $res |= ($b & 0x1f) << $shift;
                $shift += 5;
            } while ($b >= 0x20 && $i < $len);
            $d = ($res & 1) ? ~($res >> 1) : ($res >> 1);
            if ($k === 0) $la += $d; else $lo += $d;
        }
        $pts[] = [$la / $f, $lo / $f];
    }
    return $pts;
}

/** Douglas-Peucker simplification. $tol in metres. */
function simplify_path(array $pts, $tol = 8.0)
{
    $n = count($pts);
    if ($n < 3) return $pts;
    $lat0 = deg2rad($pts[0][0]);
    $kx = 111320 * cos($lat0); $ky = 110540;
    $xy = [];
    foreach ($pts as $p) $xy[] = [$p[1] * $kx, $p[0] * $ky];
    $keep = array_fill(0, $n, false);
    $keep[0] = $keep[$n - 1] = true;
    $stack = [[0, $n - 1]];
    while ($stack) {
        list($a, $b) = array_pop($stack);
        $max = 0; $idx = -1;
        $ax = $xy[$a][0]; $ay = $xy[$a][1]; $bx = $xy[$b][0]; $by = $xy[$b][1];
        $dx = $bx - $ax; $dy = $by - $ay; $len2 = $dx * $dx + $dy * $dy;
        for ($i = $a + 1; $i < $b; $i++) {
            $px = $xy[$i][0]; $py = $xy[$i][1];
            if ($len2 == 0) {
                $d = hypot($px - $ax, $py - $ay);
            } else {
                $t = max(0, min(1, (($px - $ax) * $dx + ($py - $ay) * $dy) / $len2));
                $d = hypot($px - ($ax + $t * $dx), $py - ($ay + $t * $dy));
            }
            if ($d > $max) { $max = $d; $idx = $i; }
        }
        if ($max > $tol && $idx > 0) {
            $keep[$idx] = true;
            $stack[] = [$a, $idx];
            $stack[] = [$idx, $b];
        }
    }
    $out = [];
    foreach ($pts as $i => $p) if ($keep[$i]) $out[] = $p;
    return $out;
}

/* --------------------------------------------------------- HTTP + caching */

function http_user_agent($withContact = true)
{
    // Only the contact address explicitly configured for map services is sent.
    $contact = $withContact ? cfg('contact_email') : '';
    return 'TaxiMeterPWA/' . APP_VERSION . ' (+' . app_url() . ($contact ? '; ' . $contact : '') . ')';
}

function http_get_json($url, $timeout = 8, $retry = true)
{
    if (function_exists('curl_init')) {
        $ch = curl_init($url);
        curl_setopt_array($ch, [
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_FOLLOWLOCATION => true,
            CURLOPT_TIMEOUT => $timeout,
            CURLOPT_CONNECTTIMEOUT => 5,
            CURLOPT_USERAGENT => http_user_agent(),
            CURLOPT_HTTPHEADER => ['Accept: application/json', 'Accept-Language: en-GB,en'],
            CURLOPT_ENCODING => '',
        ]);
        $body = curl_exec($ch);
        $code = (int)curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
        $err = curl_error($ch);
        curl_close($ch);
        if ($body === false) throw new RuntimeException('HTTP error: ' . $err);
    } else {
        $ctx = stream_context_create(['http' => [
            'timeout' => $timeout,
            'header' => "User-Agent: " . http_user_agent() . "\r\nAccept: application/json\r\n",
            'ignore_errors' => true,
        ]]);
        $body = @file_get_contents($url, false, $ctx);
        $code = 200;
        if (isset($http_response_header[0]) && preg_match('/\s(\d{3})\s/', $http_response_header[0], $m)) $code = (int)$m[1];
        if ($body === false) throw new RuntimeException('HTTP request failed');
    }
    if ($code === 403 && $retry && cfg('contact_email')) {
        // Some services reject unknown/placeholder contact domains - retry anonymously.
        $GLOBALS['CFG']['contact_email'] = '';
        return http_get_json($url, $timeout, false);
    }
    if ($code >= 400) log_error('HTTP ' . $code . ' from ' . parse_url($url, PHP_URL_HOST));
    $j = json_decode($body, true);
    return [$code, $j];
}

function cache_get($key, $ttl)
{
    $f = DATA_DIR . '/cache/' . substr($key, 0, 2) . '/' . $key . '.json';
    if (is_file($f) && filemtime($f) > time() - $ttl) {
        $j = json_decode((string)file_get_contents($f), true);
        if ($j !== null) return $j;
    }
    return null;
}

function cache_put($key, $value)
{
    $dir = DATA_DIR . '/cache/' . substr($key, 0, 2);
    if (!is_dir($dir)) @mkdir($dir, 0775, true);
    @file_put_contents($dir . '/' . $key . '.json', json_encode($value), LOCK_EX);
}

/** Enforce a minimum gap between calls to a service (shared across PHP processes). */
function service_throttle($name, $minGapMs)
{
    $dir = DATA_DIR . '/cache';
    if (!is_dir($dir)) @mkdir($dir, 0775, true);
    $fp = @fopen($dir . '/throttle-' . $name . '.lock', 'c+');
    if (!$fp) return;
    flock($fp, LOCK_EX);
    $last = (float)stream_get_contents($fp);
    $wait = $last + $minGapMs / 1000 - microtime(true);
    if ($wait > 0) usleep((int)(min($wait, 2.0) * 1000000));
    ftruncate($fp, 0);
    rewind($fp);
    fwrite($fp, (string)microtime(true));
    flock($fp, LOCK_UN);
    fclose($fp);
}

/* ---------------------------------------------------------------- Services */

const UK_BBOX = '-8.75,49.8,1.95,60.95';

function is_uk_postcode($q)
{
    return (bool)preg_match('/^[A-Z]{1,2}\d[A-Z\d]?\s*\d[A-Z]{2}$/i', trim($q));
}

function geo_search($q, $lat = null, $lng = null)
{
    $q = trim($q);
    if (strlen($q) < 2) return [];
    $key = sha1('s|' . strtolower($q) . '|' . ($lat !== null ? round($lat, 1) . ',' . round($lng, 1) : ''));
    $c = cache_get($key, 86400 * 30);
    if ($c !== null) return $c;

    $out = [];
    if (is_uk_postcode($q)) {
        try {
            list($code, $j) = http_get_json(rtrim(cfg('geocoder.postcodes', 'https://api.postcodes.io'), '/') . '/postcodes/' . rawurlencode(strtoupper(preg_replace('/\s+/', '', $q))));
            if ($code === 200 && !empty($j['result'])) {
                $r = $j['result'];
                $out[] = [
                    'label' => $r['postcode'],
                    'sub' => implode(', ', array_filter([$r['admin_ward'] ?? null, $r['admin_district'] ?? null])),
                    'lat' => (float)$r['latitude'], 'lng' => (float)$r['longitude'], 'type' => 'postcode',
                ];
            }
        } catch (Throwable $e) {
            log_error('postcodes.io: ' . $e->getMessage());
        }
    }

    try {
        $params = ['q' => $q, 'limit' => 8, 'lang' => 'en', 'bbox' => UK_BBOX];
        if ($lat !== null && $lng !== null) { $params['lat'] = round($lat, 3); $params['lon'] = round($lng, 3); }
        list($code, $j) = http_get_json(rtrim(cfg('geocoder.photon', 'https://photon.komoot.io'), '/') . '/api/?' . http_build_query($params));
        if ($code === 200 && !empty($j['features'])) {
            foreach ($j['features'] as $f) {
                $p = $f['properties'];
                if (!empty($p['countrycode']) && strtoupper($p['countrycode']) !== 'GB') continue;
                $street = trim(($p['housenumber'] ?? '') . ' ' . ($p['street'] ?? ''));
                $name = $p['name'] ?? $street;
                if ($name === '') continue;
                $sub = array_filter([
                    $street !== $name ? $street : null,
                    $p['district'] ?? null,
                    $p['city'] ?? ($p['county'] ?? null),
                    $p['postcode'] ?? null,
                ]);
                $out[] = [
                    'label' => $name,
                    'sub' => implode(', ', array_unique($sub)),
                    'lat' => (float)$f['geometry']['coordinates'][1],
                    'lng' => (float)$f['geometry']['coordinates'][0],
                    'type' => $p['osm_value'] ?? 'place',
                ];
            }
        }
    } catch (Throwable $e) {
        log_error('photon: ' . $e->getMessage());
    }

    if (!$out) {
        // Fallback: Nominatim (explicit search, throttled to 1 req/s)
        try {
            service_throttle('nominatim', 1100);
            $url = rtrim(cfg('geocoder.nominatim', 'https://nominatim.openstreetmap.org'), '/') . '/search?' . http_build_query([
                'q' => $q, 'format' => 'jsonv2', 'countrycodes' => 'gb', 'limit' => 6, 'addressdetails' => 0,
            ]);
            list($code, $j) = http_get_json($url);
            if ($code === 200 && is_array($j)) {
                foreach ($j as $r) {
                    $parts = explode(', ', $r['display_name']);
                    $out[] = [
                        'label' => $parts[0],
                        'sub' => implode(', ', array_slice($parts, 1, 3)),
                        'lat' => (float)$r['lat'], 'lng' => (float)$r['lon'], 'type' => $r['type'] ?? 'place',
                    ];
                }
            }
        } catch (Throwable $e) {
            log_error('nominatim search: ' . $e->getMessage());
        }
    }

    // De-duplicate entries with the same name within ~500 m
    $res = [];
    foreach ($out as $o) {
        foreach ($res as $r) {
            if (strcasecmp(str_replace(' ', '', $r['label']), str_replace(' ', '', $o['label'])) === 0
                && haversine($r['lat'], $r['lng'], $o['lat'], $o['lng']) < 500) continue 2;
        }
        $res[] = $o;
    }
    if ($res) cache_put($key, $res);
    return $res;
}

function geo_reverse($lat, $lng)
{
    $key = sha1('r|' . round($lat, 4) . ',' . round($lng, 4));
    $c = cache_get($key, 86400 * 60);
    if ($c !== null) return $c;
    service_throttle('nominatim', 1100);
    $url = rtrim(cfg('geocoder.nominatim', 'https://nominatim.openstreetmap.org'), '/') . '/reverse?' . http_build_query([
        'lat' => $lat, 'lon' => $lng, 'format' => 'jsonv2', 'zoom' => 18, 'addressdetails' => 1,
    ]);
    list($code, $j) = http_get_json($url);
    if ($code !== 200 || empty($j['address'])) {
        return ['label' => sprintf('%.5f, %.5f', $lat, $lng), 'sub' => '', 'postcode' => null];
    }
    $a = $j['address'];
    $line1 = trim(($a['house_number'] ?? '') . ' ' . ($a['road'] ?? ($a['pedestrian'] ?? ($a['footway'] ?? ''))));
    $named = $j['name'] ?? '';
    $label = $named && stripos($line1, $named) === false ? $named . ($line1 ? ', ' . $line1 : '') : ($line1 ?: $named);
    $town = $a['suburb'] ?? ($a['village'] ?? ($a['town'] ?? ($a['city'] ?? '')));
    $city = $a['city'] ?? ($a['town'] ?? ($a['county'] ?? ''));
    $sub = implode(', ', array_unique(array_filter([$town, $city !== $town ? $city : null, $a['postcode'] ?? null])));
    $res = ['label' => $label ?: $sub, 'sub' => $sub, 'postcode' => $a['postcode'] ?? null];
    cache_put($key, $res);
    return $res;
}

/** Driving route through 2+ points [[lat,lng],...]. */
function geo_route(array $pts)
{
    $coords = [];
    foreach ($pts as $p) $coords[] = round($p[1], 5) . ',' . round($p[0], 5);
    $key = sha1('rt|' . implode(';', $coords));
    $c = cache_get($key, 86400 * 3);
    if ($c !== null) return $c;
    $url = rtrim(cfg('routing_url', 'https://router.project-osrm.org'), '/') . '/route/v1/driving/' .
        implode(';', $coords) . '?overview=full&geometries=polyline&steps=false&alternatives=false';
    list($code, $j) = http_get_json($url, 10);
    if ($code !== 200 || ($j['code'] ?? '') !== 'Ok' || empty($j['routes'])) {
        throw new ApiError('No driving route could be found between those points.', 422, 'no_route');
    }
    $r = $j['routes'][0];
    $res = ['distance_m' => (int)round($r['distance']), 'duration_s' => (int)round($r['duration']), 'polyline' => $r['geometry']];
    cache_put($key, $res);
    return $res;
}
