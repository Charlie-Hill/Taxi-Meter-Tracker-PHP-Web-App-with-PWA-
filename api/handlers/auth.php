<?php

function h_login(array $in)
{
    $email = strtolower(in_str($in, 'email', 190, true));
    $pass = (string)($in['password'] ?? '');
    rate_limit('login-ip:' . client_ip(), 20, 600);
    rate_limit('login-email:' . $email, 8, 600);
    $u = row('SELECT * FROM users WHERE email = ? AND active = 1', [$email]);
    if (!$u || !password_verify($pass, $u['password_hash'])) {
        usleep(300000);
        fail('Email or password is incorrect.', 401, 'bad_login');
    }
    if (password_needs_rehash($u['password_hash'], PASSWORD_DEFAULT)) {
        q('UPDATE users SET password_hash = ? WHERE id = ?', [password_hash($pass, PASSWORD_DEFAULT), $u['id']]);
    }
    q('UPDATE users SET last_login_at = ? WHERE id = ?', [now(), $u['id']]);
    q('DELETE FROM rate_limits WHERE k = ?', ['login-email:' . $email]);
    return ['token' => issue_token((int)$u['id']), 'user' => public_user($u)];
}

function h_logout(array $in)
{
    $t = auth_token_from_request();
    if ($t) q('DELETE FROM auth_tokens WHERE token_hash = ?', [hash('sha256', $t)]);
    $u = current_user();
    if ($u) q("UPDATE driver_status SET status = 'offline', updated_at = ? WHERE user_id = ?", [now(), $u['id']]);
    return ['signed_out' => true];
}

function h_password(array $in)
{
    $u = require_user();
    $cur = (string)($in['current'] ?? '');
    $new = (string)($in['password'] ?? '');
    if (!password_verify($cur, $u['password_hash'])) fail('Your current password is not correct.', 422);
    if (strlen($new) < 8) fail('Choose a password of at least 8 characters.', 422);
    q('UPDATE users SET password_hash = ? WHERE id = ?', [password_hash($new, PASSWORD_DEFAULT), $u['id']]);
    // Sign out other devices
    $t = auth_token_from_request();
    q('DELETE FROM auth_tokens WHERE user_id = ? AND token_hash <> ?', [$u['id'], hash('sha256', $t)]);
    return ['changed' => true];
}

function h_profile(array $in)
{
    $u = require_user();
    $data = [];
    if (isset($in['name'])) $data['name'] = in_str($in, 'name', 120, true);
    if (isset($in['phone'])) $data['phone'] = in_nstr($in, 'phone', 40);
    if (isset($in['badge_no'])) $data['badge_no'] = in_nstr($in, 'badge_no', 60);
    if (array_key_exists('vehicle_id', $in)) {
        $vid = in_int($in, 'vehicle_id');
        if ($vid && !val('SELECT id FROM vehicles WHERE id = ? AND active = 1', [$vid])) fail('Unknown vehicle', 422);
        $data['vehicle_id'] = $vid ?: null;
    }
    if (isset($in['prefs']) && is_array($in['prefs'])) {
        $prefs = json_decode($u['prefs'] ?: '{}', true) ?: [];
        foreach ($in['prefs'] as $k => $v) {
            if (preg_match('/^[a-z_]{1,32}$/', $k) && (is_scalar($v) || $v === null)) $prefs[$k] = $v;
        }
        $data['prefs'] = json_encode($prefs);
    }
    update_row('users', $data, 'id = ?', [$u['id']]);
    return ['user' => public_user(row('SELECT * FROM users WHERE id = ?', [$u['id']]))];
}
