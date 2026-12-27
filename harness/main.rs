mod driver;

use driver::Driver;
use std::ffi::{c_int, c_long};
use std::fs::File;
use std::hint::black_box;
use std::io::{BufReader, LineWriter, Read, Write, stdout};
use std::panic::{AssertUnwindSafe, catch_unwind};

pub struct Input {
    pub name: String,
    pub numbers: Vec<i64>,
    pub bytes: Vec<u8>,
}

/// The same as in Harness.swift. The inputs always come from Swift, so nothing makes them here.
pub trait Module {
    type Prepared;
    type Output<'a>;
    fn prepare(input: Input) -> Self::Prepared;
    /// `Ok(None)` is a refusal. An error is compared by its text.
    fn run(prepared: &Self::Prepared) -> Result<Option<Self::Output<'_>>, String>;
    fn digest(output: &Self::Output<'_>, digest: &mut Digest);
}

pub struct Digest(u64);

impl Digest {
    pub fn add(&mut self, value: u64) {
        self.0 = (self.0 ^ value).wrapping_mul(0x9E37_79B9_7F4A_7C15);
        self.0 ^= self.0 >> 32;
    }

    pub fn add_bytes(&mut self, bytes: &[u8]) {
        self.add(bytes.len() as u64);
        let (words, rest) = bytes.as_chunks::<8>();
        words.iter().for_each(|word| self.add(u64::from_le_bytes(*word)));
        if !rest.is_empty() {
            self.add(rest.iter().rev().fold(0, |word, byte| word << 8 | u64::from(*byte)));
        }
    }
}

struct Reader(BufReader<File>);

impl Reader {
    fn new(path: &str) -> Self {
        Self(BufReader::new(File::open(path).expect("the inputs")))
    }

    fn number(&mut self) -> Option<i64> {
        let mut bytes = [0; 8];
        self.0.read_exact(&mut bytes).ok()?;
        Some(i64::from_le_bytes(bytes))
    }

    fn bytes(&mut self, count: i64) -> Vec<u8> {
        let mut bytes = vec![0; count as usize];
        self.0.read_exact(&mut bytes).expect("a whole input");
        bytes
    }

    fn next(&mut self) -> Option<Input> {
        let length = self.number()?;
        let name = String::from_utf8(self.bytes(length)).expect("a name");
        let count = self.number()?;
        let numbers = (0..count).map(|_| self.number()).collect::<Option<_>>()?;
        let size = self.number()?;
        Some(Input { name, numbers, bytes: self.bytes(size) })
    }
}

#[repr(C)]
struct Time {
    seconds: c_long,
    nanoseconds: c_long,
}

unsafe extern "C" {
    fn clock_gettime(clock: c_int, time: *mut Time) -> c_int;
}

const MONOTONIC: c_int = if cfg!(target_os = "macos") { 6 } else { 1 };
const PROCESS: c_int = if cfg!(target_os = "macos") { 12 } else { 2 };

fn clock(kind: c_int) -> i64 {
    let mut time = Time { seconds: 0, nanoseconds: 0 };
    assert_eq!(unsafe { clock_gettime(kind, &mut time) }, 0);
    time.seconds as i64 * 1_000_000_000 + time.nanoseconds as i64
}

fn peak() -> u64 {
    let status = std::fs::read_to_string("/proc/self/status").unwrap_or_default();
    let line = status.lines().find(|line| line.starts_with("VmHWM"));
    line.and_then(|line| line.split_whitespace().nth(1)?.parse().ok()).unwrap_or(0)
}

fn answer(prepared: &<Driver as Module>::Prepared) -> (u64, char) {
    let mut digest = Digest(0xCBF2_9CE4_8422_2325);
    match Driver::run(prepared) {
        Ok(None) => return (0, '-'),
        Ok(Some(output)) => {
            Driver::digest(&output, &mut digest);
            (digest.0, '+')
        }
        Err(error) => {
            digest.add_bytes(error.as_bytes());
            (digest.0, '!')
        }
    }
}

fn main() {
    let arguments: Vec<String> = std::env::args().collect();
    let mut reader = Reader::new(&arguments[2]);
    let number = |index: usize| arguments[index].parse::<i64>().expect("a number");
    match arguments[1].as_str() {
        "answer" => {
            let mut output = LineWriter::new(stdout());
            let mut index = 0;
            while let Some(input) = reader.next() {
                index += 1;
                if index <= number(3) {
                    continue;
                }
                let prepared = Driver::prepare(input);
                let start = clock(MONOTONIC);
                let (digest, outcome) = catch_unwind(AssertUnwindSafe(|| answer(&prepared))).unwrap_or((0, 'P'));
                writeln!(output, "{digest:x} {outcome} {}", (clock(MONOTONIC) - start) / 1000).expect("written");
            }
        }
        "time" => {
            let prepared = Driver::prepare(reader.next().expect("an input"));
            let (digest, outcome) = answer(&prepared);
            println!("answer {digest:x} {outcome}");
            let measure = |calls: i64| {
                let (wall, cpu) = (clock(MONOTONIC), clock(PROCESS));
                (0..calls).for_each(|_| drop(black_box(Driver::run(black_box(&prepared)))));
                (clock(MONOTONIC) - wall, clock(PROCESS) - cpu)
            };
            let mut calls = 1;
            while measure(calls).0 < number(4) {
                calls *= 2;
            }
            for _ in 0..number(3) {
                let (wall, cpu) = measure(calls);
                println!("sample {calls} {wall} {cpu}");
            }
        }
        "peak" => {
            let prepared = Driver::prepare(reader.next().expect("an input"));
            if cfg!(target_os = "linux") {
                std::fs::write("/proc/self/clear_refs", "5").expect("a new peak");
            }
            let output = (number(3) == 1).then(|| Driver::run(&prepared));
            println!("peak {}", peak());
            drop(black_box(output));
        }
        other => panic!("{other}"),
    }
}
