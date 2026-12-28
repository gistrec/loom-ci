use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::collections::{HashMap, HashSet};
use std::sync::Arc;
use telegram_characters::cluster_end;
use telegram_pdf_writer::{Alignment, FontFile, Host, Layout, Run, Style, document, stored};

const UNKNOWN: u64 = u64::MAX;

struct Reader<'a>(&'a [u8]);

impl<'a> Reader<'a> {
    fn number(&mut self) -> Option<u64> {
        let (word, rest) = self.0.split_first_chunk::<8>()?;
        self.0 = rest;
        Some(u64::from_le_bytes(*word))
    }

    fn size(&mut self) -> Option<usize> {
        self.number()?.try_into().ok()
    }

    fn real(&mut self) -> Option<f64> {
        self.number().map(f64::from_bits)
    }

    fn color(&mut self) -> Option<[f64; 3]> {
        Some([self.real()?, self.real()?, self.real()?])
    }

    fn character(&mut self) -> Option<char> {
        char::from_u32(self.number()?.try_into().ok()?)
    }

    fn file(&mut self) -> Option<Option<usize>> {
        Some(self.size()?.checked_sub(1))
    }

    fn text(&mut self) -> Option<&'a str> {
        let size = self.size()?;
        let (text, rest) = self.0.split_at_checked(size)?;
        self.0 = rest;
        std::str::from_utf8(text).ok()
    }

    fn list<T>(&mut self, mut item: impl FnMut(&mut Self) -> Option<T>) -> Option<Vec<T>> {
        (0..self.size()?).map(|_| item(self)).collect()
    }
}

struct OpenFile {
    bytes: Arc<Vec<u8>>,
    face: usize,
    is_slanted: bool,
}

struct Files<'a> {
    files: &'a [OpenFile],
    fonts: Vec<(Option<usize>, Option<Option<usize>>)>,
    fallbacks: HashMap<(char, usize), Option<usize>>,
    forms: HashMap<&'a str, &'a str>,
    stores: bool,
    questions: Vec<u64>,
}

impl<'a> Host<'a> for Files<'a> {
    fn font_file(&mut self, font: usize) -> Option<usize> {
        self.fonts.get(font)?.0
    }

    fn plain_font_file(&mut self, font: usize) -> Option<usize> {
        let known = self.fonts.get(font)?.1;
        if known.is_none() {
            self.questions.extend([0, font as u64, 0]);
        }
        known.flatten()
    }

    fn font_file_containing(&mut self, character: char, font: usize) -> Option<usize> {
        let known = self.fallbacks.get(&(character, font)).copied();
        if known.is_none() {
            self.questions.extend([1, font as u64, character.into()]);
        }
        known.flatten()
    }

    fn open(&mut self, file: usize) -> Option<FontFile<'a>> {
        let files: &'a [OpenFile] = self.files;
        let file = files.get(file)?;
        Some(FontFile { bytes: file.bytes.as_slice(), face: file.face, is_slanted: file.is_slanted })
    }

    fn composed(&mut self, letter: &str) -> String {
        self.forms.get(letter).copied().unwrap_or(letter).to_owned()
    }

    fn compressed(&mut self, bytes: &[u8]) -> Vec<u8> {
        if self.stores { stored(bytes) } else { deflate::zlib(bytes) }
    }
}

fn letters(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let text = std::str::from_utf8(input).ok()?;
        let (mut known, mut answer, mut at) = (HashSet::new(), Vec::new(), 0);
        while at < input.len() {
            if input[at] < 0x80 && input.get(at + 1).is_none_or(|&next| next < 0x80) {
                at += 1;
                continue;
            }
            let end = cluster_end(text, at);
            let letter = &text[at..end];
            at = end;
            if !letter.is_ascii() && known.insert(letter) {
                answer.extend_from_slice(&(letter.len() as u64).to_le_bytes());
                answer.extend_from_slice(letter.as_bytes());
            }
        }
        Some(answer)
    })
}

fn open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(Vec::len, || Some(input.to_vec()))
}

fn run(input: &mut Reader) -> Option<Run> {
    let end = input.size()?;
    let (font, size, flags) = (input.size()?, input.real()?, input.number()?);
    let (color, background) = (input.color()?, input.color()?);
    let style = Style {
        font,
        size,
        is_italic: flags & 1 != 0,
        color,
        background: (flags & 2 != 0).then_some(background),
        is_underlined: flags & 4 != 0,
        is_struck: flags & 8 != 0,
        rise: input.real()?,
        kern: input.real()?,
        alignment: match flags >> 4 {
            0 => Alignment::Leading,
            1 => Alignment::Center,
            _ => Alignment::Trailing,
        },
    };
    Some(Run { end, style })
}

fn write(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut input = Reader(input);
        let layout = Layout {
            width: input.real()?,
            height: input.real()?,
            margin: input.real()?,
            maximum_pages: input.size()?,
            maximum_bytes: input.size()?,
        };
        let stores = input.number()? == 1;
        let runs = input.list(run)?;
        let files = input.list(|input| {
            Some(OpenFile { bytes: find(input.number()?)?, face: input.size()?, is_slanted: input.number()? == 1 })
        })?;
        let fonts = input.list(|input| {
            let named = input.file()?;
            let plain = input.number()?;
            Some((named, (plain != UNKNOWN).then(|| (plain as usize).checked_sub(1))))
        })?;
        let fallbacks = input.list(|input| Some(((input.character()?, input.size()?), input.file()?)))?;
        let forms = input.list(|input| Some((input.text()?, input.text()?)))?;
        let text = input.text()?;
        let mut host = Files {
            files: &files,
            fonts,
            fallbacks: fallbacks.into_iter().collect(),
            forms: forms.into_iter().collect(),
            stores,
            questions: Vec::new(),
        };
        let file = document(text, &runs, &layout, &mut host);
        if !host.questions.is_empty() {
            let mut answer: Vec<u8> = host.questions.iter().flat_map(|word| word.to_le_bytes()).collect();
            answer.push(0);
            return Some(answer);
        }
        let mut answer = file?;
        answer.push(1);
        Some(answer)
    })
}

loom_bridge::border! {
    answer telegram_pdf_letters = letters;
    answer telegram_pdf_font_open = open;
    answer telegram_pdf_write = write;
}

