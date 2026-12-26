# shellcheck shell=bash
# shellcheck disable=SC2034  # AIGI_JQ_SPEC_* outputs are read by callers
# lib/ensure-jq.sh — locate or bootstrap official standalone jq (no Homebrew).
#
# Sourced by installers and uninstall.sh, never run. macOS only started
# shipping /usr/bin/jq in macOS 15 Sequoia, and Homebrew stopped building
# pre-compiled Intel macOS (x86_64) bottles in September 2026 (Tier 3
# unsupported). Supported auto-download platforms: macOS Intel (x86_64, 10.12+),
# macOS Apple Silicon (arm64, 13+), and Linux x86_64/arm64. When jq is missing
# from PATH and ~/.local/bin/jq, aigi_ensure_jq downloads the official jqlang/jq
# release binary for this OS/arch/macOS version, verifies its SHA-256 digest,
# runs a --version smoke test, and atomically installs it into ~/.local/bin/jq.
#
# Never sets `set -e` or installs an EXIT trap (callers own their TMPFILES
# traps). Portable to bash 3.2 (macOS): no associative arrays, no mapfile,
# no ${var,,}.

aigi_jq_sha256_file() {  # $1 = file
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  else
    return 1
  fi
}

# Return 0 if a working jq is on PATH or at ~/.local/bin/jq (appending
# ~/.local/bin to PATH in the latter case so callers and child processes find
# it). Return 2 if jq is on PATH but fails to run. Return 1 if no working jq
# was found.
aigi_jq_find() {
  local found
  if command -v jq >/dev/null 2>&1; then
    found="$(command -v jq)"
    if jq --version >/dev/null 2>&1; then
      return 0
    fi
    echo "jq at $found failed to execute — fix or remove it, or put a working jq ahead of it on PATH." >&2
    return 2
  elif [ -f "${HOME:-}/.local/bin/jq" ] && [ -x "${HOME:-}/.local/bin/jq" ]; then
    if "$HOME/.local/bin/jq" --version >/dev/null 2>&1; then
      PATH="${PATH:+$PATH:}$HOME/.local/bin"
      export PATH
      return 0
    fi
    return 1
  fi
  return 1
}

