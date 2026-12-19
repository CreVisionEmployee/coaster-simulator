use godot::prelude::*;
use crate::gd::*;

pub fn QUAT_BONE_MAP() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn QUAT_HAIR() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn PLATFORM_Y() -> V { V::from(3.2f64) }
pub fn CAR_OFFSETS() -> V { V::array(vec![V::from(6.0), V::from(3.6), V::from(1.2), V::from(-1.2), V::from(-3.6), V::from(-6.0)]) }
pub fn SEAT_X() -> V { V::array(vec![V::from(-0.36), V::from(0.36)]) }
pub fn BAR_CLOSED() -> V { V::from(0.0f64) }
pub fn BAR_OPEN() -> V { V::from(-1.05f64) }
pub fn BAR_TOOTH() -> V { V::from(0.105f64) }
pub fn BIKE_POS() -> V { V::from(Vector3::new(gd_f32(10.95), gd_f32(PLATFORM_Y()), gd_f32(2.6))) }
pub fn LIFT_SPEED() -> V { V::from(2.0f64) }
pub fn MASH_WINDOW() -> V { V::from(0.45f64) }
pub fn GOODS_CATALOG() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn UNLATCH_CHANCE() -> V { V::from(0.30f64) }
pub fn UNLATCH_ANGLE() -> V { V::from(-0.30f64) }
pub fn PREFAB_PRICES() -> V { V::array(vec![V::from(0), V::from(4500), V::from(6500), V::from(14000), V::from(30000), V::from(60000)]) }
pub fn PREFAB_GIMMICKS() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn DECOR_LV_PRICES() -> V { V::array(vec![V::from(1000), V::from(2500), V::from(5000)]) }
pub fn CAR_COLORS() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn CAR_COLOR_NAMES() -> V { V::array(vec![V::from("木肌"), V::from("赤"), V::from("青"), V::from("緑"), V::from("黄"), V::from("紫"), V::from("桃"), V::from("白")]) }
pub fn NAME_PRESETS() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn C2_OFFSET() -> V { V::from(Vector3::new(gd_f32(56), gd_f32(0), gd_f32(-20))) }
pub fn STAFF_POSTS() -> V { V::array(vec![V::from("operator"), V::from("guide"), V::from("complaint"), V::from("cleaning"), V::from("shop"), V::from("maintenance")]) }
pub fn STAFF_POST_NAMES() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn STAFF_WAGES() -> V { gd_dict(vec![(V::from(1), V::from(150)), (V::from(2), V::from(250)), (V::from(3), V::from(400))]) }
pub fn GIMMICK_DEFS() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn TERRAIN_X0() -> V { V::from(-26.0f64) }
pub fn TERRAIN_Z0() -> V { V::from(-42.0f64) }
pub fn TERRAIN_CELL() -> V { V::from(2.0f64) }
pub fn TERRAIN_NX() -> V { V::from(53i64) }
pub fn TERRAIN_NZ() -> V { V::from(36i64) }
pub fn PERSONALITIES() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn REP_THRESHOLDS() -> V { V::array(vec![V::from(0), V::from(80), V::from(220), V::from(420), V::from(700), V::from(1100), V::from(1650), V::from(2300), V::from(3100), V::from(4000)]) }
pub fn PACE_PRICE_MULT() -> V { V::from(17i64) }
pub fn REP_PACE() -> V { V::from(0.15f64) }
pub fn CAR_NOTCH_SILL_Y() -> V { V::from(-0.26f64) }
pub fn CAR_NOTCH_Z() -> V { V::from(0.32f64) }
pub fn CAR_NOTCH_HALF() -> V { V::from(0.36f64) }
pub fn PANEL_POS() -> V { V::from(Vector3::new(gd_f32(8.6), gd_f32(PLATFORM_Y()), gd_f32(2.6))) }
pub fn MERGE_QUEUE_D() -> V { V::from(44.1f64) }
pub fn MERGE_FASTPASS_D() -> V { V::from(14.0f64) }
pub fn GROUND_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn FOLIAGE_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn PALM_FROND_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn BARK_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn BAMBOO_ROPE_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn LEATHER_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn RUBBER_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn PLASTIC_GLASS_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn WOOD_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn STONE_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn MOSS_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn ROCK_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn ROOF_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn CANVAS_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn AWNING_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn FLAG_CLOTH_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn PERSON_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn HAND_ITEM_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn FLOWER_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn WATER_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn WATER_FALL_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn FLAME_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn SNOW_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn DEADWOOD_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn MUSHROOM_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn PROP_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn CAN_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn LAMPSHADE_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn BULB_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn MAP_PANEL_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn FACADE_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn METAL_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn PAINT_GENTLE_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn CANOPY_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn PAINTED_WOOD_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn LINE_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn CONCRETE_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn CLOUD_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn SKY_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn HORIZON_SHADER() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn OSS_TREES() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn GATE_Z() -> V { V::from(1.05f64) }
pub fn GATE_HALF() -> V { V::from(0.75f64) }
pub fn STAFF_POST_POS() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn STAFF_NAMES() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn RB_FEMALE() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn RB_MALE() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn SECOND_COASTER_COST() -> V { V::from(4500i64) }
pub fn EDITOR_PARTS() -> V { V::nil() } // TODO: const value was multiline in GDScript
pub fn AUDIO_RATE() -> V { V::from(22050i64) }
pub fn BGM_RATE() -> V { V::from(14000i64) }
pub fn BGM_NAMES_JA() -> V { V::array(vec![V::from("朝の園路"), V::from("遺跡の昼下がり"), V::from("夕方の観覧車")]) }
pub fn BGM_NAMES_EN() -> V { V::array(vec![V::from("Morning Path"), V::from("Ruins Afternoon"), V::from("Evening Ferris Wheel")]) }
pub fn STICK_RADIUS() -> V { V::from(84.0f64) }
pub fn STICK_KNOB_TRAVEL() -> V { V::from(56.0f64) }
