use crate::{Digest, Input, Module};
use telegram_clipboard_pictures::{Bitmap, write_bitmap};

pub struct Driver;

pub enum Output {
    Picture { width: usize, height: usize, pixels: Vec<u8> },
    File(Vec<u8>),
}

impl Module for Driver {
    type Prepared = Input;
    type Output<'a> = Output;

    fn prepare(input: Input) -> Input {
        input
    }

    fn run(input: &Input) -> Result<Option<Output>, String> {
        let [kind, first, second] = input.numbers[..] else { return Err("three numbers".into()) };
        Ok(if kind == 0 {
            Bitmap::new(&input.bytes, first as usize + 1).map(|bitmap| Output::Picture {
                width: bitmap.width,
                height: bitmap.height,
                pixels: bitmap.premultiplied_rgba(),
            })
        } else {
            write_bitmap(first as usize, second as usize, &input.bytes).map(Output::File)
        })
    }

    fn digest(output: &Output, digest: &mut Digest) {
        match output {
            Output::Picture { width, height, pixels } => {
                digest.add(*width as u64);
                digest.add(*height as u64);
                digest.add_bytes(pixels);
            }
            Output::File(bytes) => digest.add_bytes(bytes),
        }
    }
}
