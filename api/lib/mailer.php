<?php
/**
 * Email sending: SMTP (with STARTTLS / SSL and AUTH LOGIN) or PHP mail().
 * Configured from the admin settings screen.
 */

function mail_configured()
{
    $from = setting('mail_from') ?: setting('company_email');
    if (!$from) return false;
    if (setting('mail_transport') === 'smtp') return (bool)setting('smtp_host');
    return true;
}

/**
 * @param array $attachments [['name' => 'receipt.pdf', 'type' => 'application/pdf', 'data' => '...']]
 */
function send_mail($to, $subject, $html, $text, array $attachments = [])
{
    $from = setting('mail_from') ?: setting('company_email');
    $fromName = setting('mail_from_name') ?: setting('company_name');
    if (!$from) throw new ApiError('Email is not set up yet. Add a "from" address in Settings → Email.', 422, 'mail_not_configured');
    if (!filter_var($to, FILTER_VALIDATE_EMAIL)) throw new ApiError('Invalid recipient email address', 422);

    $host = parse_url(app_url(), PHP_URL_HOST) ?: 'localhost';
    $boundary = 'b1_' . token(12);
    $alt = 'b2_' . token(12);
    $enc = function ($s) { return '=?UTF-8?B?' . base64_encode($s) . '?='; };

    $headers = [
        'Date: ' . date('r'),
        'From: ' . $enc($fromName) . ' <' . $from . '>',
        'Reply-To: ' . (setting('company_email') ?: $from),
        'Message-ID: <' . token(16) . '@' . $host . '>',
        'MIME-Version: 1.0',
        'Content-Type: multipart/mixed; boundary="' . $boundary . '"',
        'X-Mailer: TaxiMeterPWA',
    ];

    $body = "--$boundary\r\nContent-Type: multipart/alternative; boundary=\"$alt\"\r\n\r\n";
    $body .= "--$alt\r\nContent-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n" .
        chunk_split(base64_encode($text)) . "\r\n";
    $body .= "--$alt\r\nContent-Type: text/html; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n" .
        chunk_split(base64_encode($html)) . "\r\n";
    $body .= "--$alt--\r\n";
    foreach ($attachments as $a) {
        $name = preg_replace('/[^A-Za-z0-9._-]/', '_', $a['name']);
        $body .= "--$boundary\r\nContent-Type: {$a['type']}; name=\"$name\"\r\nContent-Transfer-Encoding: base64\r\n" .
            "Content-Disposition: attachment; filename=\"$name\"\r\n\r\n" . chunk_split(base64_encode($a['data'])) . "\r\n";
    }
    $body .= "--$boundary--\r\n";

    if (setting('mail_transport') === 'smtp') {
        smtp_send($from, $to, array_merge($headers, ['To: ' . $to, 'Subject: ' . $enc($subject)]), $body);
        return true;
    }
    $ok = @mail($to, $enc($subject), $body, implode("\r\n", $headers), '-f' . $from);
    if (!$ok) throw new ApiError('The server could not send the email. Configure SMTP in Settings → Email.', 502, 'mail_failed');
    return true;
}

function smtp_send($from, $to, array $headers, $body)
{
    $host = setting('smtp_host');
    $port = (int)setting('smtp_port', 587);
    $secure = setting('smtp_secure', 'tls');
    $remote = ($secure === 'ssl' ? 'ssl://' : 'tcp://') . $host . ':' . $port;
    $ctx = stream_context_create(['ssl' => ['verify_peer' => true, 'verify_peer_name' => true, 'SNI_enabled' => true, 'peer_name' => $host]]);
    $fp = @stream_socket_client($remote, $errno, $errstr, 15, STREAM_CLIENT_CONNECT, $ctx);
    if (!$fp) throw new ApiError("Could not connect to SMTP server ($errstr)", 502, 'mail_failed');
    stream_set_timeout($fp, 20);

    $read = function () use ($fp) {
        $data = '';
        while (($line = fgets($fp, 1024)) !== false) {
            $data .= $line;
            if (strlen($line) < 4 || $line[3] === ' ') break;
        }
        return $data;
    };
    $cmd = function ($c, $expect) use ($fp, $read) {
        if ($c !== null) fwrite($fp, $c . "\r\n");
        $res = $read();
        $code = (int)substr($res, 0, 3);
        if (!in_array($code, (array)$expect, true)) {
            fclose($fp);
            $safe = preg_replace('/^AUTH.*|^[A-Za-z0-9+\/=]{8,}$/', '[hidden]', (string)$c);
            throw new ApiError('SMTP error after "' . $safe . '": ' . trim($res), 502, 'mail_failed');
        }
        return $res;
    };
    $ehloHost = parse_url(app_url(), PHP_URL_HOST) ?: 'localhost';
    $cmd(null, 220);
    $cmd('EHLO ' . $ehloHost, 250);
    if ($secure === 'tls') {
        $cmd('STARTTLS', 220);
        $method = STREAM_CRYPTO_METHOD_TLS_CLIENT;
        if (defined('STREAM_CRYPTO_METHOD_TLSv1_2_CLIENT')) $method |= STREAM_CRYPTO_METHOD_TLSv1_2_CLIENT;
        if (defined('STREAM_CRYPTO_METHOD_TLSv1_3_CLIENT')) $method |= STREAM_CRYPTO_METHOD_TLSv1_3_CLIENT;
        if (!stream_socket_enable_crypto($fp, true, $method)) throw new ApiError('SMTP TLS negotiation failed', 502, 'mail_failed');
        $cmd('EHLO ' . $ehloHost, 250);
    }
    if (setting('smtp_user') !== '') {
        $cmd('AUTH LOGIN', 334);
        $cmd(base64_encode(setting('smtp_user')), 334);
        $cmd(base64_encode(setting('smtp_pass')), 235);
    }
    $cmd('MAIL FROM:<' . $from . '>', 250);
    $cmd('RCPT TO:<' . $to . '>', [250, 251]);
    $cmd('DATA', 354);
    $msg = implode("\r\n", $headers) . "\r\n\r\n" . $body;
    $msg = preg_replace('/^\./m', '..', str_replace(["\r\n", "\n"], ["\n", "\r\n"], $msg));
    $cmd($msg . "\r\n.", 250);
    @fwrite($fp, "QUIT\r\n");
    fclose($fp);
}

