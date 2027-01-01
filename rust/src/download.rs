//! Course text at a pinned commit (R2) and media on demand (R3).

use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};

use serde_json::{json, Value};

use crate::api::types::{DownloadProgress, ErrorKind};
use crate::course::{self, Course, MAX_MEDIA_BYTES};
use crate::error::{err, invalid, io, Result};
use crate::net::Http;
use crate::util::{random_bytes, sha256_hex};

const MAX_TEXT_FILE: u64 = 5 * 1024 * 1024;
const MAX_TEXT_TOTAL: u64 = 50 * 1024 * 1024;

/// A course pinned to one commit of a public GitHub repository.
#[derive(Debug, Clone)]
pub struct Pin {
    pub git_url: String,
    pub commit: String,
    owner: String,
    repo: String,
}

impl Pin {
    pub fn parse(git_url: &str, commit: &str) -> Result<Pin> {
        let part = |p: &str| {
            !p.is_empty()
                && p != "."
                && p != ".."
                && p.bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b))
        };
        let path = git_url
            .strip_prefix("https://github.com/")
            .map(|p| p.trim_end_matches('/'))
            .map(|p| p.strip_suffix(".git").unwrap_or(p));
        let (owner, repo) = path
            .and_then(|p| p.split_once('/'))
            .filter(|(o, r)| part(o) && part(r))
            .ok_or_else(|| invalid("unsupported course repository"))?;
        if commit.len() != 40 || !commit.bytes().all(|b| b.is_ascii_hexdigit()) {
            return Err(invalid("course pin is not a commit"));
        }
        Ok(Pin {
            owner: owner.to_string(),
            repo: repo.to_string(),
            git_url: git_url.to_string(),
            commit: commit.to_string(),
        })
    }

    pub fn repo(&self) -> &str {
        &self.repo
    }

    /// `path` must already have passed [`course::is_safe_path`].
    fn url(&self, base: &str, path: &str) -> String {
        format!(
            "{}/{}/{}/{}/{path}",
            base.trim_end_matches('/'),
            self.owner,
            self.repo,
            self.commit
        )
    }
}

pub fn read_dir_file(dir: &Path, path: &str) -> Option<Vec<u8>> {
    course::is_safe_path(path)
        .then(|| fs::read(dir.join(path)).ok())
        .flatten()
}

/// Downloads and validates the course into `staging`. Nothing else is touched.
pub fn fetch_course(
    http: &Http,
    base: &str,
    pin: &Pin,
    staging: &Path,
    cancelled: &dyn Fn() -> bool,
    progress: &mut dyn FnMut(DownloadProgress),
) -> Result<DownloadProgress> {
    let mut status = DownloadProgress {
        files_done: 0,
        files_total: 1,
        bytes_done: 0,
        bytes_total: 0,
        done: false,
    };
    let mut manifest = serde_json::Map::new();
    let mut get = |path: &str, status: &mut DownloadProgress| -> Result<Vec<u8>> {
        check_cancel(cancelled)?;
        let mut body = Vec::new();
        http.fetch(&pin.url(base, path), MAX_TEXT_FILE, &mut body, &mut |_| {
            check_cancel(cancelled)
        })?;
        status.bytes_done += body.len() as u64;
        if status.bytes_done > MAX_TEXT_TOTAL {
            return Err(err(ErrorKind::Integrity, "course is larger than allowed"));
        }
        let target = staging.join(path);
        if let Some(parent) = target.parent() {
            fs::create_dir_all(parent).map_err(io)?;
        }
        let mut file = fs::File::create(&target).map_err(io)?;
        file.write_all(&body).map_err(io)?;
        file.sync_all().map_err(io)?;
        manifest.insert(
            path.to_string(),
            json!({ "bytes": body.len(), "sha256": sha256_hex(&body) }),
        );
        status.files_done += 1;
        Ok(body)
    };

    progress(status.clone());
    let index: Value = serde_json::from_slice(&get("course.json", &mut status)?)
        .map_err(|_| err(ErrorKind::Integrity, "course.json is not JSON"))?;
    course::check_index(&index)?;
    let files = course::text_files(&index)?;
    status.files_total += files.len() as u32;
    progress(status.clone());
    for path in &files {
        get(path, &mut status)?;
        progress(status.clone());
    }
    Course::load(&|p| read_dir_file(staging, p), true)?;
    let manifest = json!({ "commit": pin.commit, "files": manifest });
    fs::write(
        staging.join("manifest.json"),
        crate::util::pretty(&manifest),
    )
    .map_err(io)?;
    status.done = true;
    Ok(status)
}

