<?php
require_once APP_ROOT . '/api/handlers/app.php';
require_once APP_ROOT . '/api/lib/mailer.php';

function h_settings_save(array $in)
{
    $u = require_admin();
    $defaults = settings_defaults();
    $s = isset($in['settings']) && is_array($in['settings']) ? $in['settings'] : [];
    foreach ($s as $k => $v) {
        if (!array_key_exists($k, $defaults) || is_array($v)) continue;
        $v = is_bool($v) ? ($v ? '1' : '0') : trim((string)$v);
        if ($k === 'smtp_pass' && $v === '') continue; // keep existing
        if (in_array($k, ['company_email', 'mail_from'], true) && $v !== '' && !filter_var($v, FILTER_VALIDATE_EMAIL)) {
            fail("'$k' must be a valid email address", 422);
        }
        if ($k === 'vat_rate' && !is_numeric($v)) $v = '20';
        if (in_array($k, ['default_lat', 'default_lng', 'gps_max_accuracy'], true) && !is_numeric($v)) continue;
        setting_set($k, str_cut($v, 2000));
    }
    return ['settings' => settings_for_user($u)];
}

function h_mail_test(array $in)
{
    $u = require_admin();
    $to = in_email($in, 'to') ?: $u['email'];
    send_mail($to, 'Test email from ' . setting('company_name'),
        '<p>This is a test email from your taxi app. Email is working.</p>', 'This is a test email from your taxi app. Email is working.');
    return ['sent' => true, 'to' => $to];
}

/* ---------------------------------------------------------------- Tariffs */

function h_tariff_list(array $in)
{
    require_admin();
    return ['items' => array_map('tariff_row', rows('SELECT * FROM tariffs ORDER BY sort, id'))];
}

function clean_rules($rules)
{
    $out = [];
    if (!is_array($rules)) return $out;
    foreach (array_slice($rules, 0, 30) as $r) {
        if (!is_array($r)) continue;
        $from = preg_match('/^\d{2}:\d{2}$/', $r['from'] ?? '') ? $r['from'] : '00:00';
        $to = preg_match('/^\d{2}:\d{2}$/', $r['to'] ?? '') ? $r['to'] : '24:00';
        if (!empty($r['holiday'])) {
            $out[] = ['holiday' => true, 'from' => $from, 'to' => $to];
        } elseif (!empty($r['date']) && preg_match('/^\d{2}-\d{2}$/', $r['date'])) {
            $out[] = ['date' => $r['date'], 'from' => $from, 'to' => $to];
        } else {
            $days = array_values(array_unique(array_filter(array_map('intval', (array)($r['days'] ?? [])), function ($d) { return $d >= 0 && $d <= 6; })));
            if ($days) $out[] = ['days' => $days, 'from' => $from, 'to' => $to];
        }
    }
    return $out;
}

function h_tariff_save(array $in)
{
    require_admin();
    $data = [
        'name' => in_str($in, 'name', 60, true),
        'code' => in_str($in, 'code', 10) ?: 'T',
        'initial_pence' => in_int($in, 'initial_pence', 0, 0, 100000),
        'initial_m' => in_int($in, 'initial_m', 0, 0, 100000),
        'inc_pence' => in_int($in, 'inc_pence', 20, 1, 10000),
        'inc_m' => in_int($in, 'inc_m', 160, 1, 100000),
        'inc_s' => in_int($in, 'inc_s', 0, 0, 3600),
        'min_fare_pence' => in_int($in, 'min_fare_pence', 0, 0, 100000),
        'rules' => json_encode(clean_rules($in['rules'] ?? [])),
        'priority' => in_int($in, 'priority', 0, -100, 100),
        'is_default' => in_bool($in, 'is_default') ? 1 : 0,
        'active' => in_bool($in, 'active', true) ? 1 : 0,
        'sort' => in_int($in, 'sort', 0),
    ];
    $id = in_int($in, 'id');
    if ($data['is_default']) q('UPDATE tariffs SET is_default = 0');
    if ($id) update_row('tariffs', $data, 'id = ?', [$id]);
    else $id = insert('tariffs', $data);
    return ['tariff' => tariff_row(row('SELECT * FROM tariffs WHERE id = ?', [$id]))];
}

function h_tariff_delete(array $in)
{
    require_admin();
    q('UPDATE tariffs SET active = 0, is_default = 0 WHERE id = ?', [in_int($in, 'id', 0)]);
    return ['deleted' => true];
}

/* ----------------------------------------------------------------- Extras */

