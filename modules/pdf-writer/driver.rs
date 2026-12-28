use crate::{Digest, Input, Module};
use std::borrow::Cow;
use std::collections::HashMap;
use telegram_pdf_writer::{Alignment, FontFile, Host, Layout, Run, Style, document};

pub struct Driver;

pub struct Prepared {
    text: String,
    runs: Vec<Run>,
    layout: Layout,
    fonts: Vec<(Vec<u8>, bool)>,
    compositions: HashMap<String, String>,
    others: i64,
    stores: bool,
}

struct Files<'a>(&'a Prepared);

impl<'a> Host<'a> for Files<'a> {
    fn font_file(&mut self, font: usize) -> Option<usize> {
        (font / 8).checked_sub(1)
    }

    fn plain_font_file(&mut self, font: usize) -> Option<usize> {
        Some(usize::from(font & 4 != 0))
    }

    fn font_file_containing(&mut self, character: char, _: usize) -> Option<usize> {
        let (value, others) = (u32::from(character), self.0.others);
        (others > 0 && value % 7 != 6).then(|| (value % 3) as usize % others as usize)
    }

    fn open(&mut self, file: usize) -> Option<FontFile<'a>> {
        self.0.fonts.get(file).map(|(bytes, is_slanted)| FontFile { bytes, face: 0, is_slanted: *is_slanted })
    }

    fn composed(&mut self, letter: &str) -> String {
        self.0.compositions.get(letter).map_or(letter, String::as_str).to_owned()
    }

    fn compressed(&mut self, bytes: &[u8]) -> Vec<u8> {
        if self.0.stores { telegram_pdf_writer::stored(bytes) } else { deflate::zlib(bytes) }
    }
}

fn color(value: i64) -> Option<[f64; 3]> {
    (value >= 0).then(|| [16, 8, 0].map(|shift| (value >> shift & 255) as f64 / 255.0))
}

impl Module for Driver {
    type Prepared = Prepared;
    type Output<'a> = Vec<u8>;

    fn prepare(input: Input) -> Prepared {
        let (numbers, mut rest) = (&input.numbers, &input.bytes[..]);
        let count = numbers[7] as usize;
        let mut place = 10;
        let mut parts = |count: usize, skipped: usize| {
            let sizes = &numbers[place..place + count];
            place += count + skipped;
            let mut found = Vec::with_capacity(count);
            for &size in sizes {
                let (part, next) = rest.split_at(rest.len().min(size as usize));
                found.push(part);
                rest = next;
            }
            found
        };
        let fonts = parts(count, count).into_iter().zip(&numbers[10 + count..]);
        let fonts = fonts.map(|(font, &slanted)| (font.to_vec(), slanted == 1)).collect();
        let pairs = parts(numbers[9] as usize, 0);
        let mut compositions = HashMap::new();
        for pair in pairs.chunks_exact(2) {
            let [letter, form] = [pair[0], pair[1]].map(|part| String::from_utf8_lossy(part).into_owned());
            compositions.entry(letter).or_insert(form);
        }
        let text = match String::from_utf8_lossy(rest) {
            Cow::Borrowed(text) => text.to_owned(),
            Cow::Owned(text) => text,
        };
        let length = text.encode_utf16().count();
        let (mut start, mut runs) = (0, Vec::new());
        while start < length {
            let values = &numbers[place..place + 9];
            let is_last = place + 18 > numbers.len();
            let units = if is_last { length - start } else { (values[0] as usize).min(length - start) };
            if units > 0 {
                start += units;
                let flags = values[3];
                let style = Style {
                    font: ((values[1] + 1) * 8 + (flags & 1) + (flags >> 2 & 2) + (flags >> 2 & 4)) as usize,
                    size: values[2] as f64 / 100.0,
                    is_italic: flags & 1 != 0,
                    color: color(values[4]).unwrap_or_default(),
                    background: color(values[5]),
                    is_underlined: flags & 2 != 0,
                    is_struck: flags & 4 != 0,
                    rise: values[6] as f64 / 100.0,
                    kern: values[7] as f64 / 100.0,
                    alignment: [Alignment::Leading, Alignment::Center, Alignment::Trailing][values[8] as usize],
                };
                runs.push(Run { end: start, style });
            }
            if !is_last {
                place += 9;
            }
        }
        let hundredths = |index: usize| numbers[index] as f64 / 100.0;
        let layout = Layout {
            width: hundredths(1),
            height: hundredths(2),
            margin: hundredths(3),
            maximum_pages: numbers[4] as usize,
            maximum_bytes: numbers[5] as usize,
        };
        Prepared { text, runs, layout, fonts, compositions, others: numbers[6], stores: numbers[0] == 1 }
    }

