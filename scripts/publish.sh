#!/usr/bin/env bash
# Publishes a Markdown or HTML file as a pull request artifact.
# Configuration errors and a refused binary always fail the step. A failed
# publication only warns unless INPUT_FAIL_ON_ERROR is true, so an outage of
# the preview API never blocks a pull request.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MAX_ATTACHMENTS=50

output() {
  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    echo "$1=$2" >>"$GITHUB_OUTPUT"
  fi
}

summary() {
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    echo "$1" >>"$GITHUB_STEP_SUMMARY"
  fi
}

config_error() {
  echo "::error::pr-artifact: $1" >&2
  exit 1
}

skip() {
  echo "::notice::pr-artifact: $1, not publishing"
  output status "$2"
  summary "Pull request artifact ${INPUT_NAME:-}: $2 ($1)"
  exit 0
}

publish_failed() {
  output status "${2:-failed}"
  summary "Pull request artifact ${INPUT_NAME:-}: ${2:-failed} ($1)"
  if [[ "${INPUT_FAIL_ON_ERROR:-false}" == "true" ]]; then
    echo "::error::pr-artifact: $1" >&2
    exit 1
  fi
  echo "::warning::pr-artifact: $1"
  exit 0
}

read_event() {
  if [[ -n "${GITHUB_EVENT_PATH:-}" && -f "$GITHUB_EVENT_PATH" ]]; then
    jq -r "$1 // empty" "$GITHUB_EVENT_PATH"
  fi
}

token_is_read_only() {
  if [[ "${INPUT_SKIP_READ_ONLY:-true}" != "true" || "${GITHUB_EVENT_NAME:-}" != "pull_request" ]]; then
    return 1
  fi
  if [[ "${GITHUB_ACTOR:-}" == "dependabot[bot]" ]]; then
    return 0
  fi
  local head base
  head=$(read_event '.pull_request.head.repo.id')
  base=$(read_event '.pull_request.base.repo.id')
  if [[ -z "$base" ]]; then
    return 1
  fi
  [[ "$head" != "$base" ]]
}

check_attachment() {
  local path="$1" limit
  [[ -f "$path" ]] || config_error "attachment not found: $path"
  [[ -s "$path" ]] || config_error "attachment is empty: $path"
  case "$(printf '%s' "${path##*.}" | tr '[:upper:]' '[:lower:]')" in
    png | jpg | jpeg | gif | webp | svg) limit=$((10 * 1024 * 1024)) ;;
    mp4 | mov | webm) limit=$((100 * 1024 * 1024)) ;;
    *) config_error "unsupported attachment type: $path (images: png jpg jpeg gif webp svg; videos: mp4 mov webm)" ;;
  esac
  [[ "$(wc -c <"$path" | tr -d ' ')" -le "$limit" ]] || config_error "attachment too large: $path"
}

trim() {
  local value="$1"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s' "$value"
}

