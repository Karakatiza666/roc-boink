//! A tape of core `Tape` in the spec host, for `BOINK_TAPE=FILE`: the reader and the order of the
//! replay, as hostlib/tape/tape.zig, which has the same names. tasks.rs `call` asks it at each call of
//! a task, and game.rs at each turn. The program starts as on the page of the recording, with the
//! flags of the tape, and `host tape-play` plays the tape to its end.

use crate::controls::FIXED_WORDS;
use std::cell::RefCell;
use std::collections::{HashMap, HashSet};
use std::rc::Rc;

const BASE_WORDS: usize = 37;
const FRAME_NS: u64 = 16_666_667;

/// How a replay answers a call: with its own answer, with that of the tape after it made the call, or
/// with that of the tape and no call.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Form {
    Own,
    Both,
    Taped,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Turn {
    pub arrival: bool,
    /// 37 or 200: the words that the host of the recording gave. The others are 0.
    pub words: usize,
    pub fixed: [u32; FIXED_WORDS],
    /// `events`, `readbacks` and `mail`.
    pub lists: [Vec<u8>; 3],
    /// Of the command list.
    pub hash: u32,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Answer {
    pub number: usize,
    pub status: u16,
    pub form: Form,
    /// Of the own answer of the host of the recording, with `form` `Own` (`hash_of`).
    pub hash: u32,
    pub num: u64,
    pub text: Vec<u8>,
    pub body: Vec<u8>,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Record {
    Turn(Rc<Turn>),
    /// A call of a task, with its kind of `Io`.
    Ask(u32),
    Answer(Rc<Answer>),
    /// A handler of the page ran.
    Page,
}

/// `Open`: whole, but the game stopped while it recorded.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub enum End {
    Whole,
    #[default]
    Open,
    Cut,
    Damaged,
}

#[derive(Default)]
pub struct Tape {
    pub host: Vec<u8>,
    pub code: Vec<u8>,
    pub holds: u64,
    pub flags: Vec<u8>,
    pub records: Vec<Record>,
    pub end: End,
}

struct Reader<'a> {
    b: &'a [u8],
}

impl<'a> Reader<'a> {
    fn take(&mut self, n: u64) -> Result<&'a [u8], End> {
        let n = usize::try_from(n).ok().filter(|&n| n <= self.b.len()).ok_or(End::Cut)?;
        let (taken, rest) = self.b.split_at(n);
        self.b = rest;
        Ok(taken)
    }
    fn byte(&mut self) -> Result<u8, End> {
        Ok(self.take(1)?[0])
    }
    fn word(&mut self) -> Result<u32, End> {
        Ok(u32::from_le_bytes(self.take(4)?.try_into().unwrap()))
    }
    /// An unsigned LEB128 number of at most 10 bytes.
    fn number(&mut self) -> Result<u64, End> {
        let mut x = 0u64;
        for k in 0..10 {
            let b = self.byte()?;
            x |= u64::from(b & 127).checked_shl(7 * k).unwrap_or(0);
            if b < 128 {
                return Ok(x);
            }
        }
        Err(End::Damaged)
    }
    fn small(&mut self) -> Result<u32, End> {
        self.number()?.try_into().map_err(|_| End::Damaged)
    }
    fn list(&mut self) -> Result<Vec<u8>, End> {
        let n = self.number()?;
        Ok(self.take(n)?.to_vec())
    }
}

/// The input block, which most turns change by a rule: the frame, the times and the kind of the turn.
struct Block {
    words: [u32; FIXED_WORDS],
    /// The gap of the last vsync turn that had one.
    vsync: u64,
}

impl Block {
    fn wide(&self, i: usize) -> u64 {
        u64::from(self.words[i]) | u64::from(self.words[i + 1]) << 32
    }
    fn set_wide(&mut self, i: usize, x: u64) {
        self.words[i] = x as u32;
        self.words[i + 1] = (x >> 32) as u32;
    }
    fn step(&mut self, words: usize, gap: u64, arrival: bool) {
        if !arrival && gap > 0 {
            self.vsync = gap;
        }
        let now = self.wide(4).wrapping_add(gap);
        self.words[0] = 1;
        self.words[1] = words as u32;
        if !arrival {
            self.set_wide(2, self.wide(2).wrapping_add(1));
        }
        self.set_wide(4, now);
        self.set_wide(6, now.wrapping_add(if self.vsync > 0 { self.vsync } else { FRAME_NS }));
        self.set_wide(8, gap);
        self.words[13] = if arrival { self.words[13].wrapping_add(1) } else { 0 };
    }
}

