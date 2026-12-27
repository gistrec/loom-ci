use std::cell::{Cell, RefCell};

use crate::{Digest, Input, Module};

#[path = "../../crate/rust/drawn-effects/src/button.rs"]
mod button;
#[path = "../../crate/rust/drawn-effects/src/grains.rs"]
mod grains;
#[path = "../../crate/rust/drawn-effects/src/picture.rs"]
mod picture;
#[path = "../../crate/rust/drawn-effects/src/rain.rs"]
mod rain;
#[path = "../../crate/rust/drawn-effects/src/shade.rs"]
mod shade;

/// In place of src/math.rs of the crate, for the recorded inputs: see driver.swift.
mod math {
    pub fn sin(x: f32) -> f32 {
        f64::from(x).sin() as f32
    }

    pub fn cos(x: f32) -> f32 {
        f64::from(x).cos() as f32
    }
}

mod rounded {
    pub use super::button::{Caption, Track, draw_track};
    pub use super::grains::{Dust, draw_grains};
    pub use super::picture::Picture;
    pub use super::rain::Rain;
    pub use super::shade::Canvas;
}

pub struct Shown {
    place: [usize; 2],
    size: [usize; 2],
    pixels: Vec<u8>,
}

fn bounded(value: f32, low: f32, high: f32) -> f32 {
    if value.is_finite() && value >= low && value <= high { value } else { 0.0 }
}

macro_rules! drawing {
    ($name:ident, $($of:tt)+) => {
        mod $name {
            use super::*;
            use $($of)+::{Canvas, Caption, Dust, Picture, Rain, Track, draw_grains, draw_track};

            pub enum Prepared {
                Rain { numbers: Vec<i64>, bytes: Vec<u8>, used: Option<RefCell<Rain>>, turn: Cell<i64> },
                Button { numbers: Vec<i64>, states: Vec<[f32; 4]>, caption: Vec<u8>, grains: Vec<[f32; 8]> },
                Refused,
            }

            fn textures(numbers: &[i64], bytes: &[u8]) -> Option<Rain> {
                let (symbols, noise) = (numbers[1] as usize, numbers[2] as usize);
                let (letters, waves) = bytes.split_at(symbols * symbols * 4);
                Rain::new(Picture::new(symbols, symbols, letters)?, Picture::new(noise, noise, waves)?)
            }

            pub fn prepare(numbers: Vec<i64>, bytes: Vec<u8>) -> Prepared {
                if numbers[0] < 2 {
                    if bytes.len() as i64 != (numbers[1] * numbers[1] + numbers[2] * numbers[2]) * 4 {
                        return Prepared::Refused;
                    }
                    let used = if numbers[0] == 1 { textures(&numbers, &bytes) } else { None };
                    let used = used.map(|mut rain| {
                        rain.draw(numbers[3] as usize, numbers[4] as usize, 0.0);
                        RefCell::new(rain)
                    });
                    return Prepared::Rain { numbers, bytes, used, turn: Cell::new(0) };
                }
                let start = 242 * 16;
                let end = start + (numbers[4] * numbers[5] * 4) as usize;
                if bytes.len() < end || !(bytes.len() - end).is_multiple_of(32) {
                    return Prepared::Refused;
                }
                let floats = |bytes: &[u8]| -> Vec<f32> { bytes.as_chunks().0.iter().map(|value| f32::from_le_bytes(*value)).collect() };
                let states = floats(&bytes[..start]).as_chunks::<4>().0.iter().map(|state| {
                    let [x, y, z, w] = state.map(|value| bounded(value, -10_000.0, 10_000.0));
                    [x, y, z, bounded(w, 0.0, 1.0)]
                }).collect();
                let grains = floats(&bytes[end..]).as_chunks::<8>().0.iter().map(|grain| {
                    let [x, y, radius, alpha, shade, ..] = *grain;
                    [bounded(x, -10_000.0, 10_000.0), bounded(y, -10_000.0, 10_000.0), bounded(radius, -1.0, 50.0), bounded(alpha, -1.0, 1.0), bounded(shade, 0.0, 1.0), 0.0, 0.0, 0.0]
                }).collect();
                Prepared::Button { numbers, states, caption: bytes[start..end].to_vec(), grains }
            }

            pub fn run(prepared: &Prepared) -> Option<Vec<Shown>> {
                match prepared {
                    Prepared::Refused => None,
                    Prepared::Rain { numbers, bytes, used, turn } => {
                        let draw = |rain: &mut Rain| {
                            (0..numbers[6]).map(|_| {
                                let frame = numbers[5] + turn.replace(turn.get() + 1);
                                let image = rain.draw(numbers[3] as usize, numbers[4] as usize, frame as f32 * 0.025)?;
                                Some(Shown { place: [0; 2], size: [image.width, image.height], pixels: image.pixels })
                            }).collect::<Option<Vec<_>>>()
                        };
                        if let Some(used) = used {
                            return draw(&mut used.borrow_mut());
                        }
                        let images = textures(numbers, bytes).and_then(|mut rain| draw(&mut rain));
                        turn.set(0);
                        images
                    }
                    Prepared::Button { numbers, states, caption, grains } => {
                        let (width, height) = (numbers[2] as f32, numbers[3] as f32);
                        let (scale, level) = (numbers[1] as f32 / 4.0, numbers[6] as f32 / 100.0);
                        let color = [level, level * 0.9, level * 0.8];
                        let mut images = Vec::new();
                        if numbers[0] != 3 {
                            let picture = Picture::new(numbers[4] as usize, numbers[5] as usize, caption);
                            let caption = picture.map(|picture| Caption { picture, left: width / 4.0, bottom: height / 3.0, width: width / 2.0, height: height / 2.0 });
                            let canvas = Canvas { width, height: height + 48.0, scale };
                            let track = draw_track(&Track { states, color, canvas, time: numbers[7] as f32 / 100.0, caption })?;
                            images.push(Shown { place: [0; 2], size: [track.width, track.height], pixels: track.pixels });
                        }
                        if numbers[0] != 2 {
                            let canvas = Canvas { width: width + 40.0, height: height + 90.0, scale };
                            let dust = draw_grains(&Dust { grains, background: level, canvas, origin: [20.0; 2] });
                            images.extend(dust.map(|dust| Shown { place: [dust.left, dust.top], size: [dust.image.width, dust.image.height], pixels: dust.image.pixels }));
                        }
                        Some(images)
                    }
                }
            }
        }
    };
}

drawing!(system, telegram_drawn_effects);
drawing!(recorded, super::rounded);

pub struct Driver;

pub enum Prepared {
    System(system::Prepared),
    Rounded(recorded::Prepared),
}

impl Module for Driver {
    type Prepared = Prepared;
    type Output<'a> = Vec<Shown>;

    fn prepare(input: Input) -> Prepared {
        let Input { numbers, bytes, .. } = input;
        if numbers.last() == Some(&1) { Prepared::Rounded(recorded::prepare(numbers, bytes)) } else { Prepared::System(system::prepare(numbers, bytes)) }
    }

    fn run(prepared: &Prepared) -> Result<Option<Vec<Shown>>, String> {
        Ok(match prepared {
            Prepared::System(prepared) => system::run(prepared),
            Prepared::Rounded(prepared) => recorded::run(prepared),
        })
    }

    fn digest(output: &Vec<Shown>, digest: &mut Digest) {
        digest.add(output.len() as u64);
        for Shown { place: [left, top], size: [width, height], pixels } in output {
            [*left, *top, *width, *height].iter().for_each(|value| digest.add(*value as u64));
            digest.add_bytes(pixels);
        }
    }
}
