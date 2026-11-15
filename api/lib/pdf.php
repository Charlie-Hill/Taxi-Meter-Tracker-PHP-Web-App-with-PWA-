<?php
/**
 * Minimal, dependency-free PDF writer (PDF 1.4).
 * Units are millimetres from the top-left corner. Uses the standard Helvetica
 * fonts with WinAnsi encoding (so £, €, – etc. render without embedding fonts).
 */
class Pdf
{
    private $k;
    private $pages = [];
    private $cur = -1;
    private $bold = false;
    private $size = 10;
    private $fill = '0 0 0';
    private $stroke = '0 0 0';
    private $text = '0 0 0';
    public $title = 'Document';
    public $author = '';

    // Helvetica / Helvetica-Bold advance widths for chars 32..126 (1/1000 em)
    private static $W = [
        278,278,355,556,556,889,667,191,333,333,389,584,278,333,278,278,556,556,556,556,556,556,556,556,556,556,
        278,278,584,584,584,556,1015,667,667,722,722,667,611,778,722,278,500,667,556,833,722,778,667,778,722,667,
        611,722,667,944,667,667,611,278,278,278,469,556,333,556,556,500,556,556,278,556,556,222,222,500,222,833,
        556,556,556,556,333,500,278,556,500,722,500,500,500,334,260,334,584,
    ];
    private static $WB = [
        278,333,474,556,556,889,722,238,333,333,389,584,278,333,278,278,556,556,556,556,556,556,556,556,556,556,
        333,333,584,584,584,611,975,722,722,722,722,667,611,778,722,278,556,722,611,833,722,778,667,778,722,667,
        611,722,667,944,667,667,611,333,278,333,584,556,333,556,611,556,611,556,333,611,611,278,278,556,278,889,
        611,611,611,611,389,556,333,611,556,778,556,556,500,389,280,389,584,
    ];
    private static $WX = [0x80 => 556, 0x95 => 350, 0x96 => 556, 0x97 => 1000, 0xA0 => 278, 0xA3 => 556, 0xB7 => 278, 0xA9 => 737, 0xB0 => 400];

    public function __construct()
    {
        $this->k = 72 / 25.4;
    }

    public function addPage($wMm = 148, $hMm = 210)
    {
        $this->pages[] = ['w' => $wMm, 'h' => $hMm, 'c' => ''];
        $this->cur = count($this->pages) - 1;
        return $this;
    }

    public function pageHeight()
    {
        return $this->pages[$this->cur]['h'];
    }

    public function pageWidth()
    {
        return $this->pages[$this->cur]['w'];
    }

    private function out($s)
    {
        $this->pages[$this->cur]['c'] .= $s . "\n";
    }

    private function x($mm) { return sprintf('%.2F', $mm * $this->k); }
    private function y($mm) { return sprintf('%.2F', ($this->pages[$this->cur]['h'] - $mm) * $this->k); }

    private static function rgb($r, $g = null, $b = null)
    {
        if (is_string($r) && $r[0] === '#') {
            $h = ltrim($r, '#');
            $r = hexdec(substr($h, 0, 2)); $g = hexdec(substr($h, 2, 2)); $b = hexdec(substr($h, 4, 2));
        }
        return sprintf('%.3F %.3F %.3F', $r / 255, $g / 255, $b / 255);
    }

    public function font($size, $bold = false)
    {
        $this->size = $size;
        $this->bold = $bold;
        return $this;
    }

    public function textColor($r, $g = null, $b = null) { $this->text = self::rgb($r, $g, $b); return $this; }
    public function fillColor($r, $g = null, $b = null) { $this->fill = self::rgb($r, $g, $b); return $this; }
    public function strokeColor($r, $g = null, $b = null) { $this->stroke = self::rgb($r, $g, $b); return $this; }

    public static function encode($s)
    {
        $s = (string)$s;
        $out = function_exists('iconv') ? @iconv('UTF-8', 'windows-1252//TRANSLIT', $s) : false;
        if ($out === false && function_exists('mb_convert_encoding')) $out = mb_convert_encoding($s, 'Windows-1252', 'UTF-8');
        return $out === false ? preg_replace('/[^\x20-\x7e]/', '?', $s) : $out;
    }

