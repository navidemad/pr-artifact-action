# Stubs for publish.sh: `gh` and `curl` are fake executables first on PATH.
#
# - gh api records its arguments in $STUB_DIR/gh_args and returns the content
#   of $STUB_DIR/head as the pull request head, or fails when $STUB_GH_FAIL
#   is set.
# - curl "downloads" $STUB_DOWNLOAD (default: a fake gh-pr-artifact) into the
#   -o path, or exits with $STUB_CURL_FAIL (as curl's exit code, printing
#   $STUB_HTTP_CODE) when set. When $STUB_PUSH_DURING_DOWNLOAD
#   is set, it rewrites $STUB_DIR/head, as a push landing meanwhile would.
# - The fake gh-pr-artifact records its arguments, one per line and wrapped
#   in brackets so an empty argument shows as [], in $STUB_DIR/args, prints
#   $STUB_RESULT, writes $STUB_STDERR to stderr and exits with $STUB_RC.

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
export SHA_A=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
export SHA_B=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

setup_stubs() {
  STUB_DIR="$(mktemp -d)"
  export STUB_DIR
  mkdir -p "$STUB_DIR/bin" "$STUB_DIR/work" "$STUB_DIR/tmp"

  cat >"$STUB_DIR/fake-gh-pr-artifact" <<'EOF'
#!/usr/bin/env bash
printf '[%s]\n' "$@" >"$STUB_DIR/args"
printf '%b' "${STUB_RESULT:-}"
printf '%b' "${STUB_STDERR:-}" >&2
exit "${STUB_RC:-0}"
EOF

  cat >"$STUB_DIR/bin/curl" <<'EOF'
#!/usr/bin/env bash
echo called >>"$STUB_DIR/curl_calls"
if [[ -n "${STUB_CURL_FAIL:-}" ]]; then
  printf '%s' "${STUB_HTTP_CODE:-000}"
  exit "$STUB_CURL_FAIL"
fi
if [[ -n "${STUB_PUSH_DURING_DOWNLOAD:-}" ]]; then
  echo "$STUB_PUSH_DURING_DOWNLOAD" >"$STUB_DIR/head"
fi
out=""
while [[ $# -gt 0 ]]; do
  if [[ "$1" == "-o" ]]; then out="$2"; shift; fi
  shift
done
cp "${STUB_DOWNLOAD:-$STUB_DIR/fake-gh-pr-artifact}" "$out"
printf 200
EOF

  cat >"$STUB_DIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$STUB_DIR/gh_args"
[[ -z "${STUB_GH_FAIL:-}" ]] || exit 1
cat "$STUB_DIR/head"
EOF

  chmod +x "$STUB_DIR/bin/curl" "$STUB_DIR/bin/gh"
  export PATH="$STUB_DIR/bin:$PATH"

  export RUNNER_OS=Linux RUNNER_ARCH=X64 RUNNER_TEMP="$STUB_DIR/tmp"
  export INPUT_VERSION=v9.9.9
  INPUT_SHA256="$(sha256_of "$STUB_DIR/fake-gh-pr-artifact")"
  export INPUT_SHA256

  export GITHUB_OUTPUT="$STUB_DIR/output" GITHUB_STEP_SUMMARY="$STUB_DIR/summary"
  export GITHUB_SERVER_URL=https://github.com GITHUB_EVENT_NAME=pull_request GITHUB_ACTOR=someone
  export INPUT_NAME="Review guide" INPUT_REPOSITORY=acme/app INPUT_PULL_REQUEST=12
  export INPUT_COMMIT="$SHA_A" INPUT_FAIL_ON_ERROR=false GH_TOKEN=test-token
  echo "$SHA_A" >"$STUB_DIR/head"
  export STUB_RESULT=$'created\t7\tReview guide\treport.md\t\n' STUB_RC=0

  cd "$STUB_DIR/work" || return 1
  printf '# Report\n' >report.md
  export INPUT_BODY_FILE=report.md
}

teardown_stubs() {
  rm -rf "$STUB_DIR"
}

event_file() {
  printf '%s' "$1" >"$STUB_DIR/event.json"
  export GITHUB_EVENT_PATH="$STUB_DIR/event.json"
}

fork_event() {
  event_file '{"pull_request":{"head":{"repo":{"id":2}},"base":{"repo":{"id":1}}}}'
}

run_publish() {
  run bash "$ROOT/scripts/publish.sh"
}

published() {
  [[ -f "$STUB_DIR/args" ]]
}

not_published() {
  [[ ! -f "$STUB_DIR/args" ]]
}

expected_args() {
  printf '[%s]\n' "$@"
}

published_args() {
  cat "$STUB_DIR/args"
}

output_value() {
  grep "^$1=" "$GITHUB_OUTPUT" | tail -1 | cut -d= -f2-
}
