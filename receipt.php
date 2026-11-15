<?php
/**
 * Public receipt link:  receipt.php?t=<token>   (add &dl=1 to download)
 * The token is an unguessable 128-bit value created when the trip is completed.
 */
require __DIR__ . '/api/lib/bootstrap.php';
require __DIR__ . '/api/lib/receipt.php';

$t = isset($_GET['t']) ? (string)$_GET['t'] : '';
if (!preg_match('/^[a-f0-9]{32}$/', $t)) {
    http_response_code(404);
    exit('Receipt not found');
}
try {
    rate_limit('receipt:' . client_ip(), 60, 600);
} catch (ApiError $e) {
    http_response_code(429);
    exit('Too many requests');
}
$id = val("SELECT id FROM trips WHERE receipt_token = ? AND status = 'completed'", [$t]);
if (!$id) {
    http_response_code(404);
    exit('Receipt not found');
}
$trip = trip_full($id);
$pdf = receipt_pdf($trip);
$name = 'receipt-' . receipt_number($trip) . '.pdf';
header('Content-Type: application/pdf');
header('Content-Disposition: ' . (!empty($_GET['dl']) ? 'attachment' : 'inline') . '; filename="' . $name . '"');
header('Content-Length: ' . strlen($pdf));
header('Cache-Control: private, max-age=300');
header('X-Robots-Tag: noindex');
echo $pdf;
