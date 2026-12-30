use std::sync::Mutex;

/// One counter for the application's authenticated outgoing connections.
/// Serialize notifications so concurrent changes reach the UI in order.
pub(crate) struct Outgoing {
    active: Mutex<usize>,
    publish: fn(usize, Option<&str>),
}

/// The I/O loop owns this guard. Multiple displays and tabs can share a loop.
#[must_use]
pub(crate) struct Session<'a>(&'a Outgoing);

impl Outgoing {
    pub(crate) const fn new(publish: fn(usize, Option<&str>)) -> Self {
        Self {
            active: Mutex::new(0),
            publish,
        }
    }

    pub(crate) fn start(&self, peer: &str) -> Session<'_> {
        let mut active = self.active.lock().unwrap();
        *active += 1;
        (self.publish)(*active, Some(peer));
        Session(self)
    }
}

impl Drop for Session<'_> {
    fn drop(&mut self) {
        let mut active = self.0.active.lock().unwrap();
        *active -= 1;
        (self.0.publish)(*active, None);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn overlapping_sessions_report_the_peer_only_on_login() {
        static EVENTS: Mutex<Vec<(usize, Option<String>)>> = Mutex::new(Vec::new());
        let outgoing = Outgoing::new(|count, peer| {
            EVENTS
                .lock()
                .unwrap()
                .push((count, peer.map(str::to_owned)));
        });
        let first = outgoing.start("one");
        let second = outgoing.start("two");
        drop(first);
        drop(second);
        assert_eq!(
            *EVENTS.lock().unwrap(),
            [
                (1, Some("one".into())),
                (2, Some("two".into())),
                (1, None),
                (0, None)
            ]
        );
    }
}
