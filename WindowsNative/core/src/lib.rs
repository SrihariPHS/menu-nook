//! Nook's behaviour on Windows, without any Windows: parsing, search, timers, plans and the clipboard model.
//! Ported from the Mac's NookCore so both answer the same way, and tested on any machine.

pub mod clip;
pub mod command;
pub mod fmt;
pub mod link;
pub mod plan;
pub mod search;
pub mod sum;
pub mod time;
pub mod timer;
pub mod session;
pub mod island;
