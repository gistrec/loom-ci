use crate::{Digest, Input, Module};

pub struct Driver;

impl Module for Driver {
    type Prepared = Vec<u8>;
    type Output<'a> = Vec<u8>;

    fn prepare(input: Input) -> Vec<u8> {
        input.bytes
    }

    fn run(bytes: &Vec<u8>) -> Result<Option<Vec<u8>>, String> {
        Ok(Some(bytes.iter().map(|byte| byte ^ 1).collect()))
    }

    fn digest(bytes: &Vec<u8>, digest: &mut Digest) {
        digest.add_bytes(bytes);
    }
}
