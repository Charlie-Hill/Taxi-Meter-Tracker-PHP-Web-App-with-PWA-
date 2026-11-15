<?php
/**
 * Core helpers: config, database, input validation, JSON output, settings, rate limiting.
 * Compatible with PHP 7.4+.
 */

class ApiError extends Exception
{
    public $status;
    public $errCode;

    public function __construct($message, $status = 400, $errCode = null)
    {
        parent::__construct($message);
        $this->status = $status;
        $this->errCode = $errCode;
    }
}

function cfg($path, $default = null)
{
    $node = $GLOBALS['CFG'] ?? [];
    foreach (explode('.', $path) as $part) {
        if (!is_array($node) || !array_key_exists($part, $node)) {
            return $default;
        }
        $node = $node[$part];
    }
    return $node;
}

/* ---------------------------------------------------------------- Database */

function db()
{
    static $pdo = null;
    if ($pdo === null) {
        $c = cfg('db');
        $dsn = sprintf('mysql:host=%s;port=%d;dbname=%s;charset=%s',
            $c['host'], (int)($c['port'] ?? 3306), $c['name'], $c['charset'] ?? 'utf8mb4');
        $pdo = new PDO($dsn, $c['user'], $c['pass'], [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
            PDO::ATTR_EMULATE_PREPARES => false,
        ]);
        $pdo->exec("SET time_zone = '+00:00'");
    }
    return $pdo;
}

function q($sql, array $params = [])
{
    $st = db()->prepare($sql);
    $st->execute($params);
    return $st;
}

function row($sql, array $params = [])
{
    $r = q($sql, $params)->fetch();
    return $r === false ? null : $r;
}

function rows($sql, array $params = [])
{
    return q($sql, $params)->fetchAll();
}

function val($sql, array $params = [])
{
    $v = q($sql, $params)->fetchColumn();
    return $v === false ? null : $v;
}

function insert($table, array $data)
{
    $cols = array_keys($data);
    $sql = 'INSERT INTO `' . $table . '` (`' . implode('`,`', $cols) . '`) VALUES (' .
        implode(',', array_fill(0, count($cols), '?')) . ')';
    q($sql, array_values($data));
    return (int)db()->lastInsertId();
}

function update_row($table, array $data, $where, array $params = [])
{
    if (!$data) return 0;
    $set = [];
    foreach (array_keys($data) as $c) $set[] = '`' . $c . '` = ?';
    $sql = 'UPDATE `' . $table . '` SET ' . implode(', ', $set) . ' WHERE ' . $where;
    return q($sql, array_merge(array_values($data), $params))->rowCount();
}

function now()
{
    return gmdate('Y-m-d H:i:s');
}

/** Epoch milliseconds (or ISO string) to UTC DATETIME string. */
function to_dt($v)
{
    if ($v === null || $v === '') return null;
    if (is_numeric($v)) {
        $s = (float)$v;
        if ($s > 1e11) $s /= 1000; // ms
        return gmdate('Y-m-d H:i:s', (int)round($s));
    }
    $t = strtotime((string)$v);
    return $t ? gmdate('Y-m-d H:i:s', $t) : null;
}

/** UTC DATETIME string to ISO-8601 (for the client). */
function iso($dt)
{
    return $dt ? str_replace(' ', 'T', $dt) . 'Z' : null;
}

/** Format a UTC DATETIME in the app's local time zone (Europe/London). */
function local_time($dt, $format = 'd/m/Y H:i')
{
    if (!$dt) return '';
    $d = new DateTime($dt, new DateTimeZone('UTC'));
    $d->setTimezone(new DateTimeZone(cfg('timezone', 'Europe/London')));
    return $d->format($format);
}

/* ------------------------------------------------------------ Input/Output */

function input()
{
    static $in = null;
    if ($in === null) {
        $in = [];
        $raw = file_get_contents('php://input');
        if ($raw !== '' && $raw !== false) {
            $j = json_decode($raw, true);
            if (is_array($j)) $in = $j;
        }
        if (!empty($_POST)) $in = array_merge($_POST, $in);
        $in = array_merge($_GET, $in);
        unset($in['r']);
    }
    return $in;
}

/** UTF-8 safe truncate (works without mbstring). */
function str_cut($s, $max)
{
    $s = (string)$s;
    if (function_exists('mb_substr')) return mb_substr($s, 0, $max, 'UTF-8');
    if (strlen($s) <= $max) return $s;
    return preg_match('/^.{0,' . (int)$max . '}/us', $s, $m) ? $m[0] : substr($s, 0, $max);
}

