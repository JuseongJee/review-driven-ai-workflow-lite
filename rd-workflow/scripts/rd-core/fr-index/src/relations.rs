//! 관계 판정(spec D6). 입출력 없이 파싱된 상세만 받습니다.
//! 계산 순서는 이관 전과 같습니다: 시리즈 → 선행 → 순환 → 판정.

use crate::items::{class_of, valid_stem, Class, Item, Parsed, B};
use std::collections::HashMap;

pub struct Rel {
    pub items: Vec<Item>,
    pub bad_names: Vec<B>,
    /// 활성(비표준 포함) FR, 상세 순서.
    pub active: Vec<usize>,
    pub verdict: Vec<B>,
    pub badfmt: Vec<bool>,
    /// 시리즈 name·N·M (형식이 맞을 때만).
    pub series: Vec<Option<(B, B, B)>>,
    pub badref: Vec<Option<&'static str>>,
    pub badst: Vec<bool>,
}

/// 앞의 0 을 뗀 십진 문자열. 값이 0 이면 빈 문자열.
fn norm(s: &[u8]) -> &[u8] {
    let mut a = 0;
    while a < s.len() && s[a] == b'0' {
        a += 1;
    }
    &s[a..]
}

/// 십진 문자열의 정수 비교(자릿수 제한 없음).
fn num_lt(a: &[u8], b: &[u8]) -> bool {
    let (a, b) = (norm(a), norm(b));
    (a.len(), a) < (b.len(), b)
}

fn split_csv(s: &[u8]) -> Vec<&[u8]> {
    if s == b"-" {
        return Vec::new();
    }
    s.split(|c| *c == b',').filter(|t| !t.is_empty() && *t != b"-").collect()
}

fn parse_series(raw: &[u8]) -> Option<(B, B, B)> {
    let h = raw.iter().position(|c| *c == b'#')?;
    let name = &raw[..h];
    let rest = &raw[h + 1..];
    let sl = rest.iter().position(|c| *c == b'/')?;
    let n = &rest[..sl];
    let m = &rest[sl + 1..];
    let name_ok = !name.is_empty() && name.iter().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'-');
    let digits = |s: &[u8]| !s.is_empty() && s.iter().all(|c| c.is_ascii_digit());
    if !name_ok || !digits(n) || !digits(m) {
        return None;
    }
    if norm(n).is_empty() || norm(m).is_empty() {
        return None;
    }
    Some((name.to_vec(), n.to_vec(), m.to_vec()))
}