# Select the official jqlang/jq release asset and pinned SHA-256 for this host.
# Sets AIGI_JQ_SPEC_VER, AIGI_JQ_SPEC_ASSET, AIGI_JQ_SPEC_URL, AIGI_JQ_SPEC_SHA256.
# AIGI_JQ_URL + AIGI_JQ_SHA256 may both be set together (e.g. for hermetic tests);
# setting only one is refused.
aigi_jq_spec() {
  AIGI_JQ_SPEC_VER=""
  AIGI_JQ_SPEC_ASSET=""
  AIGI_JQ_SPEC_URL=""
  AIGI_JQ_SPEC_SHA256=""

  if [ -n "${AIGI_JQ_URL:-}" ] || [ -n "${AIGI_JQ_SHA256:-}" ]; then
    if [ -z "${AIGI_JQ_URL:-}" ] || [ -z "${AIGI_JQ_SHA256:-}" ]; then
      echo "ensure-jq: AIGI_JQ_URL and AIGI_JQ_SHA256 must both be set together." >&2
      return 1
    fi
    AIGI_JQ_SPEC_VER="${AIGI_JQ_VERSION:-custom}"
    AIGI_JQ_SPEC_ASSET="${AIGI_JQ_URL##*/}"
    AIGI_JQ_SPEC_URL="$AIGI_JQ_URL"
    AIGI_JQ_SPEC_SHA256="$AIGI_JQ_SHA256"
    return 0
  fi

  local os arch ver maj min rest
  os="${AIGI_OS:-$(uname -s 2>/dev/null || echo unknown)}"
  arch="${AIGI_ARCH:-$(uname -m 2>/dev/null || echo unknown)}"

  case "$os:$arch" in
    Darwin:x86_64|Darwin:amd64)
      if [ -n "${AIGI_MACOS_VER+x}" ]; then
        ver="$AIGI_MACOS_VER"
      else
        ver="$(sw_vers -productVersion 2>/dev/null || true)"
      fi
      maj="${ver%%.*}"
      rest="${ver#*.}"
      if [ "$rest" = "$ver" ]; then min=0; else min="${rest%%.*}"; fi
      case "$maj" in ''|*[!0-9]*) maj=0;; esac
      case "$min" in ''|*[!0-9]*) min=0;; esac
      if [ "$maj" -ge 14 ]; then
        AIGI_JQ_SPEC_VER="jq-1.8.2"
        AIGI_JQ_SPEC_ASSET="jq-macos-amd64"
        AIGI_JQ_SPEC_SHA256="e94b266e3c26690550006abe63152b782280f4e14374accdf04cbde844f00bc0"
      elif [ "$maj" -eq 13 ]; then
        AIGI_JQ_SPEC_VER="jq-1.7.1"
        AIGI_JQ_SPEC_ASSET="jq-macos-amd64"
        AIGI_JQ_SPEC_SHA256="4155822bbf5ea90f5c79cf254665975eb4274d426d0709770c21774de5407443"
      elif [ "$maj" -ge 11 ] || { [ "$maj" -eq 10 ] && [ "$min" -ge 12 ]; } || [ "$maj" -eq 0 ]; then
        AIGI_JQ_SPEC_VER="jq-1.6"
        AIGI_JQ_SPEC_ASSET="jq-osx-amd64"
        AIGI_JQ_SPEC_SHA256="5c0a0a3ea600f302ee458b30317425dd9632d1ad8882259fcaf4e9b868b2b1ef"
      else
        return 1
      fi
      ;;
    Darwin:arm64|Darwin:aarch64)
      if [ -n "${AIGI_MACOS_VER+x}" ]; then
        ver="$AIGI_MACOS_VER"
      else
        ver="$(sw_vers -productVersion 2>/dev/null || true)"
      fi
      maj="${ver%%.*}"
      case "$maj" in ''|*[!0-9]*) maj=0;; esac
      if [ "$maj" -ge 14 ]; then
        AIGI_JQ_SPEC_VER="jq-1.8.2"
        AIGI_JQ_SPEC_ASSET="jq-macos-arm64"
        AIGI_JQ_SPEC_SHA256="2d75340ba57a4b4b4c8708a21c2dc8e958a48aaa8bba13b27f77f6e4c0eca07e"
      elif [ "$maj" -eq 13 ] || [ "$maj" -eq 0 ]; then
        AIGI_JQ_SPEC_VER="jq-1.7.1"
        AIGI_JQ_SPEC_ASSET="jq-macos-arm64"
        AIGI_JQ_SPEC_SHA256="0bbe619e663e0de2c550be2fe0d240d076799d6f8a652b70fa04aea8a8362e8a"
      else
        return 1
      fi
      ;;
    Linux:x86_64|Linux:amd64)
      AIGI_JQ_SPEC_VER="jq-1.8.2"
      AIGI_JQ_SPEC_ASSET="jq-linux-amd64"
      AIGI_JQ_SPEC_SHA256="b1c22172dd303f3be49e935aa56aa48a8b7a46e0bc838b4997d3bb451495870f"
      ;;
    Linux:aarch64|Linux:arm64)
      AIGI_JQ_SPEC_VER="jq-1.8.2"
      AIGI_JQ_SPEC_ASSET="jq-linux-arm64"
      AIGI_JQ_SPEC_SHA256="8b85c817833814ddca00a144c33705546355afccf0cf39b188f3cdb48b852309"
      ;;
    *)
      return 1
      ;;
  esac

  AIGI_JQ_SPEC_URL="https://github.com/jqlang/jq/releases/download/$AIGI_JQ_SPEC_VER/$AIGI_JQ_SPEC_ASSET"
  return 0
}

aigi_jq_manual_hint() {
  local os mode hash_cmd
  os="${AIGI_OS:-$(uname -s 2>/dev/null || echo unknown)}"
  mode="${1:-}"
  if [ "$mode" = exists ]; then
    echo "  Move or fix $HOME/.local/bin/jq first, or install jq elsewhere on PATH." >&2
  fi
  if [ "$os" = "Darwin" ]; then
    hash_cmd="shasum -a 256"
  else
    hash_cmd="sha256sum"
  fi
  if aigi_jq_spec 2>/dev/null; then
    echo "  Install standalone jq manually (no Homebrew needed):" >&2
    echo "    mkdir -p ~/.local/bin && curl -fsSL -o ~/.local/bin/jq \"$AIGI_JQ_SPEC_URL\" && $hash_cmd ~/.local/bin/jq && chmod +x ~/.local/bin/jq" >&2
    echo "    # expected SHA-256: $AIGI_JQ_SPEC_SHA256" >&2
  else
    echo "  Download a jq binary for your platform from: https://github.com/jqlang/jq/releases" >&2
  fi
  if [ "$os" = "Darwin" ]; then
    echo "  Or on macOS via MacPorts: sudo port install jq" >&2
  fi
}

