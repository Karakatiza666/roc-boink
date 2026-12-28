//! The player of a tape of core `Tape` in the spec host, for `BOINK_TAPE=FILE`. The app takes no
//! turn until `host tape-play`, so that the tasks of its start end first. Then each turn takes the
//! input of the next turn of the tape, and the hash of its command list must be that of the tape.
//! platforms/web/www/test-tape.js records a tape and documents what it does not hold.

use crate::controls::FIXED_WORDS;
use std::cell::RefCell;

const MAGIC: u32 = 0x6570_6174;
const HEAD: usize = 28;

pub struct Turn {
    pub fixed: [u32; FIXED_WORDS],
    /// `events`, `readbacks` and `mail`.
    pub lists: [Vec<u8>; 3],
    pub hash: u32,
}

#[derive(Default)]
struct Player {
    turns: Vec<Turn>,
    playing: bool,
    given: usize,
    played: usize,
    /// The first turn whose command list differs.
    differs: Option<usize>,
}

thread_local! {
    static P: RefCell<Option<Option<Player>>> = const { RefCell::new(None) };
}

fn word(b: &[u8], at: usize) -> Option<u32> {
    Some(u32::from_le_bytes(b.get(at..at + 4)?.try_into().ok()?))
}

/// The turns of a tape.
pub fn parse(b: &[u8]) -> Result<Vec<Turn>, String> {
    let head = |at| word(b, at).ok_or("the head of the tape is cut");
    if head(0)? != MAGIC || head(4)? != 1 {
        return Err("not a tape of contract 1".into());
    }
    let mut at = head(8)? as usize;
    let mut turns = Vec::new();
    let mut fixed = [0u32; FIXED_WORDS];
    while at < b.len() {
        let bad = |why: &str| format!("turn {}: {why}", turns.len());
        let field = |k: usize| word(b, at + 4 * k).ok_or_else(|| bad("cut"));
        let (size, changes) = (field(0)? as usize, field(1)? as usize);
        let turn = b.get(at..at.saturating_add(size)).ok_or_else(|| bad("cut"))?;
        let mut p = HEAD;
        for _ in 0..changes {
            let (i, v) = (word(turn, p).ok_or_else(|| bad("cut"))?, word(turn, p + 4).ok_or_else(|| bad("cut"))?);
            *fixed.get_mut(i as usize).ok_or_else(|| bad("no such input word"))? = v;
            p += 8;
        }
        let mut lists: [Vec<u8>; 3] = Default::default();
        for (k, list) in lists.iter_mut().enumerate() {
            let n = field(2 + k)? as usize;
            *list = turn.get(p..p + n).ok_or_else(|| bad("its size does not match its counts"))?.to_vec();
            p += n.next_multiple_of(4);
        }
        if p != size {
            return Err(bad("its size does not match its counts"));
        }
        turns.push(Turn { fixed, lists, hash: field(5)? });
        at += size;
    }
    Ok(turns)
}

fn with<T>(f: impl FnOnce(&mut Player) -> T) -> Option<T> {
    P.with(|p| {
        let mut p = p.borrow_mut();
        let player = p.get_or_insert_with(|| {
            let path = std::env::var_os("BOINK_TAPE")?;
            let turns = std::fs::read(&path).map_err(|e| e.to_string()).and_then(|b| parse(&b));
            match turns {
                Ok(turns) => Some(Player { turns, ..Player::default() }),
                Err(e) => {
                    eprintln!("[tape] {}: {e}", path.to_string_lossy());
                    std::process::exit(2);
                }
            }
        });
        player.as_mut().map(f)
    })
}

/// What the tape says of the next turn.
pub enum Next {
    NoTape,
    /// The tape does not play yet, or is at its end: the app takes no turn.
    Still,
    Turn(Box<Turn>),
}

pub fn next() -> Next {
    with(|p| match p.turns.get_mut(p.given).filter(|_| p.playing) {
        Some(t) => {
            p.given += 1;
            Next::Turn(Box::new(Turn { fixed: t.fixed, lists: std::mem::take(&mut t.lists), hash: t.hash }))
        }
        None => Next::Still,
    })
    .unwrap_or(Next::NoTape)
}