pub fn compute(parsed: Parsed) -> Rel {
    let Parsed { all: items, bad_names } = parsed;
    let cnt = items.len();
    let by_stem: HashMap<B, usize> = items.iter().enumerate().map(|(i, it)| (it.stem.clone(), i)).collect();

    // 활성·비표준
    let mut active = Vec::new();
    let mut badst = vec![false; cnt];
    for (i, it) in items.iter().enumerate() {
        match class_of(&it.st) {
            Class::Inactive => {}
            Class::Active => active.push(i),
            Class::Nonstandard => {
                active.push(i);
                badst[i] = true;
            }
        }
    }

    // 시리즈 구성
    let mut badfmt = vec![false; cnt];
    let mut series: Vec<Option<(B, B, B)>> = vec![None; cnt];
    let mut names: Vec<B> = Vec::new();
    let mut members: HashMap<B, Vec<usize>> = HashMap::new();
    for (i, it) in items.iter().enumerate() {
        if it.ser == b"-" {
            continue;
        }
        match parse_series(&it.ser) {
            None => badfmt[i] = true,
            Some((name, n, m)) => {
                if !members.contains_key(&name) {
                    names.push(name.clone());
                }
                members.entry(name.clone()).or_default().push(i);
                series[i] = Some((name, n, m));
            }
        }
    }
    let mut sbad: HashMap<B, bool> = HashMap::new();
    for name in &names {
        let mem = &members[name];
        let first_m = series[mem[0]].as_ref().unwrap().2.clone();
        let mut seen: Vec<&[u8]> = Vec::new();
        let mut bad = false;
        for &s in mem {
            let (_, n, m) = series[s].as_ref().unwrap();
            if *m != first_m {
                bad = true;
            }
            if seen.contains(&n.as_slice()) {
                bad = true;
            }
            seen.push(n);
        }
        if !bad && norm(&first_m) != mem.len().to_string().as_bytes() {
            bad = true;
        }
        if !bad {
            for i in 1..=mem.len() {
                let is = i.to_string();
                if !seen.iter().any(|n| *n == is.as_bytes()) {
                    bad = true;
                }
            }
        }
        if bad {
            sbad.insert(name.clone(), true);
        }
    }

    // 선행·dangling
    let mut badref: Vec<Option<&'static str>> = vec![None; cnt];
    let mut prereq: Vec<Vec<usize>> = vec![Vec::new(); cnt];
    let mut dang: Vec<Vec<B>> = vec![Vec::new(); cnt];
    for i in 0..cnt {
        let mut prq: Vec<usize> = Vec::new();
        let mut dg: Vec<B> = Vec::new();
        let mut bad_field: Option<&'static str> = None;
        for tok in split_csv(&items[i].dep) {
            if !valid_stem(tok) {
                bad_field = Some("depends-on");
                break;
            }
            // 같은 토큰이 여러 번 있어도 선행·dangling 목록에는 처음 나온 자리에 한 번만 넣습니다.
            match by_stem.get(tok) {
                Some(&j) => {
                    if !prq.contains(&j) {
                        prq.push(j);
                    }
                }
                None => {
                    if !dg.iter().any(|d| d.as_slice() == tok) {
                        dg.push(tok.to_vec());
                    }
                }
            }
        }
        if bad_field.is_none() {
            for tok in split_csv(&items[i].rel) {
                if !valid_stem(tok) {
                    bad_field = Some("relates");
                    break;
                }
                if !by_stem.contains_key(tok) && !dg.iter().any(|d| d.as_slice() == tok) {
                    dg.push(tok.to_vec());
                }
            }
        }
        if bad_field.is_some() {
            badref[i] = bad_field;
            continue;
        }
        if let Some((name, n, _)) = &series[i] {
            if !sbad.contains_key(name) {
                for &s in &members[name] {
                    if s == i {
                        continue;
                    }
                    let on = &series[s].as_ref().unwrap().1;
                    if !num_lt(on, n) {
                        continue;
                    }
                    if !prq.contains(&s) {
                        prq.push(s);
                    }
                }
            }
        }
        prereq[i] = prq;
        dang[i] = dg;
    }

    // 순환: Kahn 뒤 남은 노드 가운데 자기에게 돌아오는 노드만
    let mut kdone = vec![false; cnt];
    let mut remaining: Vec<usize> = (0..cnt).collect();
    loop {
        let mut progress = false;
        let mut nr = Vec::new();
        for &s in &remaining {
            if prereq[s].iter().all(|&p| kdone[p]) {
                kdone[s] = true;
                progress = true;
            } else {
                nr.push(s);
            }
        }
        remaining = nr;
        if !progress {
            break;
        }
    }
    let mut in_rem = vec![false; cnt];
    for &r in &remaining {
        in_rem[r] = true;
    }
    let mut cyc = vec![false; cnt];
    for &target in &remaining {
        let mut vis = vec![false; cnt];
        let mut frontier: Vec<usize> = prereq[target].clone();
        let mut hit = false;
        while !frontier.is_empty() && !hit {
            let mut next = Vec::new();
            for &n in &frontier {
                if !in_rem[n] {
                    continue;
                }
                if n == target {
                    hit = true;
                    break;
                }
                if vis[n] {
                    continue;
                }
                vis[n] = true;
                next.extend_from_slice(&prereq[n]);
            }
            frontier = next;
        }
        if hit {
            cyc[target] = true;
        }
    }

    // 판정
    let mut verdict: Vec<B> = Vec::with_capacity(cnt);
    for i in 0..cnt {
        let v: B = if let Some(f) = badref[i] {
            format!("error:parse:{f}").into_bytes()
        } else if badfmt[i] {
            b"error:parse:series".to_vec()
        } else if !dang[i].is_empty() {
            let mut v = b"error:dangling:".to_vec();
            v.extend_from_slice(&dang[i].join(&b','));
            v
        } else if series[i].as_ref().map(|s| sbad.contains_key(&s.0)).unwrap_or(false) {
            let mut v = b"error:series:".to_vec();
            v.extend_from_slice(&series[i].as_ref().unwrap().0);
            v
        } else if cyc[i] {
            b"error:cycle".to_vec()
        } else if badst[i] {
            b"error:parse:status".to_vec()
        } else {
            let mut waiting: Vec<&[u8]> = Vec::new();
            let mut checks: Vec<&[u8]> = Vec::new();
            for &p in &prereq[i] {
                let st = items[p].st.as_slice();
                let stem = items[p].stem.as_slice();
                match st {
                    b"done" => {}
                    b"dropped" | b"handed-off" => checks.push(stem),
                    _ => waiting.push(stem),
                }
            }
            if !waiting.is_empty() {
                let mut v = b"waiting:".to_vec();
                v.extend_from_slice(&waiting.join(&b','));
                v
            } else if !checks.is_empty() {
                let mut v = b"check:".to_vec();
                v.extend_from_slice(&checks.join(&b','));
                v
            } else {
                b"ready".to_vec()
            }
        };
        verdict.push(v);
    }

    Rel { items, bad_names, active, verdict, badfmt, series, badref, badst }
}
