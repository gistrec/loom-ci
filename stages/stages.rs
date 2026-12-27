use std::sync::atomic::Ordering;
use std::time::Instant;
use telegram_drawn_effects::{Canvas, Picture, Rain, Track, draw_track, math};

fn noise(count: usize) -> Vec<u8> {
    let mut state = 1u64;
    (0..count)
        .map(|_| {
            state = state.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            (state >> 33) as u8
        })
        .collect()
}

fn smooth(side: usize) -> Vec<u8> {
    let turn = std::f64::consts::TAU / side as f64;
    (0..side * side * 4)
        .map(|at| {
            let (x, y) = ((at / 4 % side) as f64 * turn, (at / 4 / side) as f64 * turn);
            (127.5 + 127.0 * ((3.0 * x + (at % 4) as f64).sin() * (5.0 * y).cos())) as u8
        })
        .collect()
}

fn main() {
    let (letters, waves) = (noise(512 * 512 * 4), smooth(256));
    for (width, height) in [(380, 356), (760, 712), (1520, 1424)] {
        let mut rain = Rain::new(Picture::new(512, 512, &letters).unwrap(), Picture::new(256, 256, &waves).unwrap()).unwrap();
        rain.draw(width, height, 0.0).unwrap();
        let mut frame = 100;
        for _ in 0..200 {
            frame += 1;
            rain.draw(width, height, frame as f32 * 0.025).unwrap();
        }
        rain.clock = [0; 3];
        for _ in 0..1000 {
            frame += 1;
            rain.draw(width, height, frame as f32 * 0.025).unwrap();
        }
        let [turn, write, light] = rain.clock.map(|time| time as f64 / 1e6);
        println!("rain {width}x{height}: noise {turn:.0} us, symbols {write:.0} us, light and output {light:.0} us per frame");
    }
    let mut states = vec![[0.0f32; 4]; 242];
    states[0] = [165.0, 3.0, 0.5, 0.0];
    for scale in [1.0, 2.0] {
        for cheap in [false, true] {
            math::CHEAP.store(cheap, Ordering::Relaxed);
            let canvas = || Canvas { width: 330.0, height: 94.0, scale };
            let started = Instant::now();
            for _ in 0..2000 {
                draw_track(&Track { states: &states, color: [0.95; 3], canvas: canvas(), time: 0.6, caption: None }).unwrap();
            }
            println!("track at scale {scale}, {}: {:.0} us", if cheap { "sine replaced by a product" } else { "as it is" }, started.elapsed().as_micros() as f64 / 2000.0);
        }
    }
}