/// `mail` of contract 3: its own bytes, which are runs of those of the last `mail` and new ones, and
/// between them the bodies of answers as hex text.
#[derive(Default)]
struct Mail {
    /// Of each call: the body of its answer, until a `mail` refers to it.
    bodies: Vec<Option<Vec<u8>>>,
    old: Vec<u8>,
}

impl Mail {
    fn read(&mut self, r: &mut Reader) -> Result<Vec<u8>, End> {
        let mut refs = Vec::new();
        for _ in 0..r.number()? {
            let place = r.number()?;
            let after = r.number()?;
            if after >= self.bodies.len() as u64 {
                return Err(End::Damaged);
            }
            let number = self.bodies.len() - 1 - after as usize;
            refs.push((place, self.bodies[number].take().ok_or(End::Damaged)?));
        }
        let size = r.number()?;
        let mut own: Vec<u8> = Vec::new();
        while (own.len() as u64) < size {
            let at = own.len();
            let same = r.number()?;
            if same > size.min(self.old.len() as u64).saturating_sub(at as u64) {
                return Err(End::Damaged);
            }
            if same > 0 {
                own.extend_from_slice(&self.old[at..at + same as usize]);
            }
            let more = r.number()?;
            if more > size - own.len() as u64 {
                return Err(End::Damaged);
            }
            own.extend_from_slice(r.take(more)?);
        }
        let mut out = Vec::new();
        let mut rest = &own[..];
        for (place, body) in refs {
            if place > rest.len() as u64 {
                return Err(End::Damaged);
            }
            let (before, after) = rest.split_at(place as usize);
            out.extend_from_slice(before);
            for b in body {
                out.extend_from_slice(format!("{b:02x}").as_bytes());
            }
            rest = after;
        }
        out.extend_from_slice(rest);
        self.old = own;
        Ok(out)
    }
}

/// The tape in `bytes`, or why it is none.
pub fn parse(bytes: &[u8]) -> Result<Tape, String> {
    if bytes.len() < 8 || &bytes[..4] != b"tape" {
        return Err("not a tape".into());
    }
    let contract = u32::from_le_bytes(bytes[4..8].try_into().unwrap());
    if contract != 2 && contract != 3 {
        return Err(format!("tape contract {contract}, this host plays contracts 2 and 3"));
    }
    let mut tape = Tape::default();
    if let Err(end) = read(&mut Reader { b: &bytes[8..] }, contract == 3, &mut tape) {
        tape.end = end;
    }
    Ok(tape)
}

fn read(r: &mut Reader, refers: bool, t: &mut Tape) -> Result<(), End> {
    t.host = r.list()?;
    t.code = r.list()?;
    t.holds = r.number()?;
    t.flags = r.list()?;
    let mut block = Block { words: [0; FIXED_WORDS], vsync: 0 };
    let mut turns = 0;
    // Whether each call has its answer.
    let mut answered: Vec<bool> = Vec::new();
    let mut mail = Mail::default();
    while !r.b.is_empty() {
        let tag = r.byte()?;
        match tag {
            0..=63 => {
                t.records.push(Record::Turn(Rc::new(read_turn(r, &mut block, tag, refers.then_some(&mut mail))?)));
                turns += 1;
            }
            128 => {
                t.records.push(Record::Ask(r.small()?));
                answered.push(false);
                mail.bodies.push(None);
            }
            129 => {
                let after = r.number()?;
                if after >= answered.len() as u64 {
                    return Err(End::Damaged);
                }
                let number = answered.len() - 1 - after as usize;
                if answered[number] {
                    return Err(End::Damaged);
                }
                let status = r.number()?.try_into().map_err(|_| End::Damaged)?;
                let form = match r.byte()? {
                    0 => Form::Own,
                    1 => Form::Both,
                    2 => Form::Taped,
                    _ => return Err(End::Damaged),
                };
                let mut a = Answer { number, status, form, hash: 0, num: 0, text: Vec::new(), body: Vec::new() };
                if form == Form::Own {
                    a.hash = r.word()?;
                } else {
                    a.num = r.number()?;
                    a.text = r.list()?;
                    a.body = r.list()?;
                }
                answered[number] = true;
                if form != Form::Own {
                    mail.bodies[number] = Some(a.body.clone());
                }
                t.records.push(Record::Answer(Rc::new(a)));
            }
            130 => t.records.push(Record::Page),
            131 => {
                if r.number()? != turns || !r.b.is_empty() {
                    return Err(End::Damaged);
                }
                t.end = End::Whole;
            }
            _ => return Err(End::Damaged),
        }
    }
    Ok(())
}

