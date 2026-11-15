<?php
/**
 * JSON API front controller:  api/?r=<route>
 * Requests/responses are JSON. Authenticated routes need the X-Auth-Token header.
 */
require __DIR__ . '/lib/bootstrap.php';

header('X-Content-Type-Options: nosniff');
header('Referrer-Policy: same-origin');

// route => [handler file, function, access (public|user|admin), write?]
$ROUTES = [
    // public
    'config'          => ['public', 'h_public_config', 'public', false],
    'public.quote'    => ['public', 'h_public_quote', 'public', true],
    'public.book'     => ['public', 'h_public_book', 'public', true],
    'public.track'    => ['public', 'h_public_track', 'public', false],
    'public.cancel'   => ['public', 'h_public_cancel', 'public', true],
    'geo.search'      => ['geo', 'h_geo_search', 'public', false],
    'geo.reverse'     => ['geo', 'h_geo_reverse', 'public', false],
    'geo.route'       => ['geo', 'h_geo_route', 'public', true],
    'auth.login'      => ['auth', 'h_login', 'public', true],
    // signed in
    'auth.logout'     => ['auth', 'h_logout', 'user', true],
    'auth.password'   => ['auth', 'h_password', 'user', true],
    'auth.profile'    => ['auth', 'h_profile', 'user', true],
    'bootstrap'       => ['app', 'h_bootstrap', 'user', false],
    'trip.start'      => ['trips', 'h_trip_start', 'user', true],
    'trip.points'     => ['trips', 'h_trip_points', 'user', true],
    'trip.finish'     => ['trips', 'h_trip_finish', 'user', true],
    'trip.cancel'     => ['trips', 'h_trip_cancel', 'user', true],
    'trip.list'       => ['trips', 'h_trip_list', 'user', false],
    'trip.get'        => ['trips', 'h_trip_get', 'user', false],
    'trip.update'     => ['trips', 'h_trip_update', 'user', true],
    'trip.email'      => ['trips', 'h_trip_email', 'user', true],
    'trip.pdf'        => ['trips', 'h_trip_pdf', 'user', false],
    'trip.delete'     => ['trips', 'h_trip_delete', 'admin', true],
    'trip.csv'        => ['trips', 'h_trip_csv', 'user', false],
    'route.list'      => ['routes', 'h_route_list', 'user', false],
    'route.save'      => ['routes', 'h_route_save', 'user', true],
    'route.delete'    => ['routes', 'h_route_delete', 'user', true],
    'route.fromTrip'  => ['routes', 'h_route_from_trip', 'user', true],
    'booking.list'    => ['bookings', 'h_booking_list', 'user', false],
    'booking.get'     => ['bookings', 'h_booking_get', 'user', false],
    'booking.create'  => ['bookings', 'h_booking_create', 'user', true],
    'booking.accept'  => ['bookings', 'h_booking_accept', 'user', true],
    'booking.release' => ['bookings', 'h_booking_release', 'user', true],
    'booking.status'  => ['bookings', 'h_booking_status', 'user', true],
    'booking.assign'  => ['bookings', 'h_booking_assign', 'admin', true],
    'driver.ping'     => ['driver', 'h_driver_ping', 'user', true],
    'live'            => ['driver', 'h_live', 'admin', false],
    'report.summary'  => ['reports', 'h_report_summary', 'user', false],
    // admin
    'settings.save'   => ['admin', 'h_settings_save', 'admin', true],
    'mail.test'       => ['admin', 'h_mail_test', 'admin', true],
    'tariff.list'     => ['admin', 'h_tariff_list', 'admin', false],
    'tariff.save'     => ['admin', 'h_tariff_save', 'admin', true],
    'tariff.delete'   => ['admin', 'h_tariff_delete', 'admin', true],
    'extra.list'      => ['admin', 'h_extra_list', 'admin', false],
    'extra.save'      => ['admin', 'h_extra_save', 'admin', true],
    'extra.delete'    => ['admin', 'h_extra_delete', 'admin', true],
    'user.list'       => ['admin', 'h_user_list', 'admin', false],
    'user.save'       => ['admin', 'h_user_save', 'admin', true],
    'vehicle.list'    => ['admin', 'h_vehicle_list', 'user', false],
    'vehicle.save'    => ['admin', 'h_vehicle_save', 'admin', true],
    'vehicle.delete'  => ['admin', 'h_vehicle_delete', 'admin', true],
];

$r = isset($_GET['r']) ? (string)$_GET['r'] : '';
if (!isset($ROUTES[$r])) json_error('Unknown API route', 404, 'not_found');
list($file, $fn, $access, $write) = $ROUTES[$r];

$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
if ($method === 'OPTIONS') { http_response_code(204); exit; }
if ($write && $method !== 'POST') json_error('Use POST for this route', 405, 'method');

if ($access === 'user') require_user();
if ($access === 'admin') require_admin();

require __DIR__ . '/handlers/' . $file . '.php';
$result = $fn(input());
json_out($result);
