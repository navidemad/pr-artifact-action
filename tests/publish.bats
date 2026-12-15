#!/usr/bin/env bats

load test_helper

setup() { setup_stubs; }
teardown() { teardown_stubs; }

@test "publishes the body for the tested commit and exposes the artifact link" {
  run_publish
  [ "$status" -eq 0 ]
  [ "$(published_args)" = "$(expected_args publish 12 --repo acme/app --name 'Review guide' --body-file report.md --commit "$SHA_A")" ]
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
  not_published
}

@test "a push landing while the binary downloads is still caught" {
  export STUB_PUSH_DURING_DOWNLOAD="$SHA_B"
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "skipped-stale" ]
  not_published
}

@test "outside pull_request events a missing commit is refused, so freshness is never silently off" {
  export GITHUB_EVENT_NAME=workflow_run INPUT_COMMIT=""
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"set the commit input"* ]]
  not_published
}

@test "commit none publishes an unassociated version without the freshness check" {
  export INPUT_COMMIT=none STUB_GH_FAIL=1
  run_publish
  [ "$status" -eq 0 ]
  [ "$(published_args)" = "$(expected_args publish 12 --repo acme/app --name 'Review guide' --body-file report.md --commit '')" ]
}

@test "a fork pull request is skipped instead of failing on its read-only token" {
  fork_event
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "skipped-read-only" ]
  [ -z "$(output_value number)" ]
  not_published
}

@test "a pull request from a deleted fork is skipped too" {
  event_file '{"pull_request":{"head":{"repo":null},"base":{"repo":{"id":1}}}}'
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "skipped-read-only" ]
  not_published
}

@test "a Dependabot pull request is skipped because its token is read-only" {
  export GITHUB_ACTOR='dependabot[bot]'
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "skipped-read-only" ]
  not_published
}

@test "skip-read-only false publishes on a fork pull request whose token can write" {
  fork_event
  export INPUT_SKIP_READ_ONLY=false
  run_publish
  [ "$status" -eq 0 ]
  published
}

@test "an empty token is a configuration error, not a silent attempt" {
  export GH_TOKEN=""
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"token input is empty"* ]]
  not_published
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

@test "a request gh-pr-artifact rejects with its usage fails even when failures only warn" {
  export STUB_RESULT="" STUB_RC=1 STUB_STDERR=$'`--name` is required\n\nUsage:\n  pr-artifact publish\n'
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"rejected the request"* ]]
}

@test "an outage before anything is saved only warns, so it never blocks the pull request" {
  export STUB_RESULT="" STUB_RC=1 STUB_STDERR=$'HTTP 502: Bad Gateway\n'
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "failed" ]
  [[ "$output" == *"::warning::pr-artifact: publication failed before saving (exit 1): HTTP 502: Bad Gateway"* ]]
}

@test "a misspelled fail-on-error is a configuration error, not a silent warn-only mode" {
  export INPUT_FAIL_ON_ERROR=ture
  fork_event
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"fail-on-error must be true or false"* ]]
}

@test "a saved artifact with a failed attachment is reported as partial, not as done" {
  printf 'png' >after.png
  export INPUT_ATTACHMENTS=after.png
  export STUB_RESULT=$'updated\t7\tReview guide\treport.md\tafter.png: upload failed\n' STUB_RC=1
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "partial" ]
  [ "$(output_value url)" = "https://github.com/acme/app/pull/12/artifacts/7" ]
  [[ "$output" == *"::warning::"*"after.png: upload failed"* ]]
}

@test "with fail-on-error a partial publication fails the step" {
  export STUB_RESULT=$'updated\t7\tReview guide\treport.md\tafter.png: upload failed\n' STUB_RC=1 INPUT_FAIL_ON_ERROR=true
  run_publish
  [ "$status" -eq 1 ]
  [ "$(output_value status)" = "partial" ]
}

@test "a restored artifact counts as saved" {
  export STUB_RESULT=$'restored\t7\tReview guide\treport.md\t\n'
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "restored" ]
  [ "$(output_value url)" = "https://github.com/acme/app/pull/12/artifacts/7" ]
}

@test "an upstream skip is not a failure and exposes no link" {
  export STUB_RESULT=$'skipped\t7\tReview guide\treport.md\t\n' INPUT_FAIL_ON_ERROR=true
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "skipped" ]
  [ -z "$(output_value url)" ]
}

@test "an upstream skip with a non-zero exit is a failure" {
  export STUB_RESULT=$'skipped\t7\tReview guide\treport.md\toops\n' STUB_RC=1 INPUT_FAIL_ON_ERROR=true
  run_publish
  [ "$status" -eq 1 ]
}