fn read_turn(r: &mut Reader, block: &mut Block, flags: u8, mut mail: Option<&mut Mail>) -> Result<Turn, End> {
    let arrival = flags & 1 != 0;
    let words = if flags & 2 != 0 { FIXED_WORDS } else { BASE_WORDS };
    let gap = r.number()?;
    block.step(words, gap, arrival);
    if flags & 4 != 0 {
        let mut i = 0u64;
        for _ in 0..r.small()? {
            i = i.saturating_add(r.number()?);
            let word = usize::try_from(i).ok().and_then(|i| block.words.get_mut(i)).ok_or(End::Damaged)?;
            let zigzag = r.small()?;
            *word = word.wrapping_add((zigzag >> 1) ^ (zigzag & 1).wrapping_neg());
            i += 1;
        }
    }
    let mut lists: [Vec<u8>; 3] = Default::default();
    for (k, list) in lists.iter_mut().enumerate() {
        if flags & (8 << k) != 0 {
            *list = match &mut mail {
                Some(mail) if k == 2 => mail.read(r)?,
                _ => r.list()?,
            };
        }
    }
    Ok(Turn { arrival, words, fixed: block.words, lists, hash: r.word()? })
}

/// FNV-1a of 32 bits, on from `h`.
fn fnv(h: u32, bytes: &[u8]) -> u32 {
    bytes.iter().fold(h, |h, &b| (h ^ u32::from(b)).wrapping_mul(16_777_619))
}
const FNV: u32 = 0x811c_9dc5;

/// The hash of an own answer: its body, then its text.
pub fn hash_of(text: &[u8], body: &[u8]) -> u32 {
    fnv(fnv(FNV, body), text)
}

/// Whether the calls of `kind` are on a tape. The recorder has the same list
/// (platforms/web/www/tape.js `forms`).
pub fn has(kind: u32) -> bool {
    matches!(kind, 1 | 2 | 5 | 18 | 19 | 20..=28 | 70..=82 | 84 | 105..=109 | 120..=126 | 128..=138 | 141 | 143..=146 | 148 | 149 | 150 | 152 | 153 | 154 | 157..=159)
}

/// The replay of a tape. `T` names a parked task to the host.
pub struct Player<T> {
    records: Vec<Record>,
    /// The next record.
    pub next: usize,
    /// The calls on the tape before `next`, and those that the game made.
    passed: usize,
    asked: usize,
    given: usize,
    pub played: usize,
    waits: Vec<(usize, T)>,
    /// Of each call on the tape: its kind and its answer.
    kinds: Vec<u32>,
    answers: Vec<Option<Rc<Answer>>>,
    canceled: HashSet<usize>,
    /// Why the replay differs, or empty.
    pub differs: String,
    notes: Vec<String>,
    page_at: Option<usize>,
    /// The turns that the tape gives before it stands still. None: all.
    pub until: Option<usize>,
    /// The record of the last `looks`.
    looked: Option<usize>,
    /// The files that the game opened: their id and path.
    paths: HashMap<u64, String>,
}

impl<T> Player<T> {
    pub fn new(tape: Tape) -> Player<T> {
        let (mut kinds, mut answers) = (Vec::new(), Vec::new());
        for r in &tape.records {
            match r {
                Record::Ask(kind) => {
                    kinds.push(*kind);
                    answers.push(None);
                }
                Record::Answer(a) => answers[a.number] = Some(a.clone()),
                _ => {}
            }
        }
        Player {
            records: tape.records,
            next: 0,
            passed: 0,
            asked: 0,
            given: 0,
            played: 0,
            waits: Vec::new(),
            kinds,
            answers,
            canceled: HashSet::new(),
            differs: String::new(),
            notes: Vec::new(),
            page_at: None,
            until: None,
            looked: None,
            paths: HashMap::new(),
        }
    }

