//! The bind group and texture view cache of the replay of command lists (perf-010 P1, P14). The
//! key, invalidation and eviction rules are those of every host (`hostlib/gpu/bindcache.zig`).
//! No GPU call here: the values are dropped by the caller, on the main stack.
//!
//! | Rule | How |
//! | --- | --- |
//! | Key | little-endian: the pipeline id (u32), then per binding in layout order: id (u32), generation (u32), offset (u64), size (u64) |
//! | Generation | 0 for a buffer or a texture; a surface's texture number for a surface |
//! | Bound | `MAX_GROUPS` bind groups and `MAX_VIEWS` views; a full cache drops the entry used longest ago |
//! | A hit | one hash of the key, no allocation |

use std::collections::HashMap;

pub const MAX_GROUPS: usize = 1024;
pub const MAX_VIEWS: usize = 256;

const HEAD: usize = 4;
const BINDING: usize = 24;

/// Start a key in `key`: the pipeline.
pub fn key_start(key: &mut Vec<u8>, pipeline: u32) {
    key.extend_from_slice(&pipeline.to_le_bytes());
}

/// One binding of a key, in the order of the kernel layout.
pub fn key_binding(key: &mut Vec<u8>, id: u32, generation: u32, offset: u64, size: u64) {
    key.extend_from_slice(&id.to_le_bytes());
    key.extend_from_slice(&generation.to_le_bytes());
    key.extend_from_slice(&offset.to_le_bytes());
    key.extend_from_slice(&size.to_le_bytes());
}

/// Whether `id` is the pipeline or a resource of `key`.
fn names(key: &[u8], id: u32) -> bool {
    let id = id.to_le_bytes();
    key.get(..HEAD) == Some(&id[..]) || key.get(HEAD..).is_some_and(|b| b.chunks(BINDING).any(|c| c.get(..4) == Some(&id[..])))
}

struct Group<G> {
    group: G,
    /// The list that used it last and the list that made it.
    used: u64,
    made: u64,
}

struct View<V> {
    view: V,
    used: u64,
}

/// The counts of bind groups made and of dispatches.
#[derive(Clone, Copy, Default, Debug, PartialEq)]
pub struct Counts {
    pub bind_groups_made: u64,
    pub dispatches: u64,
}

pub struct Cache<G, V> {
    groups: HashMap<Vec<u8>, Group<G>>,
    views: HashMap<(u32, u32), View<V>>,
    /// The number of the frame list that is encoded now.
    serial: u64,
    /// The counts of all lists, and of the last one.
    total: Counts,
    list: Counts,
}

impl<G, V> Default for Cache<G, V> {
    fn default() -> Self {
        Cache { groups: HashMap::new(), views: HashMap::new(), serial: 0, total: Counts::default(), list: Counts::default() }
    }
}

/// The key of the entry used longest ago.
fn oldest<K: Clone, E>(map: &HashMap<K, E>, used: impl Fn(&E) -> u64) -> Option<K> {
    map.iter().min_by_key(|(_, e)| used(e)).map(|(k, _)| k.clone())
}

impl<G: Clone, V: Clone> Cache<G, V> {
    /// A new list starts: the counts of it are 0.
    pub fn next_list(&mut self) {
        self.serial += 1;
        self.list = Counts::default();
    }

    /// The bind group of `key`, made with `make` on a miss. Counts one dispatch.
    pub fn group(&mut self, key: &[u8], make: impl FnOnce() -> G) -> G {
        self.total.dispatches += 1;
        self.list.dispatches += 1;
        if let Some(e) = self.groups.get_mut(key) {
            e.used = self.serial;
            return e.group.clone();
        }
        self.total.bind_groups_made += 1;
        self.list.bind_groups_made += 1;
        if self.groups.len() >= MAX_GROUPS {
            if let Some(k) = oldest(&self.groups, |e| e.used) {
                self.groups.remove(&k);
            }
        }
        let group = make();
        self.groups.insert(key.to_vec(), Group { group: group.clone(), used: self.serial, made: self.serial });
        group
    }

    /// The view of resource `id` at `generation`, made with `make` on a miss.
    pub fn view(&mut self, id: u32, generation: u32, make: impl FnOnce() -> V) -> V {
        if let Some(e) = self.views.get_mut(&(id, generation)) {
            e.used = self.serial;
            return e.view.clone();
        }
        if self.views.len() >= MAX_VIEWS {
            if let Some(k) = oldest(&self.views, |e| e.used) {
                self.views.remove(&k);
            }
        }
        let view = make();
        self.views.insert((id, generation), View { view: view.clone(), used: self.serial });
        view
    }

