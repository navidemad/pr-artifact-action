#!/usr/bin/env bash
# Downloads a pinned gh-pr-artifact release binary, verifies its SHA256 and
# prints its path.
# Exit codes: 0 ok, 1 download failed (transient), 2 refused (checksum
# mismatch, unsupported runner, version without checksum).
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

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

main() {
  local version="${INPUT_VERSION:-$DEFAULT_VERSION}"
  local expected="${INPUT_SHA256:-}"
  local asset

  if ! asset=$(runner_asset); then
    echo "::error::gh-pr-artifact: unsupported runner ${RUNNER_OS:-?}/${RUNNER_ARCH:-?} (Linux or macOS, X64 or ARM64)" >&2
    return 2
  fi

  if [[ -z "$expected" ]]; then
    if [[ "$version" != "$DEFAULT_VERSION" ]]; then
      echo "::error::gh-pr-artifact: version $version needs the sha256 input for asset $asset" >&2
      return 2
    fi
    expected=$(default_sha256 "$asset")
  fi

  local dir="${RUNNER_TEMP:-/tmp}/gh-pr-artifact-$version-$asset"
  local bin="$dir/gh-pr-artifact"
  mkdir -p "$dir"

  if [[ ! -x "$bin" ]]; then
    local tmp="$bin.download"
    if ! curl -fsSL --retry 3 --retry-all-errors -o "$tmp" "$RELEASES_URL/$version/$asset"; then
      rm -f "$tmp"
      echo "::warning::gh-pr-artifact: could not download $version/$asset" >&2
      return 1
    fi
    local actual
    actual=$(sha256_of "$tmp")
    if [[ "$actual" != "$expected" ]]; then
      rm -f "$tmp"
      echo "::error::gh-pr-artifact: SHA256 mismatch for $version/$asset (expected $expected, got $actual)" >&2
      return 2
    fi
    chmod +x "$tmp"
    mv "$tmp" "$bin"
  fi

  echo "$bin"
}

main "$@"
