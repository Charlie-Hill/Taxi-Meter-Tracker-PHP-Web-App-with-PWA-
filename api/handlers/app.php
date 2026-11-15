<?php

function client_config()
{
    $tiles = cfg('tiles', []);
    return [
        'version' => APP_VERSION,
        'tiles' => $tiles,
        'company_name' => setting('company_name'),
        'company_phone' => setting('company_phone'),
        'distance_unit' => setting('distance_unit', 'mi'),
        'default_center' => [(float)setting('default_lat'), (float)setting('default_lng')],
        'booking_enabled' => setting('booking_enabled') === '1',
        'timezone' => cfg('timezone', 'Europe/London'),
        'app_url' => app_url(),
    ];
}

function settings_for_user(array $u)
{
    $s = settings_all();
    unset($s['smtp_pass']);
    if (!is_admin($u)) {
        foreach (array_keys($s) as $k) if (strpos($k, 'smtp_') === 0 || strpos($k, 'mail_') === 0) unset($s[$k]);
    }
    $s['smtp_pass_set'] = setting('smtp_pass') !== '' && setting('smtp_pass') !== null;
    $s['mail_configured'] = mail_configured_light();
    return $s;
}

function mail_configured_light()
{
    $from = setting('mail_from') ?: setting('company_email');
    return $from && (setting('mail_transport') !== 'smtp' || setting('smtp_host'));
}

function h_bootstrap(array $in)
{
    $u = require_user();
    $vehicles = array_map('vehicle_out', rows('SELECT * FROM vehicles WHERE active = 1 ORDER BY reg'));
    $extras = array_map(function ($e) {
        return ['id' => (int)$e['id'], 'name' => $e['name'], 'amount' => (int)$e['amount_pence']];
    }, rows('SELECT * FROM extras WHERE active = 1 ORDER BY sort, id'));
    $active = row("SELECT uuid FROM trips WHERE driver_id = ? AND status = 'active' ORDER BY id DESC LIMIT 1", [$u['id']]);
    return [
        'user' => public_user($u),
        'config' => client_config(),
        'settings' => settings_for_user($u),
        'tariffs' => tariffs_active(),
        'extras' => $extras,
        'vehicles' => $vehicles,
        'active_trip_uuid' => $active ? $active['uuid'] : null,
        'server_time' => time() * 1000,
    ];
}

function vehicle_out(array $v)
{
    return [
        'id' => (int)$v['id'], 'reg' => $v['reg'], 'make' => $v['make'], 'model' => $v['model'],
        'colour' => $v['colour'], 'plate_no' => $v['plate_no'], 'seats' => (int)$v['seats'],
        'wheelchair' => (bool)$v['wheelchair'], 'active' => (bool)$v['active'],
    ];
}
