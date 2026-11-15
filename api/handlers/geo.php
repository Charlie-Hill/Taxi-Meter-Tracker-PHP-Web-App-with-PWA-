<?php

function h_geo_search(array $in)
{
    rate_limit('geo:' . client_ip(), 120, 60);
    $q = in_str($in, 'q', 120);
    $lat = in_lat($in['lat'] ?? null);
    $lng = in_lng($in['lng'] ?? null);
    return ['results' => geo_search($q, $lat, $lat !== null ? $lng : null)];
}

function h_geo_reverse(array $in)
{
    rate_limit('georev:' . client_ip(), 40, 60);
    $lat = in_lat($in['lat'] ?? null);
    $lng = in_lng($in['lng'] ?? null);
    if ($lat === null || $lng === null) fail('lat/lng required', 422);
    try {
        return geo_reverse($lat, $lng);
    } catch (Throwable $e) {
        log_error('reverse: ' . $e->getMessage());
        return ['label' => sprintf('%.5f, %.5f', $lat, $lng), 'sub' => '', 'postcode' => null];
    }
}

function h_geo_route(array $in)
{
    rate_limit('route:' . client_ip(), 60, 60);
    $pts = [];
    foreach ((isset($in['points']) && is_array($in['points']) ? $in['points'] : []) as $p) {
        if (!is_array($p) || count($p) < 2) continue;
        $la = in_lat($p[0]); $lo = in_lng($p[1]);
        if ($la !== null && $lo !== null) $pts[] = [$la, $lo];
    }
    if (count($pts) < 2 || count($pts) > 10) fail('Provide between 2 and 10 points', 422);
    try {
        return geo_route($pts);
    } catch (ApiError $e) {
        throw $e;
    } catch (Throwable $e) {
        log_error('route: ' . $e->getMessage());
        fail('The routing service is unavailable right now.', 503, 'routing_down');
    }
}
