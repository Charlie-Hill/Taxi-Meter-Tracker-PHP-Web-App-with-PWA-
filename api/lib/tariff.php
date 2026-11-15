<?php
/**
 * UK tariff logic. Mirrors assets/js/tariff.js so quotes match the meter.
 *
 * A tariff charges an initial amount covering the first `initial_m` metres, then
 * `inc_pence` for each further `inc_m` metres OR `inc_s` seconds (whichever is
 * reached first - i.e. time is charged when travelling below the "change speed").
 */

function tariff_row(array $t)
{
    return [
        'id' => (int)$t['id'],
        'name' => $t['name'],
        'code' => $t['code'],
        'initial_pence' => (int)$t['initial_pence'],
        'initial_m' => (int)$t['initial_m'],
        'inc_pence' => (int)$t['inc_pence'],
        'inc_m' => (int)$t['inc_m'],
        'inc_s' => (int)$t['inc_s'],
        'min_fare_pence' => (int)$t['min_fare_pence'],
        'rules' => json_decode($t['rules'] ?: '[]', true) ?: [],
        'priority' => (int)$t['priority'],
        'is_default' => (bool)$t['is_default'],
        'active' => (bool)$t['active'],
        'sort' => (int)$t['sort'],
    ];
}

function tariffs_active()
{
    return array_map('tariff_row', rows('SELECT * FROM tariffs WHERE active = 1 ORDER BY sort, id'));
}

function easter_sunday($y)
{
    // Anonymous Gregorian algorithm
    $a = $y % 19; $b = intdiv($y, 100); $c = $y % 100;
    $d = intdiv($b, 4); $e = $b % 4; $f = intdiv($b + 8, 25);
    $g = intdiv($b - $f + 1, 3); $h = (19 * $a + $b - $d - $g + 15) % 30;
    $i = intdiv($c, 4); $k = $c % 4; $l = (32 + 2 * $e + 2 * $i - $h - $k) % 7;
    $m = intdiv($a + 11 * $h + 22 * $l, 451);
    $month = intdiv($h + $l - 7 * $m + 114, 31);
    $day = (($h + $l - 7 * $m + 114) % 31) + 1;
    return gmmktime(12, 0, 0, $month, $day, $y);
}

function _nth_weekday($y, $m, $dow, $n)
{
    // n >= 1: nth weekday; n = -1: last weekday of month
    if ($n > 0) {
        $t = gmmktime(12, 0, 0, $m, 1, $y);
        $shift = ($dow - (int)gmdate('w', $t) + 7) % 7;
        return $t + ($shift + 7 * ($n - 1)) * 86400;
    }
    $t = gmmktime(12, 0, 0, $m + 1, 0, $y);
    $shift = ((int)gmdate('w', $t) - $dow + 7) % 7;
    return $t - $shift * 86400;
}

/** Bank holidays for a year/region as a set of 'Y-m-d' => true. */
function uk_bank_holidays($y, $region = 'england-and-wales')
{
    static $cache = [];
    $key = $y . $region;
    if (isset($cache[$key])) return $cache[$key];
    $set = [];
    $add = function ($t) use (&$set) { $set[gmdate('Y-m-d', $t)] = true; };
    $addSub = function ($m, $d) use (&$set, $y) {
        $t = gmmktime(12, 0, 0, $m, $d, $y);
        while (in_array((int)gmdate('w', $t), [0, 6], true) || isset($set[gmdate('Y-m-d', $t)])) $t += 86400;
        $set[gmdate('Y-m-d', $t)] = true;
    };
    $easter = easter_sunday($y);
    $addSub(1, 1);
    if ($region === 'scotland') $addSub(1, 2);
    if ($region === 'northern-ireland') $addSub(3, 17);
    $add($easter - 2 * 86400);                       // Good Friday
    if ($region !== 'scotland') $add($easter + 86400); // Easter Monday
    $add(_nth_weekday($y, 5, 1, 1));                 // Early May
    $add(_nth_weekday($y, 5, 1, -1));                // Spring
    if ($region === 'northern-ireland') $addSub(7, 12);
    $add($region === 'scotland' ? _nth_weekday($y, 8, 1, 1) : _nth_weekday($y, 8, 1, -1)); // Summer
    if ($region === 'scotland') $addSub(11, 30);
    $addSub(12, 25);
    $addSub(12, 26);
    return $cache[$key] = $set;
}

function is_bank_holiday($ymd)
{
    $y = (int)substr($ymd, 0, 4);
    $set = uk_bank_holidays($y, setting('bank_holiday_region', 'england-and-wales'));
    if (isset($set[$ymd])) return true;
    foreach (preg_split('/[\s,]+/', (string)setting('extra_holidays', '')) as $d) {
        if ($d === $ymd) return true;
    }
    return false;
}

function _hm($s)
{
    if (!preg_match('/^(\d{1,2}):(\d{2})$/', (string)$s, $m)) return 0;
    return min(1440, (int)$m[1] * 60 + (int)$m[2]);
}

function _rule_day_matches(array $rule, DateTime $day)
{
    if (!empty($rule['holiday'])) return is_bank_holiday($day->format('Y-m-d'));
    if (!empty($rule['date'])) return $day->format('m-d') === $rule['date'];
    $days = isset($rule['days']) && is_array($rule['days']) ? array_map('intval', $rule['days']) : [];
    return in_array((int)$day->format('w'), $days, true);
}

function tariff_rule_matches(array $rule, DateTime $local)
{
    $from = _hm($rule['from'] ?? '00:00');
    $to = _hm($rule['to'] ?? '24:00');
    $t = (int)$local->format('G') * 60 + (int)$local->format('i');
    if ($from < $to) {
        return $t >= $from && $t < $to && _rule_day_matches($rule, $local);
    }
    if ($from === $to) return _rule_day_matches($rule, $local);
    // Wraps past midnight: belongs to the day it starts on.
    if ($t >= $from && _rule_day_matches($rule, $local)) return true;
    if ($t < $to) {
        $prev = clone $local;
        $prev->modify('-1 day');
        return _rule_day_matches($rule, $prev);
    }
    return false;
}

/** Choose the tariff in force at a given unix time. */
function pick_tariff(array $tariffs, $ts = null)
{
    if (!$tariffs) return null;
    $local = new DateTime('@' . ($ts ?: time()));
    $local->setTimezone(new DateTimeZone(cfg('timezone', 'Europe/London')));
    $sorted = $tariffs;
    usort($sorted, function ($a, $b) { return $b['priority'] <=> $a['priority']; });
    foreach ($sorted as $t) {
        foreach ($t['rules'] as $r) {
            if (is_array($r) && tariff_rule_matches($r, $local)) return $t;
        }
    }
    foreach ($tariffs as $t) if ($t['is_default']) return $t;
    return $tariffs[0];
}

/** Fare in pence for a distance (m) and time (s) assuming steady travel. */
function estimate_fare(array $t, $distM, $durS)
{
    $incM = max(1, (int)$t['inc_m']);
    $cross = $t['inc_s'] > 0 ? $incM / $t['inc_s'] : 0; // m/s change speed
    // Distance dominates; assume ~15% of the journey time is spent below the
    // change speed (junctions, queues) where waiting time is charged instead.
    $adv = (float)$distM + $cross * (float)$durS * 0.15;
    $fare = (int)$t['initial_pence'];
    $over = $adv - (int)$t['initial_m'];
    if ($over > 0) $fare += (int)ceil($over / $incM) * (int)$t['inc_pence'];
    return max($fare, (int)$t['min_fare_pence']);
}