main() {
  local name="${INPUT_NAME:-}"
  local body_file="${INPUT_BODY_FILE:-}"
  local pr="${INPUT_PULL_REQUEST:-}"
  local commit="${INPUT_COMMIT:-}"
  local repo="${INPUT_REPOSITORY:-}"
  local fail_on_error="${INPUT_FAIL_ON_ERROR:-false}"
  local skip_read_only="${INPUT_SKIP_READ_ONLY:-true}"

  local tool
  for tool in gh jq curl; do
    command -v "$tool" >/dev/null 2>&1 || config_error "$tool is required on the runner"
  done

  [[ "$fail_on_error" == "true" || "$fail_on_error" == "false" ]] ||
    config_error "fail-on-error must be true or false (got '$fail_on_error')"
  [[ "$skip_read_only" == "true" || "$skip_read_only" == "false" ]] ||
    config_error "skip-read-only must be true or false (got '$skip_read_only')"
  [[ -n "${GH_TOKEN:-}" ]] || config_error "the token input is empty"
  [[ -n "$name" ]] || config_error "the name input is required"
  [[ -n "$body_file" ]] || config_error "the body-file input is required"
  [[ -f "$body_file" ]] || config_error "body file not found: $body_file"
  grep -q '[^[:space:]]' -- "$body_file" || config_error "body file is blank: $body_file"
  [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || config_error "repository must be OWNER/REPO (got '$repo')"
  [[ "$pr" =~ ^[1-9][0-9]*$ ]] ||
    config_error "no pull request number (got '$pr'): set the pull-request input outside pull_request events"
  if [[ -z "$commit" ]]; then
    config_error "no commit: set the commit input to the full SHA the report describes, or to 'none' to publish without one"
  fi
  if [[ "$commit" != "none" && ! "$commit" =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]]; then
    config_error "commit must be a full lowercase SHA or 'none' (got '$commit')"
  fi
  if [[ -n "${INPUT_SHA256:-}" && ! "${INPUT_SHA256}" =~ ^[0-9a-f]{64}$ ]]; then
    config_error "sha256 must be 64 lowercase hex characters"
  fi
  if [[ -n "${INPUT_VERSION:-}" && -z "${INPUT_SHA256:-}" ]]; then
    config_error "the version input needs the sha256 input"
  fi

  local attachments=() line
  while IFS= read -r line || [[ -n "$line" ]]; do
    line=$(trim "$line")
    if [[ -n "$line" ]]; then
      check_attachment "$line"
      local seen
      for seen in ${attachments[@]+"${attachments[@]}"}; do
        [[ "$seen" != "$line" ]] || config_error "attachment listed twice: $line"
      done
      attachments+=("$line")
    fi
  done <<<"${INPUT_ATTACHMENTS:-}"
  if [[ "${#attachments[@]}" -gt "$MAX_ATTACHMENTS" ]]; then
    config_error "at most $MAX_ATTACHMENTS attachments (got ${#attachments[@]})"
  fi
  if [[ "${#attachments[@]}" -gt 0 && "$body_file" =~ \.[hH][tT][mM][lL]?$ ]]; then
    config_error "attachments are only supported with a Markdown body file"
  fi

  if token_is_read_only; then
    skip "the token of a fork or Dependabot pull_request run is read-only (see README)" "skipped-read-only"
  fi

  local bin rc=0
  bin=$(bash "$HERE/install.sh") || rc=$?
  case "$rc" in
    0) ;;
    3) publish_failed "could not install gh-pr-artifact" ;;
    *) config_error "gh-pr-artifact installation refused or failed (exit $rc)" ;;
  esac

  local args=(publish "$pr" --repo "$repo" --name "$name" --body-file "$body_file")
  if [[ "$commit" == "none" ]]; then
    args+=(--commit "")
  else
    local head
    if ! head=$(gh api "repos/$repo/pulls/$pr" --jq .head.sha); then
      publish_failed "could not read $repo#$pr"
    fi
    if [[ "$head" != "$commit" ]]; then
      skip "$repo#$pr has moved from $commit to $head" "skipped-stale"
    fi
    args+=(--commit "$commit")
  fi
  local attachment
  for attachment in ${attachments[@]+"${attachments[@]}"}; do
    args+=(--attach "$attachment")
  done

  local result errors
  errors=$(mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/gh-pr-artifact-stderr.XXXXXXXX")
  rc=0
  result=$("$bin" "${args[@]}" 2>"$errors") || rc=$?
  cat "$errors" >&2

  if [[ -z "$result" ]]; then
    if grep -q '^Usage:' "$errors"; then
      config_error "gh-pr-artifact rejected the request (exit $rc), see its usage above"
    fi
    publish_failed "publication failed before saving (exit $rc): $(head -1 "$errors")"
  fi
  if [[ "$(printf '%s\n' "$result" | wc -l | tr -d ' ')" -ne 1 ||
    "$(printf '%s' "$result" | tr -cd '\t' | wc -c | tr -d ' ')" -ne 4 ]]; then
    publish_failed "unexpected output from gh-pr-artifact (exit $rc): $result"
  fi

  local status number reason
  status=$(printf '%s\n' "$result" | cut -f1)
  number=$(printf '%s\n' "$result" | cut -f2)
  reason=$(printf '%s\n' "$result" | cut -f5)

  case "$status" in
    created | updated | restored)
      if [[ ! "$number" =~ ^[0-9]+$ ]]; then
        publish_failed "unexpected output from gh-pr-artifact (exit $rc): $result"
      fi
      local url="${GITHUB_SERVER_URL:-https://github.com}/$repo/pull/$pr/artifacts/$number"
      output number "$number"
      output url "$url"
      if [[ "$rc" -ne 0 ]]; then
        publish_failed "artifact $number $status, but an attachment failed: ${reason:-see the log above}" "partial"
      fi
      output status "$status"
      summary "Pull request artifact [$name]($url): $status"
      echo "pr-artifact: $status $url"
      ;;
    skipped)
      if [[ "$rc" -ne 0 ]]; then
        publish_failed "gh-pr-artifact skipped with exit $rc: ${reason:-see the log above}"
      fi
      skip "gh-pr-artifact had nothing to save" "skipped"
      ;;
    *)
      publish_failed "publication failed (exit $rc): ${reason:-$result}"
      ;;
  esac
}

main "$@"
