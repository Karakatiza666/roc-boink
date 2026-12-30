//! Core `Notify` on the desktop (`Io.call!` kinds 180 to 182, `packages/core/Notify.roc`): the
//! text of a post, and the posts that wait for their time. A desktop notification has a title and
//! a body (the kind 46 path): no subtitle, no sound, no actions, no click. A post with `at` waits
//! here while the app runs; at the exit it is dropped.

/// The fields of a kind 180 text that a desktop notification uses.
#[derive(Debug, PartialEq)]
pub struct Post<'a> {
    pub id: &'a str,
    pub title: &'a str,
    pub body: &'a str,
    /// Ms since the epoch; 0: now.
    pub at_ms: i64,
    pub has_actions: bool,
}

/// None when `text` is not the NUL-separated id, title, subtitle, body, `at`, sound, actions.
pub fn parse(text: &str) -> Option<Post<'_>> {
    let mut it = text.split('\0');
    let id = it.next()?;
    let title = it.next()?;
    it.next()?; // subtitle
    let body = it.next()?;
    let at_ms = it.next()?.parse().ok()?;
    it.next()?; // sound
    Some(Post { id, title, body, at_ms, has_actions: it.next().is_some() })
}

#[derive(Debug, PartialEq)]
pub struct Waiting {
    pub id: String,
    pub title: String,
    pub body: String,
    /// The time on the scheduler's clock (ns).
    pub due: u64,
}

/// The posts that wait for their time, at most one per id.
#[derive(Default)]
pub struct Schedule(Vec<Waiting>);

impl Schedule {
    /// Replaces a waiting post of the same id.
    pub fn put(&mut self, post: &Post, due: u64) {
        self.remove(post.id);
        self.0.push(Waiting { id: post.id.into(), title: post.title.into(), body: post.body.into(), due });
    }

    pub fn remove(&mut self, id: &str) {
        self.0.retain(|w| w.id != id);
    }

    pub fn clear(&mut self) {
        self.0.clear();
    }

    /// The time of the first waiting post.
    pub fn next(&self) -> Option<u64> {
        self.0.iter().map(|w| w.due).min()
    }

    /// The first post due at `now`, removed.
    pub fn take_due(&mut self, now: u64) -> Option<Waiting> {
        let (k, _) = self.0.iter().enumerate().filter(|(_, w)| w.due <= now).min_by_key(|(_, w)| w.due)?;
        Some(self.0.remove(k))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn post(id: &'static str, title: &'static str) -> Post<'static> {
        Post { id, title, body: "", at_ms: 0, has_actions: false }
    }

    #[test]
    fn notify_post_text_gives_the_title_body_time_and_actions() {
        let full = parse("a\0T\0S\0B\x005\x001\0x\0X");
        assert_eq!(full, Some(Post { id: "a", title: "T", body: "B", at_ms: 5, has_actions: true }));
        assert_eq!(parse("a\0T\0\0\x000\x000"), Some(post("a", "T")));
        for bad in ["", "a", "a\0T\0S\0B\x005", "a\0T\0S\0B\0soon\x000"] {
            assert_eq!(parse(bad), None, "{bad:?}");
        }
    }

    #[test]
    fn notify_schedule_replaces_by_id_cancels_and_gives_due_posts_in_time_order() {
        let mut s = Schedule::default();
        assert_eq!(s.next(), None);
        s.put(&post("a", "old"), 10);
        s.put(&post("b", "B"), 20);
        s.put(&post("c", "C"), 5);
        s.put(&post("a", "new"), 30);
        s.remove("none");
        s.remove("c");
        assert_eq!(s.next(), Some(20));
        assert_eq!(s.take_due(19), None);
        assert_eq!(s.take_due(30).map(|w| w.title), Some("B".into()));
        assert_eq!(s.take_due(30).map(|w| w.title), Some("new".into()));
        assert_eq!(s.take_due(30), None);
    }
}