function in_str(array $in, $key, $max = 255, $required = false)
{
    $v = isset($in[$key]) && !is_array($in[$key]) ? trim((string)$in[$key]) : '';
    if ($v === '' && $required) fail("'$key' is required", 422);
    return str_cut($v, $max);
}

function in_nstr(array $in, $key, $max = 255)
{
    $v = in_str($in, $key, $max);
    return $v === '' ? null : $v;
}

function in_int(array $in, $key, $default = null, $min = null, $max = null)
{
    if (!isset($in[$key]) || $in[$key] === '' || !is_numeric($in[$key])) return $default;
    $v = (int)round((float)$in[$key]);
    if ($min !== null && $v < $min) $v = $min;
    if ($max !== null && $v > $max) $v = $max;
    return $v;
}

function in_float(array $in, $key, $default = null)
{
    if (!isset($in[$key]) || $in[$key] === '' || !is_numeric($in[$key])) return $default;
    return (float)$in[$key];
}

function in_bool(array $in, $key, $default = false)
{
    if (!isset($in[$key])) return $default;
    $v = $in[$key];
    return $v === true || $v === 1 || $v === '1' || $v === 'true' || $v === 'on';
}

function in_email(array $in, $key, $required = false)
{
    $v = strtolower(in_str($in, $key, 190, $required));
    if ($v !== '' && !filter_var($v, FILTER_VALIDATE_EMAIL)) fail('Please enter a valid email address', 422);
    return $v === '' ? null : $v;
}

function in_lat($v)
{
    return is_numeric($v) && $v >= -90 && $v <= 90 ? (float)$v : null;
}

function in_lng($v)
{
    return is_numeric($v) && $v >= -180 && $v <= 180 ? (float)$v : null;
}

function fail($msg, $status = 400, $code = null)
{
    throw new ApiError($msg, $status, $code);
}

function json_out($data, $status = 200)
{
    if (!headers_sent()) {
        http_response_code($status);
        header('Content-Type: application/json; charset=utf-8');
        header('Cache-Control: no-store');
    }
    echo json_encode(['ok' => $status < 400, 'data' => $data], JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);
    run_deferred();
    exit;
}

function json_error($msg, $status = 400, $code = null)
{
    if (!headers_sent()) {
        http_response_code($status);
        header('Content-Type: application/json; charset=utf-8');
        header('Cache-Control: no-store');
    }
    echo json_encode(['ok' => false, 'error' => $msg, 'code' => $code], JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE);
    exit;
}

/** Work to run after the response has been sent (e.g. emailing receipts). */
function defer(callable $fn)
{
    $GLOBALS['__deferred'][] = $fn;
}

function run_deferred()
{
    if (empty($GLOBALS['__deferred'])) return;
    ignore_user_abort(true);
    if (function_exists('fastcgi_finish_request')) {
        fastcgi_finish_request();
    } else {
        @ob_end_flush();
        @flush();
    }
    foreach ($GLOBALS['__deferred'] as $fn) {
        try {
            $fn();
        } catch (Throwable $e) {
            log_error('deferred: ' . $e->getMessage());
        }
    }
    $GLOBALS['__deferred'] = [];
}

function token($bytes = 16)
{
    return bin2hex(random_bytes($bytes));
}

function uuid4()
{
    $d = random_bytes(16);
    $d[6] = chr((ord($d[6]) & 0x0f) | 0x40);
    $d[8] = chr((ord($d[8]) & 0x3f) | 0x80);
    return vsprintf('%s%s-%s-%s-%s-%s%s%s', str_split(bin2hex($d), 4));
}

function money($pence)
{
    $p = (int)$pence;
    return ($p < 0 ? '-' : '') . '£' . number_format(abs($p) / 100, 2);
}

function log_error($msg)
{
    $dir = DATA_DIR . '/logs';
    if (!is_dir($dir)) @mkdir($dir, 0775, true);
    @file_put_contents($dir . '/error.log', '[' . gmdate('c') . '] ' . $msg . "\n", FILE_APPEND | LOCK_EX);
}

function client_ip()
{
    return $_SERVER['REMOTE_ADDR'] ?? '0.0.0.0';
}