    public function width($s, $size = null, $bold = null)
    {
        $size = $size ?: $this->size;
        $bold = $bold === null ? $this->bold : $bold;
        $tbl = $bold ? self::$WB : self::$W;
        $s = self::encode($s);
        $w = 0;
        for ($i = 0, $n = strlen($s); $i < $n; $i++) {
            $c = ord($s[$i]);
            if ($c >= 32 && $c <= 126) $w += $tbl[$c - 32];
            else $w += self::$WX[$c] ?? 556;
        }
        return $w * $size / 1000 / $this->k;
    }

    /** Text at baseline ($x,$y). Align L, R or C relative to $x. */
    public function text($x, $y, $s, $align = 'L')
    {
        $s = (string)$s;
        if ($s === '') return $this;
        if ($align === 'R') $x -= $this->width($s);
        elseif ($align === 'C') $x -= $this->width($s) / 2;
        $enc = str_replace(['\\', '(', ')', "\r", "\n"], ['\\\\', '\\(', '\\)', '', ' '], self::encode($s));
        $this->out(sprintf('BT %s rg /%s %.2F Tf %s %s Td (%s) Tj ET',
            $this->text, $this->bold ? 'F2' : 'F1', $this->size, $this->x($x), $this->y($y), $enc));
        return $this;
    }

    /** Split text into lines that fit $maxW mm. */
    public function wrap($s, $maxW)
    {
        $lines = [];
        foreach (preg_split('/\r?\n/', (string)$s) as $para) {
            $words = preg_split('/\s+/', trim($para));
            $line = '';
            foreach ($words as $w) {
                $try = $line === '' ? $w : $line . ' ' . $w;
                if ($this->width($try) <= $maxW || $line === '') {
                    $line = $try;
                } else {
                    $lines[] = $line;
                    $line = $w;
                }
            }
            $lines[] = $line;
        }
        return $lines;
    }

    public function line($x1, $y1, $x2, $y2, $w = 0.2)
    {
        $this->out(sprintf('%s RG %.2F w %s %s m %s %s l S', $this->stroke, $w * $this->k,
            $this->x($x1), $this->y($y1), $this->x($x2), $this->y($y2)));
        return $this;
    }

    public function dash($on = 1, $off = 1)
    {
        $this->out($on ? sprintf('[%.2F %.2F] 0 d', $on * $this->k, $off * $this->k) : '[] 0 d');
        return $this;
    }

    /** Rectangle; $style F (fill), S (stroke), B (both). Optional corner radius. */
    public function rect($x, $y, $w, $h, $style = 'F', $r = 0, $lw = 0.2)
    {
        $op = $style === 'S' ? 'S' : ($style === 'B' ? 'B' : 'f');
        $pre = sprintf('%s rg %s RG %.2F w ', $this->fill, $this->stroke, $lw * $this->k);
        if ($r <= 0) {
            $this->out($pre . sprintf('%s %s %.2F %.2F re %s', $this->x($x), $this->y($y + $h), $w * $this->k, $h * $this->k, $op));
            return $this;
        }
        $c = 0.5523 * $r;
        $p = [];
        $p[] = sprintf('%s %s m', $this->x($x + $r), $this->y($y));
        $p[] = sprintf('%s %s l', $this->x($x + $w - $r), $this->y($y));
        $p[] = sprintf('%s %s %s %s %s %s c', $this->x($x + $w - $r + $c), $this->y($y), $this->x($x + $w), $this->y($y + $r - $c), $this->x($x + $w), $this->y($y + $r));
        $p[] = sprintf('%s %s l', $this->x($x + $w), $this->y($y + $h - $r));
        $p[] = sprintf('%s %s %s %s %s %s c', $this->x($x + $w), $this->y($y + $h - $r + $c), $this->x($x + $w - $r + $c), $this->y($y + $h), $this->x($x + $w - $r), $this->y($y + $h));
        $p[] = sprintf('%s %s l', $this->x($x + $r), $this->y($y + $h));
        $p[] = sprintf('%s %s %s %s %s %s c', $this->x($x + $r - $c), $this->y($y + $h), $this->x($x), $this->y($y + $h - $r + $c), $this->x($x), $this->y($y + $h - $r));
        $p[] = sprintf('%s %s l', $this->x($x), $this->y($y + $r));
        $p[] = sprintf('%s %s %s %s %s %s c', $this->x($x), $this->y($y + $r - $c), $this->x($x + $r - $c), $this->y($y), $this->x($x + $r), $this->y($y));
        $this->out($pre . implode(' ', $p) . ' h ' . $op);
        return $this;
    }

