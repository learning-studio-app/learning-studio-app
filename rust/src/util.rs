//! Small helpers shared by the port: JS-compatible numbers and time, hashing, JSON access.

use serde_json::{Map, Value};
use sha2::{Digest, Sha256};

/// `Math.round(x * 10000) / 10000`, which differs from `f64::round` for negative halves.
pub fn round4(x: f64) -> f64 {
    (x * 10000.0 + 0.5).floor() / 10000.0
}

/// A JSON number written the way JavaScript writes it (`1`, not `1.0`).
pub fn num(x: f64) -> Value {
    if !x.is_finite() {
        return Value::Null;
    }
    if x.fract() == 0.0 && x.abs() < 9.0e15 {
        Value::from(x as i64)
    } else {
        Value::from(x)
    }
}

pub fn opt_num(x: Option<f64>) -> Value {
    x.map_or(Value::Null, num)
}

pub fn sha256_hex(data: &[u8]) -> String {
    Sha256::digest(data)
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}

/// The first `n` hex digits of the SHA-256, as the plugin's `sha` helpers.
pub fn sha(s: &str, n: usize) -> String {
    let mut out = sha256_hex(s.as_bytes());
    out.truncate(n);
    out
}

pub fn base36(mut n: u64) -> String {
    const DIGITS: &[u8] = b"0123456789abcdefghijklmnopqrstuvwxyz";
    let mut out = Vec::new();
    loop {
        out.push(DIGITS[(n % 36) as usize]);
        n /= 36;
        if n == 0 {
            break;
        }
    }
    out.iter().rev().map(|&b| b as char).collect()
}

/// `now.toString(36).padStart(8, '0').slice(-12)`.
pub fn time36(ms: i64) -> String {
    let s = format!("{:0>8}", base36(ms.max(0) as u64));
    s[s.len().saturating_sub(12)..].to_string()
}

pub fn random_bytes<const N: usize>() -> [u8; N] {
    let mut out = [0u8; N];
    // Only used for temp names and local ids; a failing OS source leaves zeros.
    let _ = getrandom::fill(&mut out);
    out
}

pub fn uuid_v4() -> String {
    let mut b = random_bytes::<16>();
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    let h: String = b.iter().map(|b| format!("{b:02x}")).collect();
    format!(
        "{}-{}-{}-{}-{}",
        &h[0..8],
        &h[8..12],
        &h[12..16],
        &h[16..20],
        &h[20..]
    )
}

pub fn is_uuid(s: &str) -> bool {
    s.len() == 36
        && s.bytes().enumerate().all(|(i, b)| match i {
            8 | 13 | 18 | 23 => b == b'-',
            _ => b.is_ascii_hexdigit(),
        })
}

// ---------------------------------------------------------------- time

const MS_PER_DAY: i64 = 86_400_000;

// Howard Hinnant's civil-calendar algorithms.
fn days_from_civil(y: i64, m: i64, d: i64) -> i64 {
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let mp = (m + 9) % 12;
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + doe - 719_468
}

fn civil_from_days(z: i64) -> (i64, i64, i64) {
    let z = z + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    (
        if m <= 2 {
            yoe + era * 400 + 1
        } else {
            yoe + era * 400
        },
        m,
        d,
    )
}

/// `new Date(ms).toISOString()`.
pub fn iso(ms: i64) -> String {
    let (y, m, d) = civil_from_days(ms.div_euclid(MS_PER_DAY));
    let t = ms.rem_euclid(MS_PER_DAY);
    format!(
        "{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}.{:03}Z",
        t / 3_600_000,
        t / 60_000 % 60,
        t / 1000 % 60,
        t % 1000
    )
}

