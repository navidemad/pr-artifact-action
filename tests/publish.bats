#!/usr/bin/env bats

load test_helper

setup() { setup_stubs; }
teardown() { teardown_stubs; }

@test "publishes for the tested commit and exposes the artifact link" {
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "created" ]
  [ "$(output_value number)" = "7" ]
  [ "$(output_value url)" = "https://github.com/acme/app/pull/12/artifacts/7" ]
  grep -qx -- "--commit" "$STUB_DIR/args"
  grep -qx "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" "$STUB_DIR/args"
  grep -q "artifacts/7" "$GITHUB_STEP_SUMMARY"
}

@test "a report about an older commit is never attached to a newer head" {
  export STUB_HEAD_SHA=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "skipped-stale" ]
  ! published
}

@test "a fork pull request is skipped instead of failing on its read-only token" {
  event_file '{"pull_request":{"head":{"repo":{"full_name":"stranger/app"}},"base":{"repo":{"full_name":"acme/app"}}}}'
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "skipped-read-only" ]
  ! published
}

@test "a Dependabot pull request is skipped because its token is read-only" {
  export GITHUB_ACTOR='dependabot[bot]'
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "skipped-read-only" ]
  ! published
}

@test "a same-repository pull request is published" {
  event_file '{"pull_request":{"head":{"repo":{"full_name":"acme/app"}},"base":{"repo":{"full_name":"acme/app"}}}}'
  run_publish
  [ "$status" -eq 0 ]
  published
}

@test "an API outage only warns, so it never blocks the pull request" {
  export STUB_RESULT=$'failed\t\tReview guide\treport.md\tHTTP 503\n' STUB_RC=1
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "failed" ]
  [[ "$output" == *"::warning::"*"HTTP 503"* ]]
}

@test "fail-on-error turns a failed publication into a failed step" {
  export STUB_RESULT=$'failed\t\tReview guide\treport.md\tHTTP 503\n' STUB_RC=1 INPUT_FAIL_ON_ERROR=true
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error::"*"HTTP 503"* ]]
}

@test "a saved artifact with a failed attachment is reported as partial, not as done" {
  export STUB_RESULT=$'updated\t7\tReview guide\treport.md\tafter.png: too large\n' STUB_RC=1
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "partial" ]
  [ "$(output_value url)" = "https://github.com/acme/app/pull/12/artifacts/7" ]
  [[ "$output" == *"::warning::"*"after.png: too large"* ]]
}

@test "a tampered download is refused even when failures only warn" {
  export STUB_DOWNLOAD="$STUB_DIR/tampered"
  printf '#!/usr/bin/env bash\necho pwned\n' >"$STUB_DOWNLOAD"
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"SHA256 mismatch"* ]]
  ! published
}

@test "a version bump without its checksum is refused" {
  unset INPUT_SHA256
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"needs the sha256 input"* ]]
  ! published
}

@test "the default version installs only the binary GitHub released" {
  unset INPUT_VERSION INPUT_SHA256
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"SHA256 mismatch for v0.5.1/linux-amd64"* ]]
}

@test "a download outage only warns" {
  export STUB_CURL_FAIL=1
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "failed" ]
  ! published
}

@test "every listed attachment is uploaded, blank lines ignored, spaces in paths kept" {
  export INPUT_ATTACHMENTS=$'  shots/before.png\n\nshots/after one.png  \n'
  run_publish
  [ "$status" -eq 0 ]
  [ "$(grep -cx -- "--attach" "$STUB_DIR/args")" -eq 2 ]
  grep -qx "shots/before.png" "$STUB_DIR/args"
  grep -qx "shots/after one.png" "$STUB_DIR/args"
}

@test "an empty commit input publishes without the freshness check" {
  export INPUT_COMMIT="" STUB_GH_FAIL=1
  run_publish
  [ "$status" -eq 0 ]
  ! grep -qx -- "--commit" "$STUB_DIR/args"
}

@test "outside a pull request event, a missing number is a configuration error" {
  export INPUT_PULL_REQUEST=""
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"set the pull-request input"* ]]
  ! published
}

@test "an abbreviated commit is a configuration error" {
  export INPUT_COMMIT=abc1234
  run_publish
  [ "$status" -eq 1 ]
  ! published
}

@test "a blank body file is a configuration error" {
  printf '  \n' >report.md
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"blank"* ]]
}
