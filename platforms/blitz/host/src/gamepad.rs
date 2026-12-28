//! Gamepads and rumble: `evdev` on Linux, read once for each vsync turn. The slots and their words
//! are those of platforms/web/www/devices.js (`poll`, `padBits`), with the buttons of a gamepad in
//! the order of the browser's standard mapping. Elsewhere there are no gamepads.

/// South, East, West, North, L1, R1, L2, R2, Select, Start, L3, R3, Up, Down, Left, Right, Home.
pub const BUTTONS: usize = 22;
const L2: usize = 6;
const R2: usize = 7;
/// The directions of the sticks: bits 22 to 29, up, down, left, right for each stick.
const STICK_BITS: usize = 22;
const PRESS: f32 = 0.5;
const RELEASE: f32 = 0.4;
pub const SLOTS: usize = 4;

/// One gamepad as it is now.
#[derive(Clone, Default)]
pub struct Pad {
    /// Tells one gamepad from another. A gamepad that comes back with this name gets its old slot.
    pub id: String,
    /// The number of the device, while it stays plugged in.
    pub index: u32,
    pub family: u32,
    pub rumble: bool,
    /// 0 to 1.
    pub buttons: [f32; BUTTONS],
    /// Left x and y, right x and y: -1 to 1, y down.
    pub axes: [f32; 4],
}

/// The family of the USB vendor number: Xbox, PlayStation, Nintendo, Steam, Other.
pub fn family(vendor: u16) -> u32 {
    match vendor {
        0x045e => 0,
        0x054c => 1,
        0x057e => 2,
        0x28de => 3,
        _ => 4,
    }
}

fn past(v: f32, was: bool) -> bool {
    v >= if was { RELEASE } else { PRESS }
}

/// The buttons as bits, with `was` the bits of the last read.
pub fn bits(p: &Pad, was: u32) -> u32 {
    let mut bits = 0;
    for (i, &v) in p.buttons.iter().enumerate() {
        let analog = i == L2 || i == R2;
        if if analog { past(v, was & (1 << i) != 0) } else { v > 0.5 } {
            bits |= 1 << i;
        }
    }
    for stick in 0..2 {
        let (x, y) = (p.axes[2 * stick], p.axes[2 * stick + 1]);
        for (way, v) in [-y, y, -x, x].into_iter().enumerate() {
            let bit = 1 << (STICK_BITS + 4 * stick + way);
            if past(v, was & bit != 0) {
                bits |= bit;
            }
        }
    }
    bits
}

#[derive(Clone, Default)]
pub struct Slot {
    id: Option<String>,
    index: u32,
    pub(crate) generation: u32,
    pub connected: bool,
    pub info: u32,
    pub down: u32,
    pub pressed: u32,
    pub released: u32,
    pub left: u32,
    pub right: u32,
    pub triggers: u32,
    resync: bool,
}

fn i16_of(v: f32) -> u32 {
    (v.clamp(-1.0, 1.0) * 32767.0).round() as i16 as u16 as u32
}

fn u16_of(v: f32) -> u32 {
    (v.clamp(0.0, 1.0) * 65535.0).round() as u32
}

/// A change of a button of slot `pad`.
pub struct Change {
    pub pad: usize,
    pub button: usize,
    pub down: bool,
}

#[derive(Default)]
pub struct Pads {
    pub slots: [Slot; SLOTS],
}

impl Pads {
    fn release(slot: &mut Slot, n: usize, changes: &mut Vec<Change>) {
        Self::changes(n, slot.down, false, changes);
        slot.released |= slot.down;
    }

    fn changes(pad: usize, bits: u32, down: bool, changes: &mut Vec<Change>) {
        changes.extend((0..BUTTONS).filter(|i| bits & (1 << i) != 0).map(|button| Change { pad, button, down }));
    }

    /// The window lost the focus: every button is up, and the next read makes no edge.
    pub fn release_all(&mut self, changes: &mut Vec<Change>) {
        for (n, slot) in self.slots.iter_mut().enumerate() {
            Self::release(slot, n, changes);
            (slot.down, slot.left, slot.right, slot.triggers, slot.resync) = (0, 0, 0, 0, true);
        }
    }