    pub fn differ(&mut self, why: String) {
        if self.differs.is_empty() {
            self.differs = why;
        }
    }

    /// Something else that is not as in the recording. `why` lists each once.
    pub fn note(&mut self, text: String) {
        if !self.notes.contains(&text) {
            self.notes.push(text);
        }
    }

    /// The number of a call that begins.
    pub fn ask(&mut self, kind: u32) -> usize {
        let number = self.asked;
        self.asked += 1;
        if let Some(&wants) = self.kinds.get(number).filter(|&&k| k != kind) {
            self.differ(format!("call {number} of the game is of kind {kind}, on the tape of kind {wants}"));
        }
        number
    }

    /// None: the tape ends before the answer, so the call waits for ever.
    pub fn answer(&self, number: usize) -> Option<Rc<Answer>> {
        self.answers.get(number).cloned().flatten()
    }

    pub fn form(&self, number: usize) -> Form {
        self.answer(number).map_or(Form::Taped, |a| a.form)
    }

    /// The task of call `number` parks. The host has its own answer, if the call needs one.
    pub fn wait(&mut self, number: usize, token: T) {
        self.waits.push((number, token));
    }

    /// The task of call `number` was canceled and waits no more.
    pub fn forget(&mut self, number: usize) {
        self.canceled.insert(number);
        self.waits.retain(|w| w.0 != number);
    }

    /// Pass the marks of the page and the calls that the game has made.
    fn pass(&mut self) -> Option<Record> {
        while let Some(r) = self.records.get(self.next) {
            match r {
                Record::Page => self.page_at = Some(self.given),
                Record::Ask(_) if self.passed < self.asked => self.passed += 1,
                Record::Answer(a) if self.canceled.contains(&a.number) => {}
                _ => return Some(r.clone()),
            }
            self.next += 1;
        }
        None
    }

    /// The task that gets its answer next. The host calls it only when no task can run, so that a task
    /// goes on to its next call before anything else happens.
    pub fn wake(&mut self) -> Option<T> {
        let Some(Record::Answer(a)) = self.pass() else { return None };
        let k = self.waits.iter().position(|w| w.0 == a.number)?;
        self.next += 1;
        Some(self.waits.swap_remove(k).1)
    }

    /// Whether the tape is at a call that no task has made, once for each such call. A task in `when!` may
    /// have to make it: the host of the recording also wakes those tasks at updates with no write.
    pub fn looks(&mut self) -> bool {
        if !matches!(self.pass(), Some(Record::Ask(_))) || self.looked == Some(self.next) {
            return false;
        }
        self.looked = Some(self.next);
        true
    }

    /// The answer to call `number` when it is next: the task then goes on with no wait. A call that
    /// cannot wait has only this.
    pub fn now(&mut self, number: usize) -> Option<Rc<Answer>> {
        match self.pass() {
            Some(Record::Answer(a)) if a.number == number => {
                self.next += 1;
                Some(a)
            }
            _ => None,
        }
    }

    pub fn ended(&mut self) -> bool {
        self.pass().is_none()
    }

    /// The next turn, when all before it has happened. `done` ends it.
    pub fn turn(&mut self) -> Option<Rc<Turn>> {
        if !self.differs.is_empty() || self.until == Some(self.played) {
            return None;
        }
        let Some(Record::Turn(t)) = self.pass() else { return None };
        self.next += 1;
        self.given += 1;
        Some(t)
    }

    /// Whether the tape stands still at `until`, with each answer before that turn given. The host can
    /// then click in the page or read the picture.
    pub fn stands(&mut self) -> bool {
        self.until == Some(self.played) && !matches!(self.pass(), Some(Record::Answer(_)))
    }

    pub fn done(&mut self, commands: &[u8], hash: u32) {
        if fnv(FNV, commands) != hash {
            self.differ(format!("turn {}: the command list differs", self.played));
        }
        self.played += 1;
    }

