use crate::{Digest, Input, Module};
use telegram_qr_writer::{Code, Correction};

pub struct Driver;

impl Module for Driver {
    type Prepared = (Vec<u8>, Correction);
    type Output<'a> = Code;

    fn prepare(input: Input) -> Self::Prepared {
        let levels = [Correction::Low, Correction::Medium, Correction::Quartile, Correction::High];
        (input.bytes, levels[input.numbers[0] as usize])
    }

    fn run((bytes, level): &Self::Prepared) -> Result<Option<Code>, String> {
        Ok(Code::from_bytes(bytes, *level))
    }

    fn digest(code: &Code, digest: &mut Digest) {
        let size = code.size();
        digest.add(size as u64);
        let squares: Vec<u8> = (0..size * size).map(|square| code.is_dark(square % size, square / size).into()).collect();
        digest.add_bytes(&squares);
    }
}
