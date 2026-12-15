#!/usr/bin/env bash
# Publishes a Markdown or HTML file as a pull request artifact.
# Configuration errors and a refused binary always fail the step. A failed
# publication only warns unless INPUT_FAIL_ON_ERROR is true, so an outage of
# the preview API never blocks a pull request.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

output() {
  if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    echo "$1=$2" >>"$GITHUB_OUTPUT"
  fi
}

config_error() {
  echo "::error::pr-artifact: $1" >&2
  exit 1
}

skip() {
  echo "::notice::pr-artifact: $1, not publishing"
  output status "$2"
  exit 0
}

publish_failed() {
  output status "${2:-failed}"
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
  [[ "${GITHUB_EVENT_NAME:-}" == "pull_request" ]] || return 1
  if [[ "${GITHUB_ACTOR:-}" == "dependabot[bot]" ]]; then
    return 0
  fi
  local head base
  head=$(read_event '.pull_request.head.repo.full_name')
  base=$(read_event '.pull_request.base.repo.full_name')
  [[ -n "$head" && -n "$base" && "$head" != "$base" ]]
}

main() {
  local name="${INPUT_NAME:-}"
  local body_file="${INPUT_BODY_FILE:-}"
  local pr="${INPUT_PULL_REQUEST:-}"
  local commit="${INPUT_COMMIT:-}"
  local repo="${INPUT_REPOSITORY:-${GITHUB_REPOSITORY:-}}"

  [[ -n "$name" ]] || config_error "the name input is required"
  [[ -n "$body_file" ]] || config_error "the body-file input is required"
  [[ -f "$body_file" ]] || config_error "body file not found: $body_file"
  grep -q '[^[:space:]]' "$body_file" || config_error "body file is blank: $body_file"
  [[ -n "$repo" ]] || config_error "the repository input is required"
  [[ "$pr" =~ ^[1-9][0-9]*$ ]] ||
    config_error "no pull request number (got '${pr}'): set the pull-request input outside pull_request events"
  if [[ -n "$commit" && ! "$commit" =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]]; then
    config_error "commit must be a full lowercase SHA (got '$commit')"
  fi

  if token_is_read_only; then
    skip "the token of a fork or Dependabot pull_request run is read-only (see README, workflow_run)" "skipped-read-only"
  fi

  if [[ -n "$commit" ]]; then
    local head
    if ! head=$(gh api "repos/$repo/pulls/$pr" --jq .head.sha); then
      publish_failed "could not read $repo#$pr"
    fi
    if [[ "$head" != "$commit" ]]; then
      skip "$repo#$pr has moved from $commit to $head" "skipped-stale"
    fi
  fi

  local bin rc=0
  bin=$(bash "$HERE/install.sh") || rc=$?
  case "$rc" in
    0) ;;
    1) publish_failed "could not install gh-pr-artifact" ;;
    *) exit 1 ;;
  esac

  local args=(publish "$pr" --repo "$repo" --name "$name" --body-file "$body_file")
  if [[ -n "$commit" ]]; then
    args+=(--commit "$commit")
  fi
  local line
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    if [[ -n "$line" ]]; then
      args+=(--attach "$line")
    fi
  done <<<"${INPUT_ATTACHMENTS:-}"

  local result
  rc=0
  result=$("$bin" "${args[@]}") || rc=$?

  local status number _name _source reason
  IFS=$'\t' read -r status number _name _source reason <<<"$result" || true

  if [[ "$status" == "created" || "$status" == "updated" ]] && [[ "$number" =~ ^[0-9]+$ ]]; then
    local url="${GITHUB_SERVER_URL:-https://github.com}/$repo/pull/$pr/artifacts/$number"
    output number "$number"
    output url "$url"
    if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
      echo "Pull request artifact [$name]($url): $status" >>"$GITHUB_STEP_SUMMARY"
    fi
    if [[ "$rc" -ne 0 ]]; then
      publish_failed "artifact $number $status, but an attachment failed: ${reason:-see log}" "partial"
    fi
    output status "$status"
    echo "pr-artifact: $status $url"
    exit 0
  fi

  publish_failed "publication failed (exit $rc): ${reason:-${result:-see log}}"
}

main "$@"