    /// The gamepads of this read.
    pub fn read(&mut self, list: &[Pad], focused: bool, changes: &mut Vec<Change>) {
        let holds = |s: &Slot, p: &Pad| s.connected && s.index == p.index && s.id.as_deref() == Some(&p.id);
        for (n, slot) in self.slots.iter_mut().enumerate() {
            if !slot.connected || list.iter().any(|p| holds(slot, p)) {
                continue;
            }
            Self::release(slot, n, changes);
            slot.connected = false;
            (slot.info, slot.down, slot.left, slot.right, slot.triggers) = (0, 0, 0, 0, 0);
        }
        for p in list {
            let found = self.slots.iter().position(|s| holds(s, p));
            let n = match found {
                Some(n) => n,
                None => {
                    let free = |f: &dyn Fn(&Slot) -> bool| self.slots.iter().position(|s| !s.connected && f(s));
                    let Some(n) = free(&|s| s.id.as_deref() == Some(&p.id)).or_else(|| free(&|s| s.id.is_none())).or_else(|| free(&|_| true)) else { continue };
                    let slot = &mut self.slots[n];
                    if slot.id.as_deref() != Some(&p.id) {
                        slot.generation += 1;
                    }
                    (slot.id, slot.index, slot.connected, slot.down, slot.resync) = (Some(p.id.clone()), p.index, true, 0, false);
                    n
                }
            };
            let slot = &mut self.slots[n];
            slot.info = 1 | (p.family << 1) | (u32::from(p.rumble) << 4) | (slot.generation << 16);
            if !focused {
                slot.resync = true;
                continue;
            }
            let now = bits(p, slot.down);
            // A button that is held when the focus comes back is down, with no press edge.
            if !slot.resync {
                Self::changes(n, now & !slot.down, true, changes);
                Self::changes(n, slot.down & !now, false, changes);
                slot.pressed |= now & !slot.down;
                slot.released |= slot.down & !now;
            }
            (slot.resync, slot.down) = (false, now);
            slot.left = i16_of(p.axes[0]) | (i16_of(p.axes[1]) << 16);
            slot.right = i16_of(p.axes[2]) | (i16_of(p.axes[3]) << 16);
            slot.triggers = u16_of(p.buttons[L2]) | (u16_of(p.buttons[R2]) << 16);
        }
    }

    /// The device number of the gamepad in slot `n`.
    pub fn index_of(&self, n: usize) -> Option<u32> {
        self.slots.get(n).filter(|s| s.connected).map(|s| s.index)
    }
}

pub fn supported() -> bool {
    cfg!(target_os = "linux")
}

#[cfg(target_os = "linux")]
pub use evdev::Devices;

#[cfg(not(target_os = "linux"))]
#[derive(Default)]
pub struct Devices;

#[cfg(not(target_os = "linux"))]
impl Devices {
    pub fn read(&mut self) -> Vec<Pad> {
        Vec::new()
    }
    pub fn rumble(&mut self, _index: u32, _low: f32, _high: f32, _ms: u32) {}
}

#[cfg(target_os = "linux")]
mod evdev {
    use super::{BUTTONS, Pad, family};
    use std::fs::{File, OpenOptions};
    use std::io::Write;
    use std::os::fd::AsRawFd;
    use std::os::unix::fs::OpenOptionsExt;
    use std::time::{Duration, Instant};

    const EV_KEY: u16 = 1;
    const EV_ABS: u16 = 3;
    const EV_FF: u16 = 0x15;
    const FF_RUMBLE: u16 = 0x50;
    const BTN_SOUTH: u16 = 0x130;
    const ABS_X: u16 = 0;
    const ABS_Y: u16 = 1;
    const ABS_Z: u16 = 2;
    const ABS_RX: u16 = 3;
    const ABS_RY: u16 = 4;
    const ABS_RZ: u16 = 5;
    const ABS_HAT0X: u16 = 0x10;
    const ABS_HAT0Y: u16 = 0x11;
    /// The longest effect that Chromium plays.
    const RUMBLE_MAX_MS: u32 = 5000;
    /// How often `/dev/input` is read again for new devices.
    const SCAN: Duration = Duration::from_secs(2);

    #[repr(C)]
    #[derive(Clone, Copy, Default)]
    struct AbsInfo {
        value: i32,
        minimum: i32,
        maximum: i32,
        fuzz: i32,
        flat: i32,
        resolution: i32,
    }

