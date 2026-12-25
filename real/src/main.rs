#[allow(dead_code)]
mod toasts;

use safer_ffi::prelude::*;
use std::{env::args, thread::sleep, time::{Duration, Instant}};

extern "C" fn activated(arguments: char_p::Raw, typed: char_p::Raw) {
    let _ = (arguments, typed);
    println!("answer inside the program");
}

extern "C" fn listed(_: char_p::Raw) {
    println!("listed");
}

fn text(value: &str) -> char_p::Box {
    char_p::Box::try_from(value.to_string()).unwrap()
}

fn main() {
    let args: Vec<String> = args().collect();
    let (step, app) = (args[1].as_str(), text(&args[2]));
    println!("connect {}", toasts::loom_toasts_connect(app.as_ref(), text("Telegram probe").as_ref(), text("text").as_ref(), activated));
    match step {
        "post" => {
            let xml = text(&args[3]);
            println!("setting {}", toasts::loom_toasts_setting());
            println!("show {}", toasts::loom_toasts_show(xml.as_ref(), text("1").as_ref(), text("group").as_ref()));
            let (start, stay) = (Instant::now(), args[4].parse().unwrap());
            while start.elapsed() < Duration::from_secs(stay) {
                sleep(Duration::from_secs(1));
                println!("after {} s", start.elapsed().as_secs());
                println!("list {}", toasts::loom_toasts_list(text("group").as_ref(), listed));
            }
        }
        "list" => println!("list {}", toasts::loom_toasts_list(text("group").as_ref(), listed)),
        "clear" => toasts::loom_toasts_clear(),
        _ => panic!("unknown step"),
    }
}
