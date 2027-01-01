//! Export and import of `learner_repo/` as a zip. Imported archives are untrusted.

use std::fs;
use std::io::{Read, Write};
use std::path::Path;

use zip::write::SimpleFileOptions;

use crate::api::types::ErrorKind;
use crate::error::{err, invalid, io, Result};

const MAX_ENTRIES: usize = 20_000;
const MAX_TOTAL: u64 = 256 * 1024 * 1024;
const ROOT: &str = "learner_repo";

fn zip_error(e: zip::result::ZipError) -> crate::api::types::StudioError {
    err(ErrorKind::Invalid, format!("zip: {e}"))
}

fn add_dir<W: Write + std::io::Seek>(
    zip: &mut zip::ZipWriter<W>,
    dir: &Path,
    name: &str,
) -> Result<()> {
    let mut entries: Vec<_> = match fs::read_dir(dir) {
        Ok(e) => e.flatten().collect(),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(()),
        Err(e) => return Err(io(e)),
    };
    entries.sort_by_key(|e| e.file_name());
    for entry in entries {
        let kind = entry.file_type().map_err(io)?;
        let file_name = entry.file_name();
        let Some(file_name) = file_name.to_str() else {
            continue;
        };
        let child = format!("{name}/{file_name}");
        if kind.is_dir() {
            add_dir(zip, &entry.path(), &child)?;
        } else if kind.is_file() && !file_name.ends_with(".tmp") {
            zip.start_file(child, SimpleFileOptions::default())
                .map_err(zip_error)?;
            zip.write_all(&fs::read(entry.path()).map_err(io)?)
                .map_err(io)?;
        }
    }
    Ok(())
}

/// Writes `data_dir/learner_repo` to `target`.
pub fn export(data_dir: &Path, target: &Path) -> Result<()> {
    let mut zip = zip::ZipWriter::new(std::io::Cursor::new(Vec::new()));
    // The root entry makes an empty export importable.
    zip.add_directory(format!("{ROOT}/"), SimpleFileOptions::default())
        .map_err(zip_error)?;
    add_dir(&mut zip, &data_dir.join(ROOT), ROOT)?;
    let bytes = zip.finish().map_err(zip_error)?.into_inner();
    fs::write(target, bytes).map_err(io)
}

fn safe_entry(name: &str) -> bool {
    let trimmed = name.strip_suffix('/').unwrap_or(name);
    let mut parts = trimmed.split('/');
    parts.next() == Some(ROOT)
        && name.len() <= 400
        && !name.contains(['\\', ':'])
        && !name.chars().any(char::is_control)
        && parts.all(|p| !p.is_empty() && p != "." && p != "..")
}

/// Extracts a validated archive into `into/learner_repo`.
pub fn extract(source: &Path, into: &Path) -> Result<()> {
    let file = fs::File::open(source).map_err(io)?;
    let mut zip = zip::ZipArchive::new(file).map_err(zip_error)?;
    if zip.is_empty() || zip.len() > MAX_ENTRIES {
        return Err(invalid("not a learner data archive"));
    }
    // Every entry is checked before anything is written.
    for i in 0..zip.len() {
        let entry = zip.by_index_raw(i).map_err(zip_error)?;
        if !safe_entry(entry.name()) || entry.is_symlink() {
            return Err(invalid("archive has an entry outside learner_repo"));
        }
    }
    let mut total = 0u64;
    fs::create_dir_all(into.join(ROOT)).map_err(io)?;
    for i in 0..zip.len() {
        let mut entry = zip.by_index(i).map_err(zip_error)?;
        let target = into.join(entry.name());
        if entry.is_dir() {
            fs::create_dir_all(target).map_err(io)?;
            continue;
        }
        if let Some(parent) = target.parent() {
            fs::create_dir_all(parent).map_err(io)?;
        }
        let mut bytes = Vec::new();
        // Count what is actually inflated; declared sizes can lie.
        (&mut entry)
            .take(MAX_TOTAL - total + 1)
            .read_to_end(&mut bytes)
            .map_err(io)?;
        total += bytes.len() as u64;
        if total > MAX_TOTAL {
            return Err(invalid("archive is too large"));
        }
        let mut out = fs::File::create(target).map_err(io)?;
        out.write_all(&bytes).map_err(io)?;
        out.sync_all().map_err(io)?;
    }
    Ok(())
}