    /// `struct ff_effect` with its rumble member (the union's other members are longer).
    #[repr(C)]
    struct Effect {
        kind: u16,
        id: i16,
        direction: u16,
        trigger: [u16; 2],
        replay_length: u16,
        replay_delay: u16,
        strong: u16,
        weak: u16,
        rest: [u64; 4],
    }

    /// `_IOC(dir, 'E', nr, size)`.
    const fn ioc(dir: u32, nr: u32, size: usize) -> libc::c_ulong {
        ((dir << 30) | ((size as u32) << 16) | ((b'E' as u32) << 8) | nr) as libc::c_ulong
    }

    fn ioctl<T>(f: &File, request: libc::c_ulong, arg: *mut T) -> bool {
        // The request's size is that of `T`.
        unsafe { libc::ioctl(f.as_raw_fd(), request as _, arg) >= 0 }
    }

    fn bit(bits: &[u8], n: u16) -> bool {
        bits.get(usize::from(n / 8)).is_some_and(|b| b & (1 << (n % 8)) != 0)
    }

    struct Device {
        number: u32,
        file: File,
        name: String,
        vendor: u16,
        /// The ranges of the axes that the device has.
        axes: [Option<AbsInfo>; 0x12],
        keys: [u8; 96],
        values: [i32; 0x12],
        rumble: bool,
        effect: i16,
    }

    /// The buttons of the browser's standard mapping by their evdev code. Xbox pads (xpad) report the
    /// buttons X and Y as `BTN_X` and `BTN_Y`, which are the codes of north and west.
    fn button_of(vendor: u16, code: u16) -> Option<usize> {
        let (north, west) = if vendor == 0x045e { (0x134, 0x133) } else { (0x133, 0x134) };
        Some(match code {
            0x130 => 0,
            0x131 => 1,
            c if c == west => 2,
            c if c == north => 3,
            0x136 => 4,
            0x137 => 5,
            0x138 => 6,
            0x139 => 7,
            0x13a => 8,
            0x13b => 9,
            0x13d => 10,
            0x13e => 11,
            0x220 => 12,
            0x221 => 13,
            0x222 => 14,
            0x223 => 15,
            0x13c => 16,
            _ => return None,
        })
    }

    fn unit(a: &AbsInfo, v: i32) -> f32 {
        let span = (a.maximum - a.minimum).max(1) as f32;
        ((v - a.minimum) as f32 / span).clamp(0.0, 1.0)
    }

    fn centred(a: &AbsInfo, v: i32) -> f32 {
        unit(a, v) * 2.0 - 1.0
    }

    /// What the device reports, in the standard mapping. With `ABS_RX` and `ABS_RY` they are the
    /// right stick, and `Z` and `RZ` the triggers. Without them `Z` and `RZ` are the right stick.
    pub(super) fn standard(vendor: u16, has: &dyn Fn(u16) -> Option<(f32, f32)>, pressed: &dyn Fn(u16) -> bool, out: &mut Pad) {
        for code in (0x130..0x13f).chain(0x220..0x224) {
            if let Some(i) = button_of(vendor, code).filter(|&i| i < BUTTONS && pressed(code)) {
                out.buttons[i] = 1.0;
            }
        }
        let signed = |a: u16| has(a).map_or(0.0, |(_, c)| c);
        out.axes[0] = signed(ABS_X);
        out.axes[1] = signed(ABS_Y);
        if has(ABS_RX).is_some() && has(ABS_RY).is_some() {
            out.axes[2] = signed(ABS_RX);
            out.axes[3] = signed(ABS_RY);
            for (axis, i) in [(ABS_Z, 6), (ABS_RZ, 7)] {
                if let Some((u, _)) = has(axis) {
                    out.buttons[i] = out.buttons[i].max(u);
                }
            }
        } else {
            out.axes[2] = signed(ABS_Z);
            out.axes[3] = signed(ABS_RZ);
        }
        // The hat: four buttons.
        for (axis, low, high) in [(ABS_HAT0X, 14, 15), (ABS_HAT0Y, 12, 13)] {
            let v = signed(axis);
            if v < -0.5 {
                out.buttons[low] = 1.0;
            } else if v > 0.5 {
                out.buttons[high] = 1.0;
            }
        }
    }