aigi_jq_unattended() {
  case "${AIGI_UNATTENDED:-}" in
    1) return 0;;
    0) return 1;;
  esac
  if (: < "${AIGI_TTY:-/dev/tty}") 2>/dev/null; then
    return 1
  fi
  return 0
}

# Prune our standalone ~/.local/bin/jq only when a working jq exists in a
# standard system directory that GUI-launched apps and non-login shells inherit
# (never terminal-only dirs like /opt/local/bin or symlink aliases to our file).
aigi_jq_prune_if_redundant() {
  [ "${AIGI_PHASE:-}" = plan ] && return 0
  local dest state stamp sys_dirs d cand other want got
  dest="$HOME/.local/bin/jq"
  state="${AIGI_STATE_DIR:-$HOME/.ai/install-state}"
  stamp="$state/jq.sha256"
  [ -f "$dest" ] && [ -f "$stamp" ] || return 0
  sys_dirs="${AIGI_SYSTEM_JQ_DIRS:-/usr/bin:/bin}"
  other=""
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    case ":$PATH:" in *":$d:"*) ;; *) continue;; esac
    cand="$d/jq"
    if [ -f "$cand" ] && [ -x "$cand" ] && [ ! "$cand" -ef "$dest" ] && "$cand" --version >/dev/null 2>&1; then
      other="$cand"
      break
    fi
  done <<EOF
$(printf '%s\n' "$sys_dirs" | tr ':' '\n')
EOF
  [ -n "$other" ] || return 0
  want="$(cat "$stamp" 2>/dev/null || true)"
  got="$(aigi_jq_sha256_file "$dest" 2>/dev/null || true)"
  if [ -n "$want" ] && [ "$got" = "$want" ]; then
    rm -f "$dest" "$stamp"
    hash -r
    echo "  removed ~/.local/bin/jq (standalone jq no longer needed: $other)"
  fi
  return 0
}

aigi_jq_remove_ours() {
  local dest state stamp want got
  dest="$HOME/.local/bin/jq"
  state="${AIGI_STATE_DIR:-$HOME/.ai/install-state}"
  stamp="$state/jq.sha256"
  [ -f "$dest" ] && [ -f "$stamp" ] || return 0
  want="$(cat "$stamp" 2>/dev/null || true)"
  got="$(aigi_jq_sha256_file "$dest" 2>/dev/null || true)"
  if [ -n "$want" ] && [ "$got" = "$want" ]; then
    rm -f "$dest" "$stamp"
    echo "  removed $dest (standalone jq installed by this harness)"
  fi
  return 0
}