    /// Handle `id` is freed, or its texture is made again: what names it goes, to the caller.
    pub fn evict(&mut self, id: u32) -> (Vec<G>, Vec<V>) {
        let gone: Vec<Vec<u8>> = self.groups.keys().filter(|k| names(k, id)).cloned().collect();
        let groups = gone.iter().filter_map(|k| self.groups.remove(k)).map(|e| e.group).collect();
        let gone: Vec<(u32, u32)> = self.views.keys().filter(|k| k.0 == id).copied().collect();
        let views = gone.iter().filter_map(|k| self.views.remove(k)).map(|e| e.view).collect();
        (groups, views)
    }

    /// The list failed: the bind groups it made may be error objects.
    pub fn drop_made(&mut self) {
        let serial = self.serial;
        self.groups.retain(|_, e| e.made != serial);
    }

    pub fn clear(&mut self) {
        self.groups.clear();
        self.views.clear();
    }

    /// The counts of all lists.
    #[cfg_attr(not(test), allow(dead_code))]
    pub fn total(&self) -> Counts {
        self.total
    }

    /// The bind groups in the cache.
    #[cfg_attr(not(test), allow(dead_code))]
    pub fn cached_groups(&self) -> usize {
        self.groups.len()
    }

    /// The counts of the last list.
    #[cfg_attr(not(test), allow(dead_code))]
    pub fn last_list(&self) -> Counts {
        self.list
    }

    #[cfg(test)]
    pub fn len(&self) -> (usize, usize) {
        (self.groups.len(), self.views.len())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn key(pipeline: u32, bindings: &[(u32, u32, u64, u64)]) -> Vec<u8> {
        let mut k = Vec::new();
        key_start(&mut k, pipeline);
        bindings.iter().for_each(|&(id, g, o, s)| key_binding(&mut k, id, g, o, s));
        k
    }

    fn counts(made: u64, dispatches: u64) -> Counts {
        Counts { bind_groups_made: made, dispatches }
    }

    #[test]
    fn the_same_key_is_made_once_and_each_part_of_the_key_counts() {
        let mut c: Cache<u32, u32> = Cache::default();
        let keys = [key(1, &[(2, 0, 0, 16)]), key(9, &[(2, 0, 0, 16)]), key(1, &[(3, 0, 0, 16)]), key(1, &[(2, 1, 0, 16)]), key(1, &[(2, 0, 256, 16)]), key(1, &[(2, 0, 0, 32)])];
        c.next_list();
        keys.iter().for_each(|k| assert_eq!(c.group(k, || 7), 7));
        assert_eq!(c.last_list(), counts(6, 6));
        c.next_list();
        keys.iter().for_each(|k| assert_eq!(c.group(k, || unreachable!("cached")), 7));
        assert_eq!(c.last_list(), counts(0, 6));
        assert_eq!(c.total(), counts(6, 12));
    }

    #[test]
    fn a_freed_id_takes_its_groups_and_views() {
        let mut c: Cache<u32, u32> = Cache::default();
        c.next_list();
        c.group(&key(1, &[(2, 0, 0, 16), (3, 0, 0, 16)]), || 10);
        c.group(&key(4, &[(5, 0, 0, 16)]), || 11);
        c.view(3, 0, || 20);
        c.view(5, 1, || 21);
        assert_eq!(c.evict(3), (vec![10], vec![20]));
        assert_eq!(c.len(), (1, 1));
        // A pipeline id.
        assert_eq!(c.evict(4).0, vec![11]);
        // A word of an offset or a size is not an id.
        c.group(&key(1, &[(2, 0, 7, 7)]), || 12);
        assert_eq!(c.evict(7).0, Vec::<u32>::new());
    }

    #[test]
    fn a_failed_list_takes_only_what_it_made() {
        let mut c: Cache<u32, u32> = Cache::default();
        c.next_list();
        c.group(&key(1, &[]), || 1);
        c.next_list();
        c.group(&key(1, &[]), || unreachable!("cached"));
        c.group(&key(2, &[]), || 2);
        c.drop_made();
        assert_eq!(c.len(), (1, 0));
        assert_eq!(c.group(&key(2, &[]), || 3), 3);
    }

    #[test]
    fn a_full_cache_drops_the_entry_used_longest_ago() {
        let mut c: Cache<u32, u32> = Cache::default();
        for i in 0..MAX_GROUPS as u32 {
            c.next_list();
            c.group(&key(i, &[]), || i);
        }
        c.next_list();
        c.group(&key(0, &[]), || unreachable!("cached"));
        c.group(&key(9999, &[]), || 0);
        assert_eq!(c.len().0, MAX_GROUPS);
        c.group(&key(0, &[]), || unreachable!("kept: used after entry 1"));
        assert_eq!(c.group(&key(1, &[]), || 77), 77);
        for i in 0..MAX_VIEWS as u32 + 3 {
            c.next_list();
            c.view(i, 0, || i);
        }
        assert_eq!(c.len().1, MAX_VIEWS);
    }
}
