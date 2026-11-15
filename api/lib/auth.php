<?php
/**
 * Token based authentication. Tokens are sent in the X-Auth-Token header
 * (works on mod_php and PHP-FPM, unlike Authorization which some setups strip).
 */

const TOKEN_TTL_DAYS = 90;

function auth_token_from_request()
{
    $t = $_SERVER['HTTP_X_AUTH_TOKEN'] ?? '';
    if ($t === '' && !empty($_SERVER['HTTP_AUTHORIZATION']) && stripos($_SERVER['HTTP_AUTHORIZATION'], 'bearer ') === 0) {
        $t = trim(substr($_SERVER['HTTP_AUTHORIZATION'], 7));
    }
    return preg_match('/^[a-f0-9]{64}$/', $t) ? $t : '';
}

function current_user()
{
    if (array_key_exists('__user', $GLOBALS)) return $GLOBALS['__user'];
    $GLOBALS['__user'] = null;
    $t = auth_token_from_request();
    if ($t === '') return null;
    $hash = hash('sha256', $t);
    $u = row('SELECT u.*, t.id AS token_id, t.last_used_at AS token_used
              FROM auth_tokens t JOIN users u ON u.id = t.user_id
              WHERE t.token_hash = ? AND t.expires_at > ? AND u.active = 1', [$hash, now()]);
    if (!$u) return null;
    if (!$u['token_used'] || strtotime($u['token_used'] . ' UTC') < time() - 600) {
        q('UPDATE auth_tokens SET last_used_at = ?, expires_at = ? WHERE id = ?',
            [now(), gmdate('Y-m-d H:i:s', time() + TOKEN_TTL_DAYS * 86400), $u['token_id']]);
    }
    $GLOBALS['__user'] = $u;
    return $u;
}

function require_user()
{
    $u = current_user();
    if (!$u) fail('Please sign in again.', 401, 'auth');
    return $u;
}

function require_admin()
{
    $u = require_user();
    if ($u['role'] !== 'admin') fail('Only an administrator can do that.', 403, 'forbidden');
    return $u;
}

function is_admin($u)
{
    return $u && $u['role'] === 'admin';
}

function issue_token($userId)
{
    $t = token(32);
    insert('auth_tokens', [
        'user_id' => $userId,
        'token_hash' => hash('sha256', $t),
        'created_at' => now(),
        'last_used_at' => now(),
        'expires_at' => gmdate('Y-m-d H:i:s', time() + TOKEN_TTL_DAYS * 86400),
        'user_agent' => substr($_SERVER['HTTP_USER_AGENT'] ?? '', 0, 255),
    ]);
    if (mt_rand(1, 20) === 1) q('DELETE FROM auth_tokens WHERE expires_at < ?', [now()]);
    return $t;
}

function public_user(array $u)
{
    $prefs = $u['prefs'] ? json_decode($u['prefs'], true) : null;
    return [
        'id' => (int)$u['id'],
        'name' => $u['name'],
        'email' => $u['email'],
        'phone' => $u['phone'],
        'badge_no' => $u['badge_no'],
        'role' => $u['role'],
        'vehicle_id' => $u['vehicle_id'] ? (int)$u['vehicle_id'] : null,
        'active' => (bool)$u['active'],
        'prefs' => is_array($prefs) ? $prefs : new stdClass(),
        'last_login_at' => iso($u['last_login_at']),
    ];
}