fn check_cancel(cancelled: &dyn Fn() -> bool) -> Result<()> {
    if cancelled() {
        Err(err(ErrorKind::Cancelled, "download cancelled"))
    } else {
        Ok(())
    }
}

#[derive(Debug, Clone)]
pub struct MediaFile {
    /// Relative to the course's `media/` directory; passed [`course::is_media_file`].
    pub file: String,
    pub bytes: Option<u64>,
}

/// The cached file, when present with the declared size.
pub fn cached(media_dir: &Path, media: &MediaFile) -> Option<PathBuf> {
    let path = media_dir.join(&media.file);
    let len = fs::metadata(&path).ok().filter(|m| m.is_file())?.len();
    media.bytes.map_or(len > 0, |b| b == len).then_some(path)
}

pub fn fetch_media(
    http: &Http,
    base: &str,
    pin: &Pin,
    media_dir: &Path,
    files: &[MediaFile],
    cancelled: &dyn Fn() -> bool,
    progress: &mut dyn FnMut(DownloadProgress),
) -> Result<()> {
    let present: Vec<bool> = files
        .iter()
        .map(|m| cached(media_dir, m).is_some())
        .collect();
    let mut status = DownloadProgress {
        files_done: present.iter().filter(|p| **p).count() as u32,
        files_total: files.len() as u32,
        bytes_done: files
            .iter()
            .zip(&present)
            .filter(|(_, p)| **p)
            .filter_map(|(m, _)| m.bytes)
            .sum(),
        bytes_total: files.iter().filter_map(|m| m.bytes).sum(),
        done: false,
    };
    progress(status.clone());
    for (media, _) in files.iter().zip(&present).filter(|(_, p)| !**p) {
        check_cancel(cancelled)?;
        if !course::is_media_file(&media.file) || media.bytes.is_some_and(|b| b > MAX_MEDIA_BYTES) {
            return Err(err(ErrorKind::Integrity, "media file is not allowed"));
        }
        let target = media_dir.join(&media.file);
        let parent = target.parent().ok_or_else(|| invalid("media path"))?;
        fs::create_dir_all(parent).map_err(io)?;
        let nonce = u64::from_le_bytes(random_bytes::<8>());
        let part = parent.join(format!(".{nonce:016x}.part"));
        let result = (|| {
            let mut out = fs::File::create(&part).map_err(io)?;
            let len = http.fetch(
                &pin.url(base, &format!("media/{}", media.file)),
                media.bytes.unwrap_or(MAX_MEDIA_BYTES),
                &mut out,
                &mut |n| {
                    check_cancel(cancelled)?;
                    status.bytes_done += n;
                    progress(status.clone());
                    Ok(())
                },
            )?;
            if len == 0 || media.bytes.is_some_and(|b| b != len) {
                return Err(err(ErrorKind::Integrity, "media size mismatch"));
            }
            out.sync_all().map_err(io)?;
            fs::rename(&part, &target).map_err(io)
        })();
        if result.is_err() {
            let _ = fs::remove_file(&part);
        }
        result?;
        status.files_done += 1;
        progress(status.clone());
    }
    status.done = true;
    progress(status);
    Ok(())
}
