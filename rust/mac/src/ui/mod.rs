//! A small way to say what a page looks like and have Core Animation show it: a tree of [`Node`]s is laid out here, then
//! matched onto the layers already on screen. Nothing runs per frame, and nothing is drawn on the GPU by the app.

pub mod board;
pub mod canvas;
pub mod menu;
pub mod motion;
pub mod node;
pub mod sky;
pub mod text;

pub use canvas::Canvas;
pub use node::*;
