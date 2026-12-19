use godot::prelude::*;

mod main_class;

/// Build a Godot Dictionary from key/value Variants (GDScript `{k: v}`).
pub fn gd_dict(items: Vec<(Variant, Variant)>) -> Variant {
	let mut d = Dictionary::new();
	for (k, v) in items {
		d.set(&k, &v);
	}
	d.to_variant()
}

/// GDScript `x is T` placeholder: real type checks need typed values.
pub fn is_type(_v: &Variant, _class: &str) -> bool {
	false
}

/// GDScript `a ** b`.
pub fn gd_pow(a: f64, b: f64) -> f64 {
	a.powf(b)
}

/// GDScript `arr[a:b]` placeholder.
pub fn gd_slice<T: Clone>(arr: &[T], from: usize, to: usize) -> Vec<T> {
	arr[from.min(arr.len())..to.min(arr.len())].to_vec()
}
mod methods_0;
mod methods_1;
mod methods_2;
mod methods_3;
mod methods_4;
mod methods_5;

struct CoasterRustExtension;

#[gdextension]
unsafe impl ExtensionLibrary for CoasterRustExtension {}