    /// The own answer to call `number` of `kind`, whose arguments were `num` and `text`. It looks for
    /// files that are not those of the recording.
    pub fn own(&mut self, number: usize, kind: u32, num: u64, text: &str, own: (u16, u64, &[u8], &[u8])) {
        let path = match kind {
            143 => text.split('\t').next().unwrap_or("").to_string(),
            144 => self.paths.get(&num).cloned().unwrap_or_default(),
            _ => return,
        };
        if path.is_empty() {
            return;
        }
        if kind == 143 && own.0 == 200 {
            self.paths.insert(own.1, path.clone());
        }
        if self.answer(number).is_some_and(|a| a.form == Form::Own && (a.status != own.0 || a.hash != hash_of(own.2, own.3))) {
            self.note(format!("the asset {path} is not that of the recording"));
        }
    }

    /// The record that the replay waits for, for a message.
    fn waits_for(&mut self) -> String {
        match self.pass() {
            None => "the end of the tape".into(),
            Some(Record::Ask(kind)) => format!("call {}, of kind {kind}", self.asked),
            Some(Record::Answer(a)) => format!("the answer to call {}, of kind {}", a.number, self.kinds[a.number]),
            Some(_) => "the next turn".into(),
        }
    }

    /// Why the replay is not the recording with `turns` turns, or None.
    pub fn why(&mut self, turns: usize) -> Option<String> {
        if self.differs.is_empty() && self.played == turns {
            return None;
        }
        let next = self.waits_for();
        let first = if self.differs.is_empty() { format!("{} turns of the tape were played, not {turns}: it waits for {next}", self.played) } else { self.differs.clone() };
        let page = self.page_at.map(|t| format!("a handler of the page ran before turn {t}: a page changes the game with Frame.tell!"));
        Some([first].into_iter().chain(self.notes.iter().cloned()).chain(page).collect::<Vec<_>>().join("; "))
    }
}

/// Whether each limit of `taped` ("NAME NUMBER" on each line) is one of the device with `own` limits
/// too, so that the answer of the tape to kind 137 fits this device.
pub fn within(taped: &[u8], own: &[u8]) -> bool {
    let limits = |b: &[u8]| -> Vec<(String, u64)> { String::from_utf8_lossy(b).lines().filter_map(|l| l.split_once(' ')).map(|(name, n)| (name.to_string(), n.parse().unwrap_or(0))).collect() };
    let own: HashMap<_, _> = limits(own).into_iter().collect();
    limits(taped).iter().all(|(name, n)| own.get(name).copied().unwrap_or(0) >= *n)
}

/// The pixels of a sheet of core `TextRaster` with each text in its box of the tape. `own` and `taped`
/// are the sheets, `pixels` those of `own`, `px` the bytes of a pixel. None: a damaged sheet.
pub fn fit(own: &[u8], pixels: &[u8], taped: &[u8], px: usize) -> Option<Vec<u8>> {
    let (a, b) = (Sheet::of(own)?, Sheet::of(taped)?);
    if pixels.len() != px * a.width * a.height {
        return None;
    }
    let mut out = vec![0; px * b.width * b.height];
    for i in 0..a.count.min(b.count) {
        let (from, to) = (a.at(i), b.at(i));
        for y in 0..to.size[1] {
            for x in 0..to.size[0] {
                // Both boxes are measured from the pen, with y up.
                let (sx, sy) = (x + to.left - from.left, y + from.top - to.top);
                if sx < 0 || sy < 0 || sx >= from.size[0] || sy >= from.size[1] {
                    continue;
                }
                let s = px * (a.width * (from.y + sy as usize) + from.x + sx as usize);
                let d = px * (b.width * (to.y + y as usize) + to.x + x as usize);
                if let (Some(s), Some(d)) = (pixels.get(s..s + px), out.get_mut(d..d + px)) {
                    d.copy_from_slice(s);
                }
            }
        }
    }
    Some(out)
}

struct Sheet<'a> {
    b: &'a [u8],
    width: usize,
    height: usize,
    count: usize,
}

struct Glyph {
    x: usize,
    y: usize,
    size: [i64; 2],
    left: i64,
    top: i64,
}

