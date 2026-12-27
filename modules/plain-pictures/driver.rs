use crate::{Digest, Input, Module};
use telegram_plain_pictures::{NetpbmPicture, RadiancePicture, Size};

pub struct Driver;

fn shrink(input: &[u8], from: Size, output: &mut [u8], to: Size) -> bool {
    for (index, pixel) in output.chunks_exact_mut(4).enumerate() {
        let (x, y) = (index % to.width * from.width / to.width, index / to.width * from.height / to.height);
        pixel.copy_from_slice(&input[(y * from.width + x) * 4..][..4]);
    }
    true
}

impl Module for Driver {
    type Prepared = Input;
    type Output<'a> = (usize, usize, Vec<u8>);

    fn prepare(input: Input) -> Input {
        input
    }

    fn run(input: &Input) -> Result<Option<Self::Output<'_>>, String> {
        let target = Size { width: input.numbers[0] as usize, height: input.numbers[1] as usize };
        Ok(if RadiancePicture::matches(&input.bytes) {
            RadiancePicture::new(&input.bytes).and_then(|picture| {
                let pixels = picture.premultiplied_bgra(target, &|| false, &shrink)?;
                Some((picture.width, picture.height, pixels))
            })
        } else {
            NetpbmPicture::new(&input.bytes).and_then(|picture| {
                let pixels = picture.premultiplied_bgra(target, &|| false, &shrink)?;
                Some((picture.width, picture.height, pixels))
            })
        })
    }

    fn digest(output: &Self::Output<'_>, digest: &mut Digest) {
        digest.add(output.0 as u64);
        digest.add(output.1 as u64);
        digest.add_bytes(&output.2);
    }
}