    impl Device {
        fn open(number: u32) -> Option<Device> {
            let path = format!("/dev/input/event{number}");
            // Read and write for rumble; some devices give read only.
            let open = |write| OpenOptions::new().read(true).write(write).custom_flags(libc::O_NONBLOCK).open(&path);
            let file = open(true).or_else(|_| open(false)).ok()?;
            let mut keys_of = [0u8; 96];
            if !ioctl(&file, ioc(2, 0x20 + u32::from(EV_KEY), keys_of.len()), &mut keys_of) || !bit(&keys_of, BTN_SOUTH) {
                return None;
            }
            let mut id = [0u16; 4];
            ioctl(&file, ioc(2, 0x02, 8), &mut id);
            let mut name = [0u8; 128];
            ioctl(&file, ioc(2, 0x06, name.len()), &mut name);
            let name = String::from_utf8_lossy(name.split(|&b| b == 0).next().unwrap_or(&[])).into_owned();
            let mut abs_of = [0u8; 8];
            ioctl(&file, ioc(2, 0x20 + u32::from(EV_ABS), abs_of.len()), &mut abs_of);
            let mut axes = [None; 0x12];
            let mut values = [0; 0x12];
            for (n, a) in axes.iter_mut().enumerate() {
                let mut info = AbsInfo::default();
                if bit(&abs_of, n as u16) && ioctl(&file, ioc(2, 0x40 + n as u32, size_of::<AbsInfo>()), &mut info) {
                    values[n] = info.value;
                    *a = Some(info);
                }
            }
            let mut ff = [0u8; 16];
            let rumble = ioctl(&file, ioc(2, 0x20 + u32::from(EV_FF), ff.len()), &mut ff) && bit(&ff, FF_RUMBLE);
            Some(Device { number, file, name, vendor: id[1], axes, keys: [0; 96], values, rumble, effect: -1 })
        }

        /// The state of the device. False when it is gone.
        fn poll(&mut self) -> bool {
            let mut keys = [0u8; 96];
            if !ioctl(&self.file, ioc(2, 0x18, keys.len()), &mut keys) {
                return false;
            }
            self.keys = keys;
            for (n, a) in self.axes.iter().enumerate() {
                let mut info = AbsInfo::default();
                if a.is_some() && ioctl(&self.file, ioc(2, 0x40 + n as u32, size_of::<AbsInfo>()), &mut info) {
                    self.values[n] = info.value;
                }
            }
            true
        }

        fn pad(&self) -> Pad {
            let mut p = Pad { id: format!("{:04x} {}", self.vendor, self.name), index: self.number, family: family(self.vendor), rumble: self.rumble, ..Pad::default() };
            let has = |n: u16| self.axes.get(usize::from(n)).copied().flatten().map(|a| (unit(&a, self.values[usize::from(n)]), centred(&a, self.values[usize::from(n)])));
            standard(self.vendor, &has, &|k| bit(&self.keys, k), &mut p);
            p
        }

        fn rumble(&mut self, low: f32, high: f32, ms: u32) {
            let level = |v: f32| (v.clamp(0.0, 1.0) * 65535.0) as u16;
            let ms = ms.min(RUMBLE_MAX_MS);
            let mut e = Effect { kind: FF_RUMBLE, id: self.effect, direction: 0, trigger: [0; 2], replay_length: ms as u16, replay_delay: 0, strong: level(low), weak: level(high), rest: [0; 4] };
            if !ioctl(&self.file, ioc(1, 0x80, size_of::<Effect>()), &mut e) {
                return;
            }
            self.effect = e.id;
            let event = libc::input_event { time: libc::timeval { tv_sec: 0, tv_usec: 0 }, type_: EV_FF, code: e.id as u16, value: i32::from(ms > 0) };
            let bytes = unsafe { std::slice::from_raw_parts((&raw const event).cast::<u8>(), size_of::<libc::input_event>()) };
            let _ = (&self.file).write_all(bytes);
        }
    }

    /// The gamepads of `/dev/input`.
    #[derive(Default)]
    pub struct Devices {
        open: Vec<Device>,
        /// The event numbers that were looked at and are no gamepad.
        other: Vec<u32>,
        scanned: Option<Instant>,
    }