impl<'a> Sheet<'a> {
    fn of(b: &'a [u8]) -> Option<Sheet<'a>> {
        let word = |i: usize| b.get(4 * i..4 * i + 4).map(|w| u32::from_le_bytes(w.try_into().unwrap()) as usize);
        let s = Sheet { b, width: word(0)?, height: word(1)?, count: word(4)? };
        // The host refuses a larger sheet.
        (s.width <= 8192 && s.height <= 8192 && s.count <= (b.len() - 20) / 28).then_some(s)
    }
    fn at(&self, i: usize) -> Glyph {
        let word = |k: usize| u32::from_le_bytes(self.b[20 + 28 * i + 4 * k..][..4].try_into().unwrap());
        let pixel = |k: usize| Some(f32::from_bits(word(k))).filter(|f| f.abs() < 1e6).map_or(0, |f| f.round() as i64);
        let side = |k: usize| i64::from(word(k).min(8192));
        Glyph { x: word(0) as usize, y: word(1) as usize, size: [side(2), side(3)], left: pixel(4), top: pixel(5) }
    }
}

// ---------------------------------------------------------------- the tape of this process

/// A task that waits for the tape, and its wait (`sched::wake_if`).
pub type Wait = (u64, u32);

thread_local! {
    /// The player, and the flags of the tape.
    static P: RefCell<Option<Option<(Player<Wait>, String)>>> = const { RefCell::new(None) };
}

fn with_all<R>(f: impl FnOnce(&mut (Player<Wait>, String)) -> R) -> Option<R> {
    P.with(|p| p.borrow_mut().get_or_insert_with(load).as_mut().map(f))
}

/// None with no tape.
pub fn with<R>(f: impl FnOnce(&mut Player<Wait>) -> R) -> Option<R> {
    with_all(|p| f(&mut p.0))
}

pub fn present() -> bool {
    with(|_| ()).is_some()
}

/// The flags for `init!`.
pub fn flags() -> Option<String> {
    with_all(|p| p.1.clone())
}

/// A file that is not a whole tape ends the program.
fn load() -> Option<(Player<Wait>, String)> {
    let path = std::env::var_os("BOINK_TAPE")?;
    let tape = std::fs::read(&path).map_err(|e| e.to_string()).and_then(|b| parse(&b)).and_then(|t| match t.end {
        End::Cut | End::Damaged => Err(format!("the tape is {} after {} records", if t.end == End::Cut { "cut" } else { "damaged" }, t.records.len())),
        _ => Ok(t),
    });
    match tape {
        Ok(t) => {
            let flags = String::from_utf8_lossy(&t.flags).into_owned();
            Some((Player::new(t), flags))
        }
        Err(e) => {
            eprintln!("[tape] {}: {e}", path.to_string_lossy());
            std::process::exit(2);
        }
    }
}

/// The command list of a turn that the tape gave. `BOINK_TAPE_DUMP=DIR` also writes each list to a
/// file with the number of its turn, to compare with the lists of another host.
pub fn check(commands: &[u8], hash: u32) {
    with(|p| {
        if let Some(d) = std::env::var_os("BOINK_TAPE_DUMP") {
            let _ = std::fs::write(std::path::Path::new(&d).join(p.played.to_string()), commands);
        }
        p.done(commands, hash);
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hex(b: &[u8]) -> String {
        if b.is_empty() { "-".into() } else { b.iter().map(|x| format!("{x:02x}")).collect() }
    }

    fn listing(bytes: &[u8]) -> String {
        let t = match parse(bytes) {
            Ok(t) => t,
            Err(e) => return e.split(',').next().unwrap().replace("tape contract", "contract") + "\n",
        };
        let mut lines = vec![format!("head {} {} {} {}", hex(&t.host), hex(&t.code), t.holds, hex(&t.flags))];
        let (mut turns, mut asks) = (0, 0);
        for r in &t.records {
            lines.push(match r {
                Record::Turn(x) => {
                    turns += 1;
                    let words: String = x.fixed.iter().enumerate().filter(|w| *w.1 != 0).map(|(i, w)| format!(" {i}={w:x}")).collect();
                    let kind = if x.arrival { "arrival" } else { "vsync" };
                    format!("turn {} {kind} {} {:08x}{words} | {}", turns - 1, x.words, x.hash, x.lists.each_ref().map(|l| hex(l)).join(" "))
                }
                Record::Ask(kind) => {
                    asks += 1;
                    format!("ask {} {kind}", asks - 1)
                }
                Record::Answer(a) if a.form == Form::Own => format!("answer {} {} own {:08x}", a.number, a.status, a.hash),
                Record::Answer(a) => format!("answer {} {} {} {} {} {}", a.number, a.status, if a.form == Form::Both { "both" } else { "taped" }, a.num, hex(&a.text), hex(&a.body)),
                Record::Page => "page".into(),
            });
        }
        lines.push(format!("{:?}", t.end).to_lowercase());
        lines.join("\n") + "\n"
    }

    fn shared(name: &str) -> Vec<u8> {
        std::fs::read(format!("{}/../../../tests/unit/tapes/{name}", env!("CARGO_MANIFEST_DIR"))).unwrap()
    }

    #[test]
    fn each_shared_tape_has_its_listing() {
        let mut names: Vec<String> = std::fs::read_dir(format!("{}/../../../tests/unit/tapes", env!("CARGO_MANIFEST_DIR"))).unwrap().map(|f| f.unwrap().file_name().into_string().unwrap()).collect();
        names.retain(|n| n.ends_with(".tape"));
        assert!(names.len() > 20);
        for name in names {
            assert_eq!(listing(&shared(&name)), String::from_utf8(shared(&name.replace(".tape", ".txt"))).unwrap(), "{name}");
        }
    }

    // As the test of hostlib/tape/tape_test.zig.
    #[test]
    fn a_replay_gives_each_answer_and_each_turn_in_its_order() {
        let mut p: Player<char> = Player::new(parse(&shared("load.tape")).unwrap());
        assert!(p.turn().is_none());
        let gpu = p.ask(120);
        p.wait(gpu, 'g');
        // The clock comes before the answer of the GPU, although that one is there.
        assert_eq!(p.wake(), None);
        let clock = p.ask(5);
        assert_eq!(p.now(clock).unwrap().num, 1_798_500_000_123);
        assert!(p.turn().is_none());
        // `until` holds the first turn back, but not the answer before it.
        p.until = Some(0);
        assert!(!p.stands());
        assert_eq!(p.wake(), Some('g'));
        assert!(p.stands() && p.turn().is_none());
        p.until = Some(1);
        assert!(!p.stands());
        assert_eq!(p.turn().unwrap().fixed[10], 1280);
        p.until = None;
        p.done(b"", FNV);
        // The next turn waits for two calls.
        assert!(p.looks() && !p.looks());
        let file = p.ask(143);
        assert!(p.turn().is_none() && p.looks());
        let text = p.ask(149);
        assert_eq!(p.form(text), Form::Both);
        assert!(p.turn().is_some());
        p.wait(text, 't');
        p.wait(file, 'f');
        assert!(!p.looks());
        assert_eq!((p.wake(), p.wake()), (Some('t'), Some('f')));
        p.own(file, 143, 0, "a/hero.pack\tmark", (200, 3, b"", b""));
        p.done(b"", 7);
        assert!(p.turn().is_none());
        let why = p.why(4).unwrap();
        for part in ["turn 1: the command list differs", "the asset a/hero.pack is not that of the recording", "before turn 2"] {
            assert!(why.contains(part), "{why}");
        }
    }

    #[test]
    fn the_limits_of_the_tape_fit_a_device_that_has_them_all() {
        assert!(within(b"bc 1\nlayers 256", b"layers 2048\nbc 1\nastc 1"));
        assert!(!within(b"bc 1\nlayers 256", b"layers 2048\nbc 0"));
        assert!(!within(b"bc 1", b"layers 2048"));
    }

    #[test]
    fn pixels_move_into_the_boxes_of_the_tape() {
        let sheet = |size: [u32; 2], at: [u32; 4], pen: [f32; 2]| -> Vec<u8> {
            [size[0], size[1], 0, 0, 1, at[0], at[1], at[2], at[3], pen[0].to_bits(), pen[1].to_bits(), 0].iter().flat_map(|w| w.to_le_bytes()).collect()
        };
        // The box of the tape begins 1 pixel to the left and above, and is 1 pixel lower at its end.
        let own = sheet([2, 2], [0, 0, 2, 2], [0.0, 2.0]);
        let taped = sheet([4, 5], [1, 1, 3, 4], [-1.0, 3.0]);
        assert_eq!(fit(&own, &[1, 2, 3, 4], &taped, 1).unwrap(), [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 0, 0, 3, 4, 0, 0, 0, 0]);
        assert_eq!(fit(&own[..19], &[], &taped, 1), None);
    }
}
