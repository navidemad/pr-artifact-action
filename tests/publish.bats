#!/usr/bin/env bats

load test_helper

setup() { setup_stubs; }
teardown() { teardown_stubs; }

@test "publishes the body for the tested commit and exposes the artifact link" {
  run_publish
  [ "$status" -eq 0 ]
  [ "$(published_args)" = "$(printf '%s\n' publish 12 --repo acme/app --name 'Review guide' --body-file report.md --commit "$SHA_A")" ]
  [ "$(output_value status)" = "created" ]
  [ "$(output_value number)" = "7" ]
  [ "$(output_value url)" = "https://github.com/acme/app/pull/12/artifacts/7" ]
  grep -qx "repos/acme/app/pulls/12" "$STUB_DIR/gh_args"
  grep -q "artifacts/7" "$GITHUB_STEP_SUMMARY"
}

@test "a report about an older commit is never attached to a newer head" {
  echo "$SHA_B" >"$STUB_DIR/head"
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "skipped-stale" ]
  ! published
}

@test "a push landing while the binary downloads is still caught" {
  export STUB_PUSH_DURING_DOWNLOAD="$SHA_B"
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "skipped-stale" ]
  ! published
}

@test "outside pull_request events a missing commit is refused, so freshness is never silently off" {
  export INPUT_COMMIT=""
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"set the commit input"* ]]
  ! published
}

@test "commit none publishes an unassociated version without the freshness check" {
  export INPUT_COMMIT=none STUB_GH_FAIL=1
  run_publish
  [ "$status" -eq 0 ]
  [ "$(published_args)" = "$(printf '%s\n' publish 12 --repo acme/app --name 'Review guide' --body-file report.md --commit '')" ]
}

@test "a fork pull request is skipped instead of failing on its read-only token" {
  fork_event
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "skipped-read-only" ]
  [ -z "$(output_value number)" ]
  ! published
}

@test "a pull request from a deleted fork is skipped too" {
  event_file '{"pull_request":{"head":{"repo":null},"base":{"repo":{"id":1}}}}'
  run_publish
  [ "$(output_value status)" = "skipped-read-only" ]
  ! published
}

@test "a Dependabot pull request is skipped because its token is read-only" {
  export GITHUB_ACTOR='dependabot[bot]'
  run_publish
  [ "$(output_value status)" = "skipped-read-only" ]
  ! published
}

@test "a custom token publishes even on a fork pull request" {
  fork_event
  export INPUT_CUSTOM_TOKEN=true
  run_publish
  [ "$status" -eq 0 ]
  published
}

@test "a same-repository pull request is published" {
  event_file '{"pull_request":{"head":{"repo":{"id":1}},"base":{"repo":{"id":1}}}}'
  run_publish
  [ "$status" -eq 0 ]
  published
}

@test "an API outage only warns with the reported reason, so it never blocks the pull request" {
  export STUB_RESULT=$'failed\t\tReview guide\treport.md\tHTTP 503\n' STUB_RC=1
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "failed" ]
  [[ "$output" == *"::warning::pr-artifact: publication failed (exit 1): HTTP 503"* ]]
}

@test "fail-on-error turns a failed publication into a failed step" {
  export STUB_RESULT=$'failed\t\tReview guide\treport.md\tHTTP 503\n' STUB_RC=1 INPUT_FAIL_ON_ERROR=true
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"::error::pr-artifact: publication failed (exit 1): HTTP 503"* ]]
}

@test "a misspelled fail-on-error is a configuration error, not a silent warn-only mode" {
  export INPUT_FAIL_ON_ERROR=ture
  fork_event
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"fail-on-error must be true or false"* ]]
}

@test "a saved artifact with a failed attachment is reported as partial, not as done" {
  touch after.png
  export INPUT_ATTACHMENTS=after.png
  export STUB_RESULT=$'updated\t7\tReview guide\treport.md\tafter.png: too large\n' STUB_RC=1
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "partial" ]
  [ "$(output_value url)" = "https://github.com/acme/app/pull/12/artifacts/7" ]
  [[ "$output" == *"::warning::"*"after.png: too large"* ]]
}

@test "with fail-on-error a partial publication fails the step" {
  export STUB_RESULT=$'updated\t7\tReview guide\treport.md\tafter.png: too large\n' STUB_RC=1 INPUT_FAIL_ON_ERROR=true
  run_publish
  [ "$status" -eq 1 ]
  [ "$(output_value status)" = "partial" ]
}

