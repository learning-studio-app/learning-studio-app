//! A stand-in for GitHub for testing sync between real apps: see tool/stand_in_github.

#[path = "../tests/common/github.rs"]
mod github;

use std::io::BufRead;

use github::{GitHub, REPOSITORY, TOKEN};

const USAGE: &str = "cargo run --example stand_in_github -- [--port N] [--slow KB_PER_SECOND]";

fn main() {
    let (mut port, mut slow) = (0, None);
    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        let value = args.next().and_then(|v| v.parse::<u64>().ok());
        match (arg.as_str(), value) {
            ("--port", Some(n)) if n <= u64::from(u16::MAX) => port = n as u16,
            ("--slow", Some(n)) if n > 0 => slow = Some(n),
            _ => {
                eprintln!("{USAGE}");
                std::process::exit(2);
            }
        }
    }
    let server = GitHub::start_on(port);
    server.set(|s| s.slow = slow);
    println!("LEARNING_STUDIO_TEST_SYNC_HOST={}", server.url);
    println!("token: {TOKEN}");
    println!("repository: {REPOSITORY} (private)");
    println!("stored in: {}", server.root.display());
    println!("commands: slow <KB per second> | fast | files | quit");
    for line in std::io::stdin().lock().lines().map_while(Result::ok) {
        let mut words = line.split_whitespace();
        match (
            words.next(),
            words.next().and_then(|n| n.parse::<u64>().ok()),
        ) {
            (Some("slow"), Some(rate)) if rate > 0 => {
                server.set(|s| s.slow = Some(rate));
                println!("slow: {rate} KB a second");
            }
            (Some("fast"), _) => {
                server.set(|s| s.slow = None);
                println!("full speed");
            }
            (Some("files"), _) => {
                println!("main:");
                server.files().iter().for_each(|f| println!("  {f}"));
                println!("files:");
                server.kept_files().iter().for_each(|f| println!("  {f}"));
            }
            // Removes the repository too.
            (Some("quit"), _) => return,
            _ => println!("commands: slow <KB per second> | fast | files | quit"),
        }
    }
    // No terminal to type into: serve until stopped.
    loop {
        std::thread::park();
    }
}