/** Absolute base URL of the app (no trailing slash), e.g. https://taxi.example.co.uk */
function app_url()
{
    $u = rtrim((string)cfg('app_url', ''), '/');
    if ($u !== '') return $u;
    $https = (!empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off')
        || (($_SERVER['HTTP_X_FORWARDED_PROTO'] ?? '') === 'https');
    $host = $_SERVER['HTTP_HOST'] ?? 'localhost';
    $script = str_replace('\\', '/', (string)realpath($_SERVER['SCRIPT_FILENAME'] ?? ''));
    $root = str_replace('\\', '/', APP_ROOT);
    $rel = substr($script, strlen($root)); // e.g. /api/index.php
    $name = $_SERVER['SCRIPT_NAME'] ?? '';
    $base = ($rel && substr($name, -strlen($rel)) === $rel) ? substr($name, 0, -strlen($rel)) : '';
    return ($https ? 'https' : 'http') . '://' . $host . rtrim($base, '/');
}

/** London local dates (Y-m-d, inclusive) to a UTC [start, endExclusive) range. */
function local_range($from, $to)
{
    $tz = new DateTimeZone(cfg('timezone', 'Europe/London'));
    $re = '/^\d{4}-\d{2}-\d{2}$/';
    $f = preg_match($re, (string)$from) ? new DateTime($from . ' 00:00:00', $tz) : new DateTime('today', $tz);
    $t = preg_match($re, (string)$to) ? new DateTime($to . ' 00:00:00', $tz) : clone $f;
    $t->modify('+1 day');
    $utc = new DateTimeZone('UTC');
    $f->setTimezone($utc);
    $t->setTimezone($utc);
    return [$f->format('Y-m-d H:i:s'), $t->format('Y-m-d H:i:s')];
}

/* ---------------------------------------------------------------- Settings */

function settings_defaults()
{
    return [
        'company_name' => 'My Taxis',
        'company_address' => '',
        'company_phone' => '',
        'company_email' => '',
        'company_website' => '',
        'licence_type' => 'Hackney Carriage',
        'licensing_authority' => '',
        'vat_number' => '',
        'vat_rate' => '20',
        'receipt_prefix' => 'TX',
        'receipt_footer' => 'Thank you for travelling with us.',
        'bank_holiday_region' => 'england-and-wales',
        'extra_holidays' => '',
        'tariff_mode' => 'start', // 'start' = tariff at hire start applies; 'auto' = switches with time
        'allow_tariff_override' => '1',
        'booking_enabled' => '1',
        'booking_notice_text' => '',
        'auto_email_receipts' => '1',
        'mail_from' => '',
        'mail_from_name' => '',
        'mail_transport' => 'mail', // mail | smtp
        'smtp_host' => '',
        'smtp_port' => '587',
        'smtp_secure' => 'tls', // tls | ssl | none
        'smtp_user' => '',
        'smtp_pass' => '',
        'distance_unit' => 'mi', // mi | km
        'gps_max_accuracy' => '50',
        'default_lat' => '51.5074',
        'default_lng' => '-0.1278',
    ];
}

function settings_all()
{
    if (!isset($GLOBALS['__settings'])) {
        $s = settings_defaults();
        try {
            foreach (rows('SELECT k, v FROM settings') as $r) $s[$r['k']] = $r['v'];
        } catch (Throwable $e) {
            // table may not exist yet during install
        }
        $GLOBALS['__settings'] = $s;
    }
    return $GLOBALS['__settings'];
}

function setting($k, $default = null)
{
    $s = settings_all();
    return array_key_exists($k, $s) ? $s[$k] : $default;
}

function setting_set($k, $v)
{
    q('INSERT INTO settings (k, v) VALUES (?, ?) ON DUPLICATE KEY UPDATE v = VALUES(v)', [$k, (string)$v]);
    unset($GLOBALS['__settings']);
}

/* ------------------------------------------------------------ Rate limiting */

function rate_limit($key, $max, $window)
{
    $now = time();
    $k = substr($key, 0, 120);
    $r = row('SELECT window_start, hits FROM rate_limits WHERE k = ?', [$k]);
    if (!$r || $r['window_start'] + $window <= $now) {
        q('REPLACE INTO rate_limits (k, window_start, hits) VALUES (?, ?, 1)', [$k, $now]);
        if (mt_rand(1, 50) === 1) q('DELETE FROM rate_limits WHERE window_start < ?', [$now - 86400]);
        return;
    }
    if ($r['hits'] >= $max) fail('Too many requests. Please wait a moment and try again.', 429, 'rate_limited');
    q('UPDATE rate_limits SET hits = hits + 1 WHERE k = ?', [$k]);
}
