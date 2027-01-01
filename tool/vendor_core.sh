#!/usr/bin/env bash
# Copies one commit of learning-studio-core into rust/core/, which the app
# builds from by path, so cargo and every platform build work offline.
#
#   tool/vendor_core.sh <path to learning-studio-core> [commit, default HEAD]
#   tool/vendor_core.sh --check    fails if anything in rust/core was edited,
#                                  added or removed by hand
#
# Only committed files are copied. Change the core in its own repository, never
# here.
set -euo pipefail
export LC_ALL=C

app=$(cd "$(dirname "$0")/.." && pwd)
dest="$app/rust/core"
sums=SHA256SUMS
parts=(Cargo.toml LICENSE rustfmt.toml crates/core crates/proto crates/remote-git gen/rust vectors prompts skills)

if command -v sha256sum >/dev/null; then sha=(sha256sum); else sha=(shasum -a 256); fi

# One checksum line per file under $1, except the checksum file itself.
checksums() {
  (cd "$1" && find . ! -type d ! -name "$sums" | sort | while IFS= read -r f; do "${sha[@]}" "$f"; done)
}

if [[ ${1:-} == --check ]]; then
  if ! diff <(cat "$dest/$sums") <(checksums "$dest"); then
    echo "rust/core differs from what was vendored; change the core repository and run tool/vendor_core.sh" >&2
    exit 1
  fi
  echo "rust/core matches core commit $(cat "$dest/CORE_COMMIT")"
  exit 0
fi

[[ $# -ge 1 ]] || { echo "usage: $0 <core repository> [commit] | --check" >&2; exit 2; }
commit=$(git -C "$1" rev-parse --verify "${2:-HEAD}^{commit}")
new=$(mktemp -d "$app/rust/.core.XXXXXX")
trap 'rm -rf "$new"' EXIT
git -C "$1" archive "$commit" -- "${parts[@]}" | tar -x -C "$new"
# The workspace root stays, for the settings the crates inherit; only the
# crates copied here are its members.
sed 's|^members = .*|members = ["crates/core", "crates/proto", "crates/remote-git"]|' "$new/Cargo.toml" >"$new/Cargo.toml.new"
mv "$new/Cargo.toml.new" "$new/Cargo.toml"
echo "$commit" >"$new/CORE_COMMIT"
checksums "$new" >"$new/$sums"
chmod 755 "$new"
rm -rf "$dest"
mv "$new" "$dest"
trap - EXIT
echo "vendored core commit $commit into rust/core"