/// Parses `YYYY-MM-DD[THH:MM[:SS[.fff]]][Z|±HH:MM]`; a missing zone means UTC.
pub fn parse_iso(s: &str) -> Option<i64> {
    let b = s.as_bytes();
    let int = |from: usize, len: usize| -> Option<i64> {
        let part = b.get(from..from + len)?;
        part.iter().try_fold(0i64, |n, c| {
            c.is_ascii_digit().then(|| n * 10 + i64::from(c - b'0'))
        })
    };
    let sep = |at: usize, c: u8| (b.get(at) == Some(&c)).then_some(());
    let (y, mo, d) = (int(0, 4)?, int(5, 2)?, int(8, 2)?);
    sep(4, b'-')?;
    sep(7, b'-')?;
    if !(1..=12).contains(&mo) || !(1..=31).contains(&d) {
        return None;
    }
    let mut ms = days_from_civil(y, mo, d) * MS_PER_DAY;
    let mut at = 10;
    if b.get(at) == Some(&b'T') {
        sep(13, b':')?;
        ms += int(11, 2)? * 3_600_000 + int(14, 2)? * 60_000;
        at = 16;
        if b.get(at) == Some(&b':') {
            ms += int(17, 2)? * 1000;
            at = 19;
            if b.get(at) == Some(&b'.') {
                at += 1;
                let mut scale = 100;
                while let Some(c) = b.get(at).filter(|c| c.is_ascii_digit()) {
                    ms += i64::from(c - b'0') * scale;
                    scale /= 10;
                    at += 1;
                }
            }
        }
    }
    match b.get(at) {
        None => Some(ms),
        Some(b'Z') if b.len() == at + 1 => Some(ms),
        Some(&sign @ (b'+' | b'-')) if b.len() == at + 6 => {
            let off = int(at + 1, 2)? * 3_600_000 + int(at + 4, 2)? * 60_000;
            Some(if sign == b'+' { ms - off } else { ms + off })
        }
        _ => None,
    }
}

// ---------------------------------------------------------------- JSON access

pub fn s<'a>(v: &'a Value, key: &str) -> Option<&'a str> {
    v.get(key).and_then(Value::as_str)
}

pub fn string(v: &Value, key: &str) -> String {
    s(v, key).unwrap_or_default().to_string()
}

pub fn f(v: &Value, key: &str) -> Option<f64> {
    v.get(key).and_then(Value::as_f64).filter(|x| x.is_finite())
}

pub fn int(v: &Value, key: &str) -> i64 {
    f(v, key).map_or(0, |x| x as i64)
}

pub fn flag(v: &Value, key: &str) -> bool {
    v.get(key).and_then(Value::as_bool).unwrap_or(false)
}

pub fn list<'a>(v: &'a Value, key: &str) -> &'a [Value] {
    v.get(key)
        .and_then(Value::as_array)
        .map_or(&[], Vec::as_slice)
}

pub fn strs(v: &Value, key: &str) -> Vec<String> {
    list(v, key)
        .iter()
        .filter_map(|x| x.as_str().map(str::to_string))
        .collect()
}

pub fn entries<'a>(v: &'a Value, key: &str) -> impl Iterator<Item = (&'a String, &'a Value)> {
    v.get(key).and_then(Value::as_object).into_iter().flatten()
}

/// `v` as an object, replacing anything else. Keeps mutation of learner data panic-free.
pub fn obj(v: &mut Value) -> &mut Map<String, Value> {
    if !v.is_object() {
        *v = Value::Object(Map::new());
    }
    match v {
        Value::Object(m) => m,
        _ => unreachable!("just made an object"),
    }
}

pub fn arr(v: &mut Value) -> &mut Vec<Value> {
    if !v.is_array() {
        *v = Value::Array(Vec::new());
    }
    match v {
        Value::Array(a) => a,
        _ => unreachable!("just made an array"),
    }
}

/// The member `key` of `v`, inserted as null when absent.
pub fn at<'a>(v: &'a mut Value, key: &str) -> &'a mut Value {
    obj(v).entry(key).or_insert(Value::Null)
}

pub fn set(v: &mut Value, key: &str, value: impl Into<Value>) {
    obj(v).insert(key.to_string(), value.into());
}

pub fn push_str_unique(v: &mut Value, item: &str) -> bool {
    let a = arr(v);
    if a.iter().any(|x| x.as_str() == Some(item)) {
        return false;
    }
    a.push(Value::from(item));
    true
}

/// `JSON.stringify(v, null, 1)` followed by a newline.
pub fn pretty(v: &Value) -> Vec<u8> {
    use serde_json::ser::{PrettyFormatter, Serializer};
    let mut out = Vec::new();
    let mut ser = Serializer::with_formatter(&mut out, PrettyFormatter::with_indent(b" "));
    // Serialising a `Value` into memory cannot fail.
    let _ = serde::Serialize::serialize(v, &mut ser);
    out.push(b'\n');
    out
}
