//! What Nook does, without any of how it looks: a port of `Sources/NookCore`, which stays the reference.
//!
//! Everything here is plain values and sums. Nothing touches the screen, the network or the clock by itself, so all
//! of it is tested on any machine. State files are the same bytes the Swift app writes (see [`json`]).

#![forbid(unsafe_code)]

pub mod arrange;
pub mod awake;
pub mod book;
pub mod clip;
pub mod command;
pub mod date;
pub mod drag;
pub mod first_days;
pub mod flick;
pub mod float;
pub mod fmt;
pub mod geometry;
pub mod gesture;
pub mod home;
pub mod hood;
pub mod json;
pub mod launcher;
pub mod layout;
pub mod lens;
pub mod link;
pub mod marks;
pub mod meeting;
pub mod on_demand;
pub mod people;
pub mod plan;
pub mod plan_sync;
pub mod qr;
pub mod quick;
pub mod search;
pub mod share;
pub mod shelf;
pub mod sky;
pub mod sky_paint;
pub mod speak;
pub mod subtitles;
pub mod sum;
pub mod time;
pub mod timer;
pub mod tray;
pub mod uuid;
pub mod wisdom;

pub use command::Command;
pub use date::{Calendar, Date};
pub use geometry::{Point, Rect, Size};
pub use json::{Loaded, Store};
pub use uuid::Uuid;