/// FNV-1a of 32 bits.
fn fnv(bytes: &[u8]) -> u32 {
    bytes.iter().fold(0x811c_9dc5, |h, &b| (h ^ u32::from(b)).wrapping_mul(16_777_619))
}

/// The command list of a turn that the tape gave. `BOINK_TAPE_DUMP=DIR` also writes each list to
/// a file of the number of its turn, to compare with the lists of another host.
pub fn check(commands: &[u8], hash: u32) {
    with(|p| {
        if let Some(d) = std::env::var_os("BOINK_TAPE_DUMP") {
            let _ = std::fs::write(std::path::Path::new(&d).join(p.played.to_string()), commands);
        }
        if fnv(commands) != hash && p.differs.is_none() {
            eprintln!("[tape] turn {}: the command list differs", p.played);
            p.differs = Some(p.played);
        }
        p.played += 1;
    });
}

/// `host tape-play`: the next turn takes the first turn of the tape.
pub fn play() -> Result<(), String> {
    with(|p| p.playing = true).ok_or_else(|| "no tape (BOINK_TAPE)".into())
}

/// `host tape-turns N`: N turns of the tape were played, each with its hash.
pub fn expect(turns: usize) -> Result<(), String> {
    with(|p| match p.differs {
        Some(t) => Err(format!("turn {t} of the tape: the command list differs")),
        None if p.played != turns => Err(format!("{} turns of the tape were played, not {turns}", p.played)),
        None => Ok(()),
    })
    .unwrap_or_else(|| Err("no tape (BOINK_TAPE)".into()))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tape(turns: &[(&[(u32, u32)], [&[u8]; 3], u32)]) -> Vec<u8> {
        let words = |w: &[u32]| w.iter().flat_map(|w| w.to_le_bytes()).collect::<Vec<u8>>();
        let mut out = words(&[MAGIC, 1, 16, 0]);
        for (changes, lists, hash) in turns {
            let size = HEAD + 8 * changes.len() + lists.iter().map(|l| l.len().next_multiple_of(4)).sum::<usize>();
            out.extend(words(&[size as u32, changes.len() as u32, lists[0].len() as u32, lists[1].len() as u32, lists[2].len() as u32, *hash, 0]));
            out.extend(changes.iter().flat_map(|&(i, v)| words(&[i, v])));
            for l in lists {
                out.extend_from_slice(l);
                out.resize(out.len().next_multiple_of(4), 0);
            }
        }
        out
    }

    #[test]
    fn a_turn_keeps_the_words_that_it_does_not_change() {
        let bytes = tape(&[(&[(0, 1), (30, 7)], [b"abcde", b"", b"f"], 3), (&[(30, 9)], [b"", b"", b""], 4)]);
        let turns = parse(&bytes).unwrap();
        assert_eq!(turns.len(), 2);
        assert_eq!((turns[0].fixed[30], turns[1].fixed[0], turns[1].fixed[30]), (7, 1, 9));
        assert_eq!(turns[0].lists, [b"abcde".to_vec(), Vec::new(), b"f".to_vec()]);
        assert_eq!((turns[0].hash, turns[1].hash), (3, 4));
    }

    #[test]
    fn a_damaged_tape_is_refused() {
        let good = tape(&[(&[(0, 1)], [b"abcd", b"", b""], 3)]);
        assert!(parse(&good[..good.len() - 1]).is_err());
        assert!(parse(&tape(&[(&[(200, 1)], [b"", b"", b""], 0)])).is_err());
        let mut longer = good.clone();
        longer[16] += 4;
        longer.extend([0; 4]);
        assert!(parse(&longer).is_err());
        assert!(parse(b"tape").is_err());
    }

    #[test]
    fn the_hash_is_fnv_1a() {
        assert_eq!(fnv(b""), 0x811c_9dc5);
        assert_eq!(fnv(b"a"), 0xe40c_292c);
    }
}
