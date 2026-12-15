#!/usr/bin/env bash
# Downloads a pinned gh-pr-artifact release binary into a fresh private
# directory, verifies its SHA256 and prints its path. Nothing is reused
# between invocations, so every executable that runs was verified.
# Exit codes: 0 ok, 3 download failed (transient). Anything else is a hard
# failure: checksum mismatch, unsupported runner, version without checksum,
# or a setup error caught by set -e.
set -euo pipefail

DEFAULT_VERSION="v0.5.1"
RELEASES_URL="${GH_PR_ARTIFACT_RELEASES_URL:-https://github.com/github/gh-pr-artifact/releases/download}"

default_sha256() {
  case "$1" in
    linux-amd64) echo "36d2307fb991d3752eb6c87ccfde1911288eb20faa1062cfdc5dc1a62990e126" ;;
    linux-arm64) echo "f4baf31594981adeaeb0e0dabeb606382feb15697ee1dbe72c29ea3105227d21" ;;
    darwin-amd64) echo "428b8d13ba2583bf202948091ce53803c68335eb7e1c5ffd25ec3e4a0a9c60e0" ;;
    darwin-arm64) echo "2d78a22ed0d7ce54cf41495dc85196adc9649d4f31ee0d98555288acbb0d110e" ;;
    *) return 1 ;;
  esac
}

runner_asset() {
  local os arch
  case "${RUNNER_OS:-}" in
    Linux) os=linux ;;
    macOS) os=darwin ;;
    *) return 1 ;;
  esac
  case "${RUNNER_ARCH:-}" in
    X64) arch=amd64 ;;
    ARM64) arch=arm64 ;;
    *) return 1 ;;
  esac
  echo "$os-$arch"
}

is_transient() {
  case "$1" in
    5 | 6 | 7 | 28 | 35 | 52 | 55 | 56) return 0 ;;
    22) [[ "$2" == "429" || "$2" =~ ^5[0-9][0-9]$ ]] ;;
    *) return 1 ;;
  esac
}

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum -- "$1" | cut -d' ' -f1
  else
    shasum -a 256 -- "$1" | cut -d' ' -f1
  fi
}

main() {
  local version="${INPUT_VERSION:-}"
  local expected="${INPUT_SHA256:-}"
  local asset

  if ! asset=$(runner_asset); then
    echo "::error::gh-pr-artifact: unsupported runner ${RUNNER_OS:-?}/${RUNNER_ARCH:-?} (Linux or macOS, X64 or ARM64)" >&2
    return 2
  fi

  if [[ -z "$version" ]]; then
    version="$DEFAULT_VERSION"
  fi
  if [[ -z "$expected" ]]; then
    if [[ "$version" != "$DEFAULT_VERSION" ]]; then
      echo "::error::gh-pr-artifact: version $version needs the sha256 input for asset $asset" >&2
      return 2
    fi
    expected=$(default_sha256 "$asset")
  fi

  local dir
  dir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/gh-pr-artifact.XXXXXXXX")
  local bin="$dir/gh-pr-artifact"

  local http rc=0
  http=$(curl -fsSL --retry 3 --retry-all-errors -w '%{http_code}' -o "$bin" "$RELEASES_URL/$version/$asset") || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    rm -rf "$dir"
    if is_transient "$rc" "$http"; then
      echo "::warning::gh-pr-artifact: could not download $version/$asset (curl $rc, HTTP ${http:-none})" >&2
      return 3
    fi
    echo "::error::gh-pr-artifact: download of $version/$asset refused (curl $rc, HTTP ${http:-none})" >&2
    return 2
  fi

  local actual
  actual=$(sha256_of "$bin")
  if [[ "$actual" != "$expected" ]]; then
    rm -rf "$dir"
    echo "::error::gh-pr-artifact: SHA256 mismatch for $version/$asset (expected $expected, got $actual)" >&2
    return 2
  fi

  chmod 700 "$bin"
  echo "$bin"
}

main "$@"