    impl Devices {
        fn scan(&mut self) {
            if self.scanned.is_some_and(|t| t.elapsed() < SCAN) {
                return;
            }
            self.scanned = Some(Instant::now());
            let numbers: Vec<u32> = std::fs::read_dir("/dev/input")
                .into_iter()
                .flatten()
                .flatten()
                .filter_map(|e| e.file_name().to_str()?.strip_prefix("event")?.parse().ok())
                .collect();
            self.other.retain(|n| numbers.contains(n));
            for n in numbers {
                if !self.other.contains(&n) && !self.open.iter().any(|d| d.number == n) {
                    match Device::open(n) {
                        Some(d) => self.open.push(d),
                        None => self.other.push(n),
                    }
                }
            }
        }

        pub fn read(&mut self) -> Vec<Pad> {
            self.scan();
            self.open.retain_mut(Device::poll);
            self.open.iter().map(Device::pad).collect()
        }

        pub fn rumble(&mut self, index: u32, low: f32, high: f32, ms: u32) {
            if let Some(d) = self.open.iter_mut().find(|d| d.number == index && d.rumble) {
                d.rumble(low, high, ms);
            }
        }
    }

    #[cfg(test)]
    mod tests {
        use super::*;

        #[test]
        fn xbox_swaps_x_and_y_and_the_hat_is_buttons() {
            let has = |n: u16| match n {
                ABS_X => Some((1.0, 1.0)),
                ABS_RX | ABS_RY => Some((0.5, 0.0)),
                ABS_Z => Some((1.0, 1.0)),
                ABS_HAT0X => Some((0.0, -1.0)),
                _ => None,
            };
            let mut p = Pad::default();
            standard(0x045e, &has, &|k| k == 0x133 || k == 0x130, &mut p);
            let on: Vec<usize> = (0..BUTTONS).filter(|&i| p.buttons[i] > 0.5).collect();
            assert_eq!(on, [0, 2, 6, 14]);
            assert_eq!(p.axes, [1.0, 0.0, 0.0, 0.0]);
            let mut q = Pad::default();
            standard(0x054c, &|_| None, &|k| k == 0x133, &mut q);
            assert_eq!(q.buttons[3], 1.0);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pad(id: &str, index: u32) -> Pad {
        Pad { id: id.into(), index, family: 1, rumble: true, ..Pad::default() }
    }

    #[test]
    fn slots_generations_edges_and_resync() {
        let mut pads = Pads::default();
        let mut changes = Vec::new();
        let mut a = pad("a", 3);
        a.buttons[0] = 1.0;
        a.axes = [1.0, -1.0, 0.0, 0.25];
        pads.read(&[a.clone()], true, &mut changes);
        let s = &pads.slots[0];
        assert_eq!(s.info, 1 | (1 << 1) | 16 | (1 << 16));
        assert_eq!((s.down, s.pressed), (s.down & (1 | 1 << 22 | 1 << 25), s.down));
        assert_eq!(s.left, 0x8001_7fff);
        assert_eq!(s.right, 0x2000_0000);
        assert_eq!(changes.len(), 1);
        // Gone: its buttons are released, and it gets its slot again with the same generation.
        pads.slots[0].pressed = 0;
        pads.read(&[], true, &mut changes);
        assert_eq!((pads.slots[0].info, pads.slots[0].released & 1), (0, 1));
        pads.read(&[pad("b", 1)], true, &mut changes);
        pads.read(&[pad("b", 1), a.clone()], true, &mut changes);
        // "b" takes a slot that no gamepad had, and "a" its old one.
        assert_eq!((pads.slots[0].info >> 16, pads.slots[1].info >> 16), (1, 1));
        // After a lost focus, a held button is down with no press edge.
        pads.release_all(&mut changes);
        pads.slots[0].pressed = 0;
        pads.read(&[a], true, &mut changes);
        assert_eq!((pads.slots[0].down & 1, pads.slots[0].pressed), (1, 0));
        // Another gamepad in a used slot gets a new generation.
        for (slot, id) in ["c", "d", "e", "f"].iter().enumerate() {
            pads.read(&[], true, &mut changes);
            pads.read(&[pad(id, slot as u32)], true, &mut changes);
        }
        assert!(pads.slots.iter().any(|s| s.info >> 16 >= 2));
    }

    #[test]
    fn an_analog_trigger_presses_at_half_and_releases_below_two_fifths() {
        let mut p = pad("a", 0);
        p.buttons[R2] = 0.45;
        assert_eq!(bits(&p, 0), 0);
        assert_eq!(bits(&p, 1 << R2), 1 << R2);
        p.buttons[R2] = 0.39;
        assert_eq!(bits(&p, 1 << R2), 0);
    }
}