    fn run(input: &Prepared) -> Result<Option<Vec<u8>>, String> {
        Ok(document(&input.text, &input.runs, &input.layout, &mut Files(input)))
    }

    fn digest(output: &Vec<u8>, digest: &mut Digest) {
        digest.add_bytes(output);
    }
}

mod deflate {
    use std::cmp::Reverse;

    const WINDOW: usize = 32_768;
    const SEGMENT: usize = 65_535;
    const CODE_ORDER: [usize; 19] = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];

    #[derive(Clone, Copy)]
    struct Match {
        literals: u32,
        length: u16,
        distance: u16,
    }

    #[derive(Default)]
    struct Bits {
        output: Vec<u8>,
        bits: u64,
        count: u32,
    }

    impl Bits {
        #[inline]
        fn put(&mut self, value: u64, count: u32) {
            self.bits |= value << self.count;
            self.count += count;
            if self.count >= 32 {
                self.output.extend_from_slice(&(self.bits as u32).to_le_bytes());
                self.bits >>= 32;
                self.count -= 32;
            }
        }

        fn align(&mut self) {
            let count = self.count.div_ceil(8) as usize;
            self.output.extend_from_slice(&self.bits.to_le_bytes()[..count]);
            (self.bits, self.count) = (0, 0);
        }
    }

    pub fn zlib(input: &[u8]) -> Vec<u8> {
        let mut bits = Bits { output: Vec::with_capacity(input.len() / 3 + 64), ..Bits::default() };
        bits.output.extend_from_slice(&[0x78, 1]);
        let (mut heads, mut matches) = (vec![0u32; 1 << 15], Vec::new());
        let mut start = 0;
        loop {
            let end = input.len().min(start + SEGMENT);
            block(input, start, end, &mut heads, &mut matches, &mut bits);
            start = end;
            if end == input.len() {
                break;
            }
        }
        bits.align();
        bits.output.extend_from_slice(&checksum(input).to_be_bytes());
        bits.output
    }

    fn checksum(bytes: &[u8]) -> u32 {
        let (mut low, mut high) = (1u32, 0u32);
        for part in bytes.chunks(5_552) {
            for &byte in part {
                low += u32::from(byte);
                high += low;
            }
            low %= 65_521;
            high %= 65_521;
        }
        high << 16 | low
    }

    fn store(input: &[u8], is_last: bool, bits: &mut Bits) {
        bits.put(u64::from(is_last), 3);
        bits.align();
        let length = input.len() as u16;
        bits.output.extend_from_slice(&length.to_le_bytes());
        bits.output.extend_from_slice(&(!length).to_le_bytes());
        bits.output.extend_from_slice(input);
    }

    fn block(input: &[u8], start: usize, end: usize, heads: &mut [u32], matches: &mut Vec<Match>, bits: &mut Bits) {
        let is_last = end == input.len();
        if start == end {
            return store(&[], is_last, bits);
        }
        find_matches(&input[..end], start, heads, matches);
        let (mut literals, mut distances) = ([0u32; 286], [0u32; 30]);
        let mut at = start;
        for found in matches.iter() {
            let next = at + found.literals as usize;
            input[at..next].iter().for_each(|&byte| literals[usize::from(byte)] += 1);
            literals[length_code(found.length.into()).0] += 1;
            distances[distance_code(found.distance.into()).0] += 1;
            at = next + usize::from(found.length);
        }
        input[at..end].iter().for_each(|&byte| literals[usize::from(byte)] += 1);
        literals[256] = 1;
        distances[..2].iter_mut().for_each(|count| *count = (*count).max(1));
        let (literal_lengths, distance_lengths) = (code_lengths(&literals, 15), code_lengths(&distances, 15));
        let header = header(&literal_lengths, &distance_lengths);
        let mut size: usize = header.iter().map(|field| field.1 as usize).sum();
        for (index, count) in literals.iter().enumerate() {
            let extra = if index > 264 && index < 285 { (index - 261) / 4 } else { 0 };
            size += *count as usize * (usize::from(literal_lengths[index]) + extra);
        }
        for (index, count) in distances.iter().enumerate() {
            size += *count as usize * (usize::from(distance_lengths[index]) + (index / 2).saturating_sub(1));
        }
        if size >= (end - start + 5) * 8 {
            return store(&input[start..end], is_last, bits);
        }
        bits.put(u64::from(is_last) | 4, 3);
        header.iter().for_each(|&(value, count)| bits.put(value, count));
        let (literals, distances) = (codes(&literal_lengths), codes(&distance_lengths));
        let mut at = start;
        for found in matches.iter() {
            let next = at + found.literals as usize;
            input[at..next].iter().for_each(|&byte| bits.put(literals[usize::from(byte)].0, literals[usize::from(byte)].1));
            for ((code, extra, value), table) in
                [(length_code(found.length.into()), &literals), (distance_code(found.distance.into()), &distances)]
            {
                bits.put(table[code].0 | (value as u64) << table[code].1, table[code].1 + extra);
            }
            at = next + usize::from(found.length);
        }
        input[at..end].iter().for_each(|&byte| bits.put(literals[usize::from(byte)].0, literals[usize::from(byte)].1));
        bits.put(literals[256].0, literals[256].1);
    }

    fn word(input: &[u8], at: usize) -> u32 {
        input[at..].first_chunk().map_or(0, |bytes| u32::from_le_bytes(*bytes))
    }

    fn find_matches(input: &[u8], start: usize, heads: &mut [u32], matches: &mut Vec<Match>) {
        let slot = |word: u32| (word.wrapping_mul(0x9E37_79B1) >> 17) as usize;
        let (mut at, mut first, mut misses) = (start, start, 0);
        matches.clear();
        while at + 3 < input.len() {
            let next = word(input, at);
            let head = &mut heads[slot(next)];
            let candidate = *head as usize;
            *head = at as u32 + 1;
            if candidate > 0 && at + 1 - candidate <= WINDOW && word(input, candidate - 1) == next {
                let limit = 258.min(input.len() - at);
                let (left, right) = (&input[candidate - 1..][..limit], &input[at..][..limit]);
                let length = 4 + left[4..].iter().zip(&right[4..]).take_while(|(left, right)| left == right).count();
                matches.push(Match {
                    literals: (at - first) as u32,
                    length: length as u16,
                    distance: (at + 1 - candidate) as u16,
                });
                at += length;
                if length > 4 && at + 2 < input.len() {
                    heads[slot(word(input, at - 1))] = at as u32;
                }
                (first, misses) = (at, 0);
            } else {
                misses += 1;
                at += 1 + (misses >> 6);
            }
        }
    }

    fn length_code(length: usize) -> (usize, u32, usize) {
        let offset = length - 3;
        if length == 258 {
            return (285, 0, 0);
        }
        if offset < 8 {
            return (257 + offset, 0, 0);
        }
        let extra = offset.ilog2() - 2;
        (257 + 4 * extra as usize + (offset >> extra), extra, offset & ((1 << extra) - 1))
    }

    fn distance_code(distance: usize) -> (usize, u32, usize) {
        let offset = distance - 1;
        if offset < 4 {
            return (offset, 0, 0);
        }
        let extra = offset.ilog2() - 1;
        (2 * extra as usize + (offset >> extra), extra, offset & ((1 << extra) - 1))
    }

    fn code_lengths(frequencies: &[u32], limit: usize) -> Vec<u8> {
        let mut order: Vec<usize> = (0..frequencies.len()).filter(|&index| frequencies[index] > 0).collect();
        order.sort_unstable_by_key(|&index| (frequencies[index], index));
        let count = order.len();
        let mut weights: Vec<u32> = order.iter().map(|&index| frequencies[index]).collect();
        let mut parents = vec![0; 2 * count - 1];
        let (mut leaf, mut node) = (0, count);
        for next in count..2 * count - 1 {
            let mut weight = 0;
            for _ in 0..2 {
                let taken = if leaf < count && (node >= next || weights[leaf] <= weights[node]) { &mut leaf } else { &mut node };
                weight += weights[*taken];
                parents[*taken] = next;
                *taken += 1;
            }
            weights.push(weight);
        }
        let (mut depths, mut counts) = (vec![0; 2 * count - 1], vec![0usize; limit + 1]);
        for index in (0..2 * count - 2).rev() {
            depths[index] = depths[parents[index]] + 1;
            if index < count {
                counts[limit.min(depths[index])] += 1;
            }
        }
        let mut total: usize = (1..=limit).map(|length| counts[length] << (limit - length)).sum();
        while total > 1 << limit {
            counts[limit] -= 1;
            if let Some(shorter) = (1..limit).rev().find(|&length| counts[length] > 0) {
                counts[shorter] -= 1;
                counts[shorter + 1] += 2;
            }
            total -= 1;
        }
        let mut lengths = vec![0; frequencies.len()];
        let by_length = (1..=limit).rev().flat_map(|length| std::iter::repeat_n(length as u8, counts[length]));
        order.iter().zip(by_length).for_each(|(&index, length)| lengths[index] = length);
        lengths
    }

    fn codes(lengths: &[u8]) -> Vec<(u64, u32)> {
        let (mut code, mut codes) = (0u32, vec![(0, 0); lengths.len()]);
        for length in 1..=15 {
            for index in (0..lengths.len()).filter(|&index| lengths[index] == length) {
                codes[index] = (u64::from(code.reverse_bits() >> (32 - u32::from(length))), length.into());
                code += 1;
            }
            code <<= 1;
        }
        codes
    }

    fn header(literals: &[u8], distances: &[u8]) -> Vec<(u64, u32)> {
        let used = |lengths: &[u8]| lengths.iter().rposition(|&length| length > 0).map_or(0, |last| last + 1);
        let (literal_count, distance_count) = (used(literals).max(257), used(distances));
        let lengths = [&literals[..literal_count], &distances[..distance_count]].concat();
        let mut runs = Vec::new();
        for same in lengths.chunk_by(|left, right| left == right) {
            let (length, mut rest) = (usize::from(same[0]), same.len());
            if length > 0 {
                runs.push((length, 0, 0));
                rest -= 1;
            }
            while rest >= 3 {
                let part = rest.min(if length > 0 { 6 } else { 138 });
                runs.push(match part {
                    _ if length > 0 => (16, part - 3, 2),
                    ..11 => (17, part - 3, 3),
                    _ => (18, part - 11, 7),
                });
                rest -= part;
            }
            runs.extend(std::iter::repeat_n((length, 0, 0), rest));
        }
        let mut frequencies = [0; 19];
        runs.iter().for_each(|run| frequencies[run.0] += 1);
        let lengths = code_lengths(&frequencies, 7);
        let codes = codes(&lengths);
        let last = CODE_ORDER.iter().enumerate().filter(|(_, code)| lengths[**code] > 0).map(|(index, _)| index);
        let used = 4.max(last.min_by_key(|&index| Reverse(index)).map_or(0, |last| last + 1));
        let mut fields =
            vec![((literal_count - 257) as u64, 5), ((distance_count - 1) as u64, 5), ((used - 4) as u64, 4)];
        fields.extend(CODE_ORDER[..used].iter().map(|&code| (lengths[code].into(), 3)));
        for (code, value, extra) in runs {
            fields.push(codes[code]);
            fields.push((value as u64, extra));
        }
        fields
    }
}
