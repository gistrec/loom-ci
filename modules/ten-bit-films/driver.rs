use crate::{Digest, Input, Module};
use telegram_frame_pixels::eight_bits_into;

pub struct Driver;

impl Module for Driver {
    type Prepared = Option<Vec<Vec<u8>>>;
    type Output<'a> = Vec<u8>;

    fn prepare(input: Input) -> Self::Prepared {
        let Input { numbers, bytes, .. } = input;
        let [width, height] = numbers[..] else { return Some(vec![bytes]) };
        let light = (width * height * 2) as usize;
        let colors = ((width + 1) / 2 * 2 * ((height + 1) / 2) * 2) as usize;
        (bytes.len() == light + colors).then(|| vec![bytes[..light].to_vec(), bytes[light..].to_vec()])
    }

    fn run(planes: &Self::Prepared) -> Result<Option<Vec<u8>>, String> {
        let Some(planes) = planes else { return Ok(None) };
        let mut bytes = vec![0; planes.iter().map(|part| part.len() / 2).sum()];
        let mut rest = &mut bytes[..];
        for part in planes {
            let (output, after) = rest.split_at_mut(part.len() / 2);
            if !eight_bits_into(part, output) {
                return Ok(None);
            }
            rest = after;
        }
        Ok(Some(bytes))
    }

    fn digest(output: &Vec<u8>, digest: &mut Digest) {
        digest.add_bytes(output);
    }
}