@test "a restored artifact counts as saved" {
  export STUB_RESULT=$'restored\t7\tReview guide\treport.md\t\n'
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "restored" ]
  [ "$(output_value number)" = "7" ]
}

@test "an upstream skip is not a failure" {
  export STUB_RESULT=$'skipped\t7\tReview guide\treport.md\t\n' INPUT_FAIL_ON_ERROR=true
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "skipped" ]
}

@test "unexpected extra records are not mistaken for a success" {
  export STUB_RESULT=$'created\t7\tReview guide\treport.md\t\ncreated\t8\tOther\tx.md\t\n'
  run_publish
  [ "$(output_value status)" = "failed" ]
  [ -z "$(output_value url)" ]
}

@test "a tampered download is refused even when failures only warn" {
  export STUB_DOWNLOAD="$STUB_DIR/tampered"
  printf '#!/usr/bin/env bash\ntouch "$STUB_DIR/tampered-ran"\n' >"$STUB_DOWNLOAD"
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"SHA256 mismatch"* ]]
  [ ! -e "$STUB_DIR/tampered-ran" ]
}

@test "every run verifies the binary it executes, nothing is reused from an earlier run" {
  run_publish
  [ "$status" -eq 0 ]
  export STUB_DOWNLOAD="$STUB_DIR/tampered"
  printf '#!/usr/bin/env bash\ntouch "$STUB_DIR/tampered-ran"\n' >"$STUB_DOWNLOAD"
  run_publish
  [ "$status" -eq 1 ]
  [ ! -e "$STUB_DIR/tampered-ran" ]
}

@test "a version bump without its checksum is refused before anything runs" {
  unset INPUT_SHA256
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"needs the sha256 input"* ]]
  [ ! -e "$STUB_DIR/curl_calls" ]
}

@test "the default version only accepts the binary GitHub released" {
  unset INPUT_VERSION INPUT_SHA256
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"SHA256 mismatch for v0.5.1/linux-amd64 (expected 36d2307fb991d3752eb6c87ccfde1911288eb20faa1062cfdc5dc1a62990e126"* ]]
}

@test "a download outage only warns" {
  export STUB_CURL_FAIL=1
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "failed" ]
  [[ "$output" == *"::warning::pr-artifact: could not install gh-pr-artifact"* ]]
  ! published
}

@test "every listed attachment is uploaded, blank lines ignored, inner spaces kept" {
  mkdir shots && touch shots/before.png "shots/after one.png"
  export INPUT_ATTACHMENTS=$'  shots/before.png\n\nshots/after one.png  \n'
  run_publish
  [ "$status" -eq 0 ]
  [ "$(published_args | tail -4)" = "$(printf '%s\n' --attach shots/before.png --attach 'shots/after one.png')" ]
}

@test "a missing attachment is a configuration error" {
  export INPUT_ATTACHMENTS=missing.png
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"attachment not found: missing.png"* ]]
  ! published
}

@test "attachments with an HTML body are refused, since only Markdown takes them" {
  printf '<p>x</p>\n' >report.html && touch after.png
  export INPUT_BODY_FILE=report.html INPUT_ATTACHMENTS=after.png
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"only supported with a Markdown body"* ]]
  ! published
}

@test "more than 50 attachments are refused" {
  local i list=""
  for i in $(seq 1 51); do touch "a$i.png"; list+="a$i.png"$'\n'; done
  export INPUT_ATTACHMENTS="$list"
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"at most 50 attachments"* ]]
}

@test "outside a pull request event, a missing number is a configuration error" {
  export INPUT_PULL_REQUEST=""
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"set the pull-request input"* ]]
  ! published
}

@test "an abbreviated commit is a configuration error, a 64-character one is accepted" {
  export INPUT_COMMIT=abc1234
  run_publish
  [ "$status" -eq 1 ]
  ! published
  local sha256_commit
  sha256_commit=$(printf 'c%.0s' $(seq 1 64))
  echo "$sha256_commit" >"$STUB_DIR/head"
  export INPUT_COMMIT="$sha256_commit"
  run_publish
  [ "$status" -eq 0 ]
  published
}

@test "a blank body file is a configuration error" {
  printf '  \n' >report.md
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"blank"* ]]
  ! published
}

@test "a body file named like an option is still read as a file" {
  printf '# Report\n' >-report.md
  export INPUT_BODY_FILE=-report.md
  run_publish
  [ "$status" -eq 0 ]
  published
}