@test "a truncated result line is not mistaken for a success" {
  export STUB_RESULT=$'created\t7\n'
  run_publish
  [ "$(output_value status)" = "failed" ]
  [ -z "$(output_value url)" ]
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
  export STUB_CURL_FAIL=22 STUB_HTTP_CODE=503
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "failed" ]
  [[ "$output" == *"::warning::pr-artifact: could not install gh-pr-artifact"* ]]
  not_published
}

@test "a release asset that does not exist is a hard failure, not an outage" {
  export STUB_CURL_FAIL=22 STUB_HTTP_CODE=404
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"refused (curl 22, HTTP 404)"* ]]
  not_published
}

@test "a network failure during the download only warns" {
  export STUB_CURL_FAIL=6
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "failed" ]
}

@test "every listed attachment is uploaded once, blank lines ignored, inner spaces kept" {
  mkdir shots && printf 'png' >shots/before.png && printf 'png' >"shots/after one.png"
  export INPUT_ATTACHMENTS=$'  shots/before.png\n\nshots/after one.png  \n'
  run_publish
  [ "$status" -eq 0 ]
  [ "$(published_args)" = "$(expected_args publish 12 --repo acme/app --name 'Review guide' --body-file report.md --commit "$SHA_A" --attach shots/before.png --attach 'shots/after one.png')" ]
}

@test "a missing attachment is a configuration error" {
  export INPUT_ATTACHMENTS=missing.png
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"attachment not found: missing.png"* ]]
  not_published
}

@test "an empty, duplicated or unsupported attachment is a configuration error" {
  touch empty.png
  export INPUT_ATTACHMENTS=empty.png
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"attachment is empty"* ]]
  printf 'png' >a.png
  export INPUT_ATTACHMENTS=$'a.png\na.png'
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"listed twice"* ]]
  printf 'pdf' >a.pdf
  export INPUT_ATTACHMENTS=a.pdf
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"unsupported attachment type"* ]]
  not_published
}

@test "an image over 10 MiB is refused before uploading" {
  dd if=/dev/zero of=big.png bs=1048576 count=11 2>/dev/null
  export INPUT_ATTACHMENTS=big.png
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"attachment too large"* ]]
  not_published
}

@test "attachments with an HTML body are refused, since only Markdown takes them" {
  printf '<p>x</p>\n' >report.html && printf 'png' >after.png
  export INPUT_BODY_FILE=report.html INPUT_ATTACHMENTS=after.png
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"only supported with a Markdown body"* ]]
  not_published
}

@test "more than 50 attachments are refused" {
  local i list=""
  for i in $(seq 1 51); do printf 'png' >"a$i.png"; list+="a$i.png"$'\n'; done
  export INPUT_ATTACHMENTS="$list"
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"at most 50 attachments"* ]]
}

@test "outside a pull request event, a missing number is a configuration error" {
  export GITHUB_EVENT_NAME=workflow_run INPUT_PULL_REQUEST=""
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"set the pull-request input"* ]]
  not_published
}

@test "an abbreviated commit is a configuration error" {
  export INPUT_COMMIT=abc1234
  run_publish
  [ "$status" -eq 1 ]
  not_published
}

@test "a 64-character commit is checked and forwarded as is" {
  local sha256_commit
  sha256_commit=$(printf 'c%.0s' $(seq 1 64))
  echo "$sha256_commit" >"$STUB_DIR/head"
  export INPUT_COMMIT="$sha256_commit"
  run_publish
  [ "$status" -eq 0 ]
  [ "$(published_args | tail -1)" = "[$sha256_commit]" ]
}

@test "a 64-character commit the pull request has moved past is not published" {
  local sha256_commit
  sha256_commit=$(printf 'c%.0s' $(seq 1 64))
  printf 'd%.0s' $(seq 1 64) >"$STUB_DIR/head"
  export INPUT_COMMIT="$sha256_commit"
  run_publish
  [ "$status" -eq 0 ]
  [ "$(output_value status)" = "skipped-stale" ]
  not_published
}

@test "a blank body file is a configuration error" {
  printf '  \n' >report.md
  run_publish
  [ "$status" -eq 1 ]
  [[ "$output" == *"blank"* ]]
  not_published
}

@test "a body file named like an option is still read as a file" {
  printf '# Report\n' >-report.md
  export INPUT_BODY_FILE=-report.md
  run_publish
  [ "$status" -eq 0 ]
  published
}
