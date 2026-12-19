use godot::prelude::*;

pub mod consts;
pub mod gd;
mod main_class;
mod methods_0;
mod methods_1;
mod methods_2;
mod methods_3;
mod methods_4;
mod methods_5;

pub use consts::*;

struct CoasterRustExtension;

#[gdextension]
unsafe impl ExtensionLibrary for CoasterRustExtension {}