function receipt_email_html(array $t)
{
    $e = function ($s) { return htmlspecialchars((string)$s, ENT_QUOTES, 'UTF-8'); };
    $company = $e(setting('company_name'));
    $url = $e(receipt_url($t));
    $rows = '';
    foreach ([
        ['Receipt no.', receipt_number($t)],
        ['Date', local_time($t['started_at'], 'd M Y, H:i')],
        ['From', $t['start_address']],
        ['To', $t['end_address']],
        ['Distance', fmt_distance((int)$t['distance_m'])],
        ['Payment', payment_label($t['payment_method'])],
    ] as $r) {
        $rows .= '<tr><td style="padding:6px 0;color:#6b6b6b;width:110px">' . $e($r[0]) . '</td><td style="padding:6px 0;color:#111">' . $e($r[1]) . '</td></tr>';
    }
    return '<!doctype html><html><body style="margin:0;background:#f4f4f4;font-family:-apple-system,Segoe UI,Helvetica,Arial,sans-serif">' .
        '<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td align="center" style="padding:24px 12px">' .
        '<table role="presentation" width="100%" style="max-width:520px;background:#fff;border-radius:12px;overflow:hidden" cellpadding="0" cellspacing="0">' .
        '<tr><td style="background:#111;padding:20px 24px;color:#FFC400;font-size:20px;font-weight:700">' . $company . '</td></tr>' .
        '<tr><td style="padding:24px"><div style="color:#6b6b6b;font-size:13px">Total</div>' .
        '<div style="font-size:34px;font-weight:700;color:#111;margin:4px 0 16px">' . $e(money($t['total_pence'])) . '</div>' .
        '<table role="presentation" width="100%" style="font-size:14px;border-top:1px solid #eee">' . $rows . '</table>' .
        '<p style="margin:20px 0 0"><a href="' . $url . '" style="display:inline-block;background:#FFC400;color:#111;text-decoration:none;font-weight:700;padding:12px 18px;border-radius:8px">View receipt (PDF)</a></p>' .
        '<p style="color:#6b6b6b;font-size:12px;margin-top:20px">Your PDF receipt is attached. ' . $e(setting('receipt_footer')) . '</p>' .
        '</td></tr></table></td></tr></table></body></html>';
}

function email_receipt(array $trip, $to)
{
    require_once __DIR__ . '/receipt.php';
    $pdf = receipt_pdf($trip);
    $num = receipt_number($trip);
    $text = setting('company_name') . " - receipt $num\n\nTotal: " . money($trip['total_pence']) .
        "\nDate: " . local_time($trip['started_at'], 'd M Y, H:i') .
        "\nFrom: " . $trip['start_address'] . "\nTo: " . $trip['end_address'] .
        "\n\nView online: " . receipt_url($trip) . "\n\n" . setting('receipt_footer');
    send_mail($to, 'Your receipt ' . $num . ' from ' . setting('company_name'), receipt_email_html($trip), $text,
        [['name' => 'receipt-' . $num . '.pdf', 'type' => 'application/pdf', 'data' => $pdf]]);
    q('UPDATE trips SET receipt_emailed_at = ?, passenger_email = COALESCE(passenger_email, ?) WHERE id = ?', [now(), $to, $trip['id']]);
}