function h_extra_list(array $in)
{
    require_admin();
    return ['items' => array_map(function ($e) {
        return ['id' => (int)$e['id'], 'name' => $e['name'], 'amount' => (int)$e['amount_pence'], 'active' => (bool)$e['active'], 'sort' => (int)$e['sort']];
    }, rows('SELECT * FROM extras ORDER BY sort, id'))];
}

function h_extra_save(array $in)
{
    require_admin();
    $data = [
        'name' => in_str($in, 'name', 60, true),
        'amount_pence' => in_int($in, 'amount', 0, 0, 100000),
        'active' => in_bool($in, 'active', true) ? 1 : 0,
        'sort' => in_int($in, 'sort', 0),
    ];
    $id = in_int($in, 'id');
    if ($id) update_row('extras', $data, 'id = ?', [$id]);
    else $id = insert('extras', $data);
    return ['id' => $id];
}

function h_extra_delete(array $in)
{
    require_admin();
    q('DELETE FROM extras WHERE id = ?', [in_int($in, 'id', 0)]);
    return ['deleted' => true];
}

/* ------------------------------------------------------------------ Users */

function h_user_list(array $in)
{
    require_admin();
    $items = rows('SELECT u.*, d.status AS live_status, d.updated_at AS live_at FROM users u LEFT JOIN driver_status d ON d.user_id = u.id ORDER BY u.active DESC, u.name');
    return ['items' => array_map(function ($u) {
        return public_user($u) + ['live_status' => $u['live_status'], 'live_at' => iso($u['live_at'])];
    }, $items)];
}

function h_user_save(array $in)
{
    $me = require_admin();
    $id = in_int($in, 'id');
    $email = in_email($in, 'email', true);
    $dupe = val('SELECT id FROM users WHERE email = ? AND id <> ?', [$email, (int)$id]);
    if ($dupe) fail('Another account already uses that email address.', 422);
    $role = in_str($in, 'role', 10) === 'admin' ? 'admin' : 'driver';
    $active = in_bool($in, 'active', true) ? 1 : 0;
    if ($id && (int)$id === (int)$me['id'] && ($role !== 'admin' || !$active)) {
        fail('You cannot remove your own administrator access.', 422);
    }
    $vid = in_int($in, 'vehicle_id');
    $data = [
        'email' => $email,
        'name' => in_str($in, 'name', 120, true),
        'phone' => in_nstr($in, 'phone', 40),
        'badge_no' => in_nstr($in, 'badge_no', 60),
        'role' => $role,
        'vehicle_id' => $vid ?: null,
        'active' => $active,
    ];
    $pass = (string)($in['password'] ?? '');
    if ($pass !== '') {
        if (strlen($pass) < 8) fail('Passwords must be at least 8 characters.', 422);
        $data['password_hash'] = password_hash($pass, PASSWORD_DEFAULT);
    }
    if ($id) {
        update_row('users', $data, 'id = ?', [$id]);
        if (!$active || $pass !== '') q('DELETE FROM auth_tokens WHERE user_id = ?', [$id]);
    } else {
        if ($pass === '') fail('Set a password for the new account.', 422);
        $data['created_at'] = now();
        $id = insert('users', $data);
    }
    return ['user' => public_user(row('SELECT * FROM users WHERE id = ?', [$id]))];
}

/* --------------------------------------------------------------- Vehicles */

function h_vehicle_list(array $in)
{
    $u = require_user();
    $sql = is_admin($u) ? 'SELECT * FROM vehicles ORDER BY active DESC, reg' : 'SELECT * FROM vehicles WHERE active = 1 ORDER BY reg';
    return ['items' => array_map('vehicle_out', rows($sql))];
}

function h_vehicle_save(array $in)
{
    require_admin();
    $data = [
        'reg' => strtoupper(in_str($in, 'reg', 20, true)),
        'make' => in_nstr($in, 'make', 60),
        'model' => in_nstr($in, 'model', 60),
        'colour' => in_nstr($in, 'colour', 40),
        'plate_no' => in_nstr($in, 'plate_no', 40),
        'seats' => in_int($in, 'seats', 4, 1, 16),
        'wheelchair' => in_bool($in, 'wheelchair') ? 1 : 0,
        'active' => in_bool($in, 'active', true) ? 1 : 0,
    ];
    $id = in_int($in, 'id');
    if ($id) update_row('vehicles', $data, 'id = ?', [$id]);
    else $id = insert('vehicles', $data + ['created_at' => now()]);
    return ['vehicle' => vehicle_out(row('SELECT * FROM vehicles WHERE id = ?', [$id]))];
}

function h_vehicle_delete(array $in)
{
    require_admin();
    q('UPDATE vehicles SET active = 0 WHERE id = ?', [in_int($in, 'id', 0)]);
    return ['deleted' => true];
}
