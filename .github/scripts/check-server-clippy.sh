#!/usr/bin/env bash
# Run from the workspace root with the pinned Rust toolchain and jq.
set -euo pipefail
export LC_ALL=C
baseline=.github/server-clones.txt
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

if ! cargo clippy --locked --no-deps -p zellij-server --no-default-features \
    --lib --tests --message-format=json -- \
    -W clippy::redundant_clone -W clippy::clone_on_copy > "$tmp/messages"; then
    jq -r 'select(.message.level == "error") | .message.rendered' "$tmp/messages" >&2
    exit 1
fi

# A site may be reported in both lib and lib-test builds. Deduplicate by
# location first, then drop line numbers so inserting unrelated lines is safe.
# Keep repeated source lines: a second identical clone must still fail.
jq -rs '
    [ .[] | select(.target.name == "zellij_server") | .message
      | .code.code as $lint
      | select($lint == "clippy::redundant_clone" or $lint == "clippy::clone_on_copy")
      | .spans[] | select(.is_primary)
      | {lint: $lint, file: .file_name, offset: .byte_start,
         source: (.text | map(.text | sub("^\\s+"; "")) | join(" "))} ]
    | unique_by(.lint, .file, .offset)[]
    | [.lint, .file, .source] | @tsv
' "$tmp/messages" | sort > "$tmp/current"

if [[ ${1:-} == --write-baseline ]]; then
    cp "$tmp/current" "$baseline"
    exit 0
fi

comm -13 "$baseline" "$tmp/current" > "$tmp/new"
if [[ -s "$tmp/new" ]]; then
    echo "New Clippy clone diagnostics:" >&2
    cat "$tmp/new" >&2
    exit 1
fi
echo "Clippy passed. No new clone diagnostics ($(wc -l < "$tmp/current") existing sites)."