    public function circle($cx, $cy, $r, $style = 'F', $lw = 0.3)
    {
        $c = 0.5523 * $r;
        $op = $style === 'S' ? 'S' : ($style === 'B' ? 'B' : 'f');
        $s = sprintf('%s rg %s RG %.2F w ', $this->fill, $this->stroke, $lw * $this->k);
        $s .= sprintf('%s %s m ', $this->x($cx + $r), $this->y($cy));
        $s .= sprintf('%s %s %s %s %s %s c ', $this->x($cx + $r), $this->y($cy + $c), $this->x($cx + $c), $this->y($cy + $r), $this->x($cx), $this->y($cy + $r));
        $s .= sprintf('%s %s %s %s %s %s c ', $this->x($cx - $c), $this->y($cy + $r), $this->x($cx - $r), $this->y($cy + $c), $this->x($cx - $r), $this->y($cy));
        $s .= sprintf('%s %s %s %s %s %s c ', $this->x($cx - $r), $this->y($cy - $c), $this->x($cx - $c), $this->y($cy - $r), $this->x($cx), $this->y($cy - $r));
        $s .= sprintf('%s %s %s %s %s %s c ', $this->x($cx + $c), $this->y($cy - $r), $this->x($cx + $r), $this->y($cy - $c), $this->x($cx + $r), $this->y($cy));
        $this->out($s . 'h ' . $op);
        return $this;
    }

    /** Open polyline through [[x,y],...] in mm. */
    public function polyline(array $pts, $w = 0.6)
    {
        if (count($pts) < 2) return $this;
        $s = sprintf('%s RG %.2F w 1 J 1 j ', $this->stroke, $w * $this->k);
        foreach ($pts as $i => $p) {
            $s .= sprintf('%s %s %s ', $this->x($p[0]), $this->y($p[1]), $i ? 'l' : 'm');
        }
        $this->out($s . 'S 0 J 0 j');
        return $this;
    }

    public function output()
    {
        $objs = [];
        $n = count($this->pages);
        $first = 6;
        $kids = [];
        for ($i = 0; $i < $n; $i++) $kids[] = ($first + $i * 2) . ' 0 R';
        $objs[1] = '<< /Type /Catalog /Pages 2 0 R >>';
        $objs[2] = '<< /Type /Pages /Kids [' . implode(' ', $kids) . '] /Count ' . $n . ' >>';
        $objs[3] = '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>';
        $objs[4] = '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>';
        $objs[5] = '<< /Title ' . self::pdfString($this->title) . ' /Author ' . self::pdfString($this->author) .
            ' /Producer (TaxiMeter PWA) /CreationDate (D:' . gmdate('YmdHis') . 'Z) >>';
        foreach ($this->pages as $i => $p) {
            $pid = $first + $i * 2;
            $objs[$pid] = sprintf('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 %.2F %.2F] /Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> /Contents %d 0 R >>',
                $p['w'] * $this->k, $p['h'] * $this->k, $pid + 1);
            $data = $p['c'];
            if (function_exists('gzcompress')) {
                $data = gzcompress($data, 6);
                $objs[$pid + 1] = '<< /Length ' . strlen($data) . ' /Filter /FlateDecode >>' . "\nstream\n" . $data . "\nendstream";
            } else {
                $objs[$pid + 1] = '<< /Length ' . strlen($data) . " >>\nstream\n" . $data . "\nendstream";
            }
        }
        ksort($objs);
        $buf = "%PDF-1.4\n%\xE2\xE3\xCF\xD3\n";
        $offsets = [];
        foreach ($objs as $num => $body) {
            $offsets[$num] = strlen($buf);
            $buf .= $num . " 0 obj\n" . $body . "\nendobj\n";
        }
        $xref = strlen($buf);
        $max = max(array_keys($objs));
        $buf .= "xref\n0 " . ($max + 1) . "\n0000000000 65535 f \n";
        for ($i = 1; $i <= $max; $i++) $buf .= sprintf("%010d 00000 n \n", $offsets[$i] ?? 0);
        $buf .= "trailer\n<< /Size " . ($max + 1) . " /Root 1 0 R /Info 5 0 R >>\nstartxref\n" . $xref . "\n%%EOF";
        return $buf;
    }

    private static function pdfString($s)
    {
        return '(' . str_replace(['\\', '(', ')'], ['\\\\', '\\(', '\\)'], self::encode($s)) . ')';
    }
}
