#!/usr/bin/env bash
# block-sensitive-paths.sh — PreToolUse hook.
#
# Runs BEFORE a file write. Blocks writes to paths that should never be
# touched by an automated agent:
#   * ~/.ssh/**               — SSH keys and known-hosts
#   * ~/.aws/**               — AWS credentials and config
#   * ~/.gnupg/**             — GPG keyring
#   * files named id_rsa, id_ed25519, id_ecdsa, id_dsa (anywhere)
#   * any *.pem file
#   * files named "credentials" (AWS, GCP, etc.)
#   * .env files outside the current working directory (the repo)
#     — .env files INSIDE the repo root are allowed (managed by the project)
#
# Exit 2 = block.  Exit 0 = allow.
#
# SYMLINKS: the target is resolved with realpath semantics (symlinks followed, for the
# file itself and every parent directory), so a link inside the repo that points at
# ~/.ssh/config is judged as ~/.ssh/config. The unresolved name is checked too, so a
# link NAMED key.pem is still blocked whatever it points at.
#
# FAIL-CLOSED (decided 2026-12): this is a blocking security gate. If the hook JSON
# cannot be parsed (no jq AND no python3) it blocks the write with an install hint,
# because "cannot inspect" must not mean "allow a write to ~/.ssh". With jq missing but
# python3 present it still works (python3 parses the JSON). Unparseable JSON also blocks.

set -uo pipefail

# Read the PreToolUse hook JSON from stdin.
input="$(cat)"

fail_closed() { # fail_closed <why>
  printf 'BLOCKED [block-sensitive-paths]: cannot inspect this write (%s).\n' "$1" >&2
  printf 'This gate fails closed. Install jq (brew install jq) or python3, then retry.\n' >&2
  exit 2
}

# Extract .tool_input.file_path: jq first, python3 as the fallback parser.
if command -v jq >/dev/null 2>&1; then
  file_path="$(printf '%s' "$input" | jq -r '.tool_input.file_path // empty' 2>/dev/null)" \
    || fail_closed "hook input is not valid JSON"
elif command -v python3 >/dev/null 2>&1; then
  file_path="$(printf '%s' "$input" | python3 -c '
import json, sys
d = json.load(sys.stdin)
print((d.get("tool_input") or {}).get("file_path") or "")' 2>/dev/null)" \
    || fail_closed "hook input is not valid JSON"
else
  fail_closed "neither jq nor python3 is installed"
fi

# No path supplied — nothing to check, allow.
[ -n "$file_path" ] || exit 0

# Expand a leading ~ to $HOME.
expanded="${file_path/#\~/$HOME}"

# realpath that follows symlinks and tolerates a path that does not exist yet.
resolve() { # resolve <path>
  if command -v python3 >/dev/null 2>&1; then
    python3 -c "import os,sys; print(os.path.realpath(sys.argv[1]))" "$1" 2>/dev/null && return 0
  fi
  # Pure-bash fallback: follow file-level links, then physically resolve the deepest
  # existing ancestor directory and re-append the part that does not exist yet.
  local p="$1" tail="" dir base n=0 link
  case "$p" in /*) ;; *) p="$PWD/$p" ;; esac
  while [ -L "$p" ] && [ "$n" -lt 40 ]; do
    link="$(readlink "$p")"
    case "$link" in /*) p="$link" ;; *) p="$(dirname "$p")/$link" ;; esac
    n=$((n+1))
  done
  dir="$p"
  while [ ! -d "$dir" ] && [ "$dir" != "/" ]; do
    base="$(basename "$dir")"; tail="/$base$tail"; dir="$(dirname "$dir")"
  done
  dir="$(cd -P "$dir" 2>/dev/null && pwd -P)" || dir="$(dirname "$p")"
  printf '%s%s\n' "${dir%/}" "$tail"
}

resolved="$(resolve "$expanded")"
[ -n "$resolved" ] || fail_closed "could not resolve the target path"

# Compare against the REAL home dir (HOME itself may sit behind a symlink).
home="$(resolve "$HOME")"; [ -n "$home" ] || home="$HOME"
basename_part="$(basename "$resolved")"
link_name="$(basename "$expanded")"     # the name as written, before following links

block() { # block <reason>
  printf 'BLOCKED [block-sensitive-paths]: Cannot write to %s\n' "$file_path" >&2
  printf 'Reason: %s\n' "$1" >&2
  printf 'If this is intentional, perform the edit manually outside the agent session.\n' >&2
  exit 2
}

# ── Directory prefix checks ───────────────────────────────────────────────────

# ~/.ssh
if [[ "$resolved" == "$home/.ssh" || "$resolved" == "$home/.ssh/"* ]]; then
  block "~/.ssh is protected (SSH keys and config)"
fi

# ~/.aws
if [[ "$resolved" == "$home/.aws" || "$resolved" == "$home/.aws/"* ]]; then
  block "~/.aws is protected (AWS credentials and config)"
fi

# ~/.gnupg
if [[ "$resolved" == "$home/.gnupg" || "$resolved" == "$home/.gnupg/"* ]]; then
  block "~/.gnupg is protected (GPG keyring)"
fi

# ── Filename checks ───────────────────────────────────────────────────────────

# Checked against the resolved target AND the name as written (a link named key.pem).
for name in "$basename_part" "$link_name"; do
  # SSH private key files (common names, anywhere on disk)
  case "$name" in
    id_rsa|id_ed25519|id_ecdsa|id_dsa|id_rsa.pub|id_ed25519.pub|id_ecdsa.pub|id_dsa.pub)
      block "SSH key file names are protected ($name)" ;;
  esac
  # .pem certificate / key files
  case "$name" in
    *.pem) block "PEM files are protected (private keys / certificates)" ;;
  esac
  # Files literally named "credentials" (AWS credential file, GCP ADC, etc.)
  if [[ "$name" == "credentials" ]]; then
    block "Files named 'credentials' are protected"
  fi
done

# ── .env files outside the repo ───────────────────────────────────────────────
# Allow .env* inside the current working directory tree (the project repo).
# Block .env* anywhere else — those are system/global secret stores.
# The comparison is on resolved paths with a trailing slash, so a symlink out of the repo
# and a sibling dir sharing the repo's prefix (/repo-evil vs /repo) both count as outside.
repo_root="$(resolve "$(pwd)")"; [ -n "$repo_root" ] || repo_root="$(pwd)"
for name in "$basename_part" "$link_name"; do
  case "$name" in
    .env|.env.*|*.env)
      if [[ "$resolved" != "${repo_root%/}/"* ]]; then
        block ".env files outside the project directory are protected ($resolved is outside $repo_root)"
      fi
      ;;
  esac
done

# ── Allow everything else ─────────────────────────────────────────────────────
exit 0