aigi_ensure_jq() {
  local find_rc=0
  aigi_jq_find || find_rc=$?
  if [ "$find_rc" -eq 0 ]; then
    aigi_jq_prune_if_redundant
    return 0
  elif [ "$find_rc" -eq 2 ]; then
    return 1
  fi

  local dest tty ans tmp got state orig_path
  dest="$HOME/.local/bin/jq"
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    echo "jq is required: $dest exists but is not a runnable jq binary (left untouched)." >&2
    aigi_jq_manual_hint exists
    return 1
  fi

  if ! aigi_jq_spec; then
    echo "jq is required, and no prebuilt standalone jq binary is configured for this platform." >&2
    aigi_jq_manual_hint
    return 1
  fi

  if [ "${AIGI_NO_DOWNLOAD:-0}" = 1 ]; then
    echo "jq is required (auto-download disabled by AIGI_NO_DOWNLOAD=1)." >&2
    aigi_jq_manual_hint
    return 1
  fi

  if ! command -v sha256sum >/dev/null 2>&1 && ! command -v shasum >/dev/null 2>&1; then
    echo "jq is required, and neither sha256sum nor shasum is available to verify a download." >&2
    aigi_jq_manual_hint
    return 1
  fi

  if ! { [ -n "${AIGI_JQ_URL:-}" ] && [ "${AIGI_JQ_SPEC_URL#file://}" != "$AIGI_JQ_SPEC_URL" ]; } \
     && ! command -v curl >/dev/null 2>&1 \
     && ! command -v wget >/dev/null 2>&1; then
    echo "jq is required, and neither curl nor wget is available to download it." >&2
    aigi_jq_manual_hint
    return 1
  fi

  if ! aigi_jq_unattended; then
    tty="${AIGI_TTY:-/dev/tty}"
    printf 'Download official standalone jq (%s, SHA-256 verified) to %s? [Y/n] ' "$AIGI_JQ_SPEC_VER" "$dest" >&2
    if ! IFS= read -r ans < "$tty"; then
      echo "Skipped jq download (EOF)." >&2
      aigi_jq_manual_hint
      return 1
    fi
    case "$ans" in
      ''|y|Y|yes|YES) ;;
      *)
        echo "Skipped jq download." >&2
        aigi_jq_manual_hint
        return 1
        ;;
    esac
  fi

  mkdir -p "$HOME/.local/bin" || {
    echo "Could not create $HOME/.local/bin for standalone jq." >&2
    aigi_jq_manual_hint
    return 1
  }
  tmp="$(mktemp "$HOME/.local/bin/.aigi-jq.XXXXXX")" || {
    echo "Could not create temp file in $HOME/.local/bin." >&2
    aigi_jq_manual_hint
    return 1
  }

  if [ -n "${AIGI_JQ_URL:-}" ] && [ "${AIGI_JQ_SPEC_URL#file://}" != "$AIGI_JQ_SPEC_URL" ]; then
    cp "${AIGI_JQ_SPEC_URL#file://}" "$tmp" || {
      rm -f "$tmp"
      echo "Failed to copy jq from $AIGI_JQ_SPEC_URL." >&2
      aigi_jq_manual_hint
      return 1
    }
  elif command -v curl >/dev/null 2>&1; then
    curl -fsSL --proto '=https' --tlsv1.2 --connect-timeout 15 --max-time 120 -o "$tmp" "$AIGI_JQ_SPEC_URL" || {
      rm -f "$tmp"
      echo "Failed to download jq from $AIGI_JQ_SPEC_URL." >&2
      aigi_jq_manual_hint
      return 1
    }
  elif command -v wget >/dev/null 2>&1; then
    wget -qO "$tmp" "$AIGI_JQ_SPEC_URL" || {
      rm -f "$tmp"
      echo "Failed to download jq from $AIGI_JQ_SPEC_URL." >&2
      aigi_jq_manual_hint
      return 1
    }
  fi

  got="$(aigi_jq_sha256_file "$tmp")" || {
    rm -f "$tmp"
    echo "Failed to compute SHA-256 for downloaded jq." >&2
    aigi_jq_manual_hint
    return 1
  }
  if [ "$got" != "$AIGI_JQ_SPEC_SHA256" ]; then
    rm -f "$tmp"
    echo "SHA-256 mismatch for downloaded jq (expected $AIGI_JQ_SPEC_SHA256, got $got)." >&2
    aigi_jq_manual_hint
    return 1
  fi

  chmod 0755 "$tmp" || {
    rm -f "$tmp"
    echo "Failed to mark downloaded jq executable." >&2
    return 1
  }

  if [ "${AIGI_OS:-$(uname -s 2>/dev/null || echo unknown)}" = "Darwin" ] && command -v xattr >/dev/null 2>&1; then
    xattr -d com.apple.quarantine "$tmp" 2>/dev/null || true
  fi

  if ! "$tmp" --version >/dev/null 2>&1; then
    rm -f "$tmp"
    echo "Downloaded jq failed to run ($tmp --version)." >&2
    aigi_jq_manual_hint
    return 1
  fi

  mv "$tmp" "$dest" || {
    rm -f "$tmp"
    echo "Failed to install jq to $dest." >&2
    return 1
  }

  state="${AIGI_STATE_DIR:-$HOME/.ai/install-state}"
  if ! { mkdir -p "$state" 2>/dev/null && printf '%s\n' "$got" > "$state/jq.sha256" 2>/dev/null; }; then
    echo "  (note: could not record $state/jq.sha256 — uninstall.sh will not auto-remove $dest)" >&2
  fi

  orig_path="$PATH"
  PATH="${PATH:+$PATH:}$HOME/.local/bin"
  export PATH
  echo "  installed $dest ($AIGI_JQ_SPEC_VER, SHA-256 verified)"
  case ":$orig_path:" in
    *":$HOME/.local/bin:"*) ;;
    *) echo "  (note: ~/.local/bin is not on PATH — hooks and installers find ~/.local/bin/jq automatically; add ~/.local/bin to PATH to run 'jq' directly)" ;;
  esac
  return 0
}
