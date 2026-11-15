<?php
/**
 * Loaded by every PHP entry point. Defines constants, loads config and helpers.
 */

define('APP_ROOT', str_replace('\\', '/', dirname(__DIR__, 2)));
define('APP_VERSION', '1.0.0');
define('DATA_DIR', APP_ROOT . '/data');

require __DIR__ . '/core.php';

if (!is_file(APP_ROOT . '/config.php')) {
    if (PHP_SAPI === 'cli') {
        fwrite(STDERR, "config.php missing - run install.php first\n");
        exit(1);
    }
    json_error('The app has not been installed yet. Open install.php in your browser.', 503, 'not_installed');
}

$GLOBALS['CFG'] = require APP_ROOT . '/config.php';
date_default_timezone_set('UTC');
ini_set('display_errors', cfg('debug') ? '1' : '0');
error_reporting(E_ALL);

require __DIR__ . '/auth.php';
require __DIR__ . '/tariff.php';
require __DIR__ . '/geo.php';

set_exception_handler(function ($e) {
    if ($e instanceof ApiError) {
        json_error($e->getMessage(), $e->status, $e->errCode);
    }
    log_error(get_class($e) . ': ' . $e->getMessage() . ' @ ' . $e->getFile() . ':' . $e->getLine());
    json_error(cfg('debug') ? $e->getMessage() : 'Something went wrong on the server. Please try again.', 500, 'server_error');
});
