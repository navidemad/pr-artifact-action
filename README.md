# pr-artifact-action

Publish a Markdown or HTML report to a pull request's **Artifacts** tab from GitHub Actions.

[Pull request artifacts](https://docs.github.com/pull-requests/how-tos/review-pull-requests/adding-artifacts-to-a-pull-request) are in public preview. This action wraps the [`gh-pr-artifact`](https://github.com/github/gh-pr-artifact) extension and adds what each workflow would otherwise rewrite:

- **Verified binary**: every run downloads the release asset into a fresh directory and checks its SHA256 before running it. A mismatch always fails the step.
- **Freshness check**: right before publishing, the pull request head must still be the commit the report describes, or nothing is published. A push landing after that check can still make the artifact stale; it never labels old evidence with a newer commit.
- **Never blocks a pull request**: a failed publication only warns, unless `fail-on-error: true`. Configuration errors always fail.
- **Read-only tokens skipped**: fork and Dependabot `pull_request` runs are skipped with a notice instead of failing.
- **Outputs**: `status`, `number` and `url`, plus a line in the job summary.

## Usage

```yaml
on: pull_request

concurrency:
  group: report-${{ github.event.pull_request.number }}
  cancel-in-progress: true

jobs:
  report:
    runs-on: ubuntu-latest
    permissions:
      contents: write        # only needed for attachments
      pull-requests: write
    steps:
      - uses: actions/checkout@v7
      # ... produce report.md and screenshots/
      - uses: navidemad/pr-artifact-action@<full commit SHA> # v1.0.0
        with:
          name: Visual diff
          body-file: report.md
          attachments: |
            screenshots/before.png
            screenshots/after.png
```

Pin the action to a full commit SHA with the version in a comment, and let Dependabot update it. A moving tag such as `v1` would let a changed wrapper run with your token.

Reference each attachment from the Markdown with its relative path, such as `![After](./screenshots/after.png)`. The extension replaces it with the uploaded URL. Attachments are only allowed with a Markdown body: at most 50 files, images up to 10 MiB, videos up to 100 MiB. Each line of `attachments` is one path; leading and trailing spaces are trimmed.

Publishing the same `name` again saves a new version of the same artifact, tied to the commit. Use one stable name per report, and one action step per document.

### Inputs

| Input | Default | Description |
|---|---|---|
| `name` | required | Artifact name |
| `body-file` | required | `.md` file, or `.html`/`.htm` for an interactive artifact |
| `attachments` | `""` | Files to upload, one per line |
| `pull-request` | event's pull request | Pull request number |
| `commit` | event's head SHA | Full SHA the report describes. Required outside `pull_request` events. `none` publishes without a commit and without the freshness check |
| `repository` | `github.repository` | `OWNER/REPO` |
| `token` | `github.token` | Needs `pull-requests: write`, and `contents: write` for attachments. A custom token disables the read-only skip |
| `working-directory` | `.` | Base for `body-file` and `attachments` |
| `fail-on-error` | `false` | `true` fails the step when the publication fails |
| `version` / `sha256` | `v0.5.1` | Another `gh-pr-artifact` release, always with the SHA256 of the runner's asset |

### Outputs

| Output | Values |
|---|---|
| `status` | `created`, `updated`, `restored`, `partial` (saved, but an attachment failed), `failed`, `skipped`, `skipped-stale`, `skipped-read-only` |
| `number` | Artifact number, empty when nothing was saved |
| `url` | `https://github.com/OWNER/REPO/pull/N/artifacts/NUMBER`, empty when nothing was saved |

## Events

| Event | What to pass |
|---|---|
| `pull_request` | Nothing: number and head SHA come from the event. Do not pass `github.sha`, which is the merge commit |
| `pull_request_target` | The defaults resolve, but the job checks out the base branch: only publish a report built from the head you name in `commit` |
| `workflow_run`, `push`, `workflow_dispatch` | `pull-request` and `commit` explicitly |
| `merge_group` | Not supported: the group SHA is no pull request's head |

## Pull requests from forks

A `pull_request` run from a fork gets a read-only token, so the action skips it. To report on fork pull requests, build the report in the `pull_request` workflow without secrets, upload it with `actions/upload-artifact`, and publish it from a `workflow_run` workflow:

```yaml
on:
  workflow_run:
    workflows: [Report]
    types: [completed]

jobs:
  publish:
    if: github.event.workflow_run.event == 'pull_request' && github.event.workflow_run.conclusion == 'success'
    runs-on: ubuntu-latest
    permissions:
      actions: read
      pull-requests: write
    steps:
      - uses: actions/download-artifact@v8
        with:
          name: report
          run-id: ${{ github.event.workflow_run.id }}
          github-token: ${{ github.token }}
      - uses: navidemad/pr-artifact-action@<full commit SHA> # v1.0.0
        with:
          name: Report
          body-file: report.md
          pull-request: ${{ github.event.workflow_run.pull_requests[0].number }}
          commit: ${{ github.event.workflow_run.head_sha }}
```

Never check out or execute the pull request's code in this privileged workflow: treat the downloaded report as untrusted data and only publish it. `workflow_run.pull_requests` is empty for fork pull requests; pass the number through a file in the uploaded artifact instead, and check it against `head_sha` (the freshness check does).

## Requirements

- github.com. GitHub Enterprise Server is not supported by `gh-pr-artifact` uploads.
- Linux or macOS runners, X64 or ARM64, with `gh`, `jq` and `curl` (all present on GitHub-hosted runners). Windows is not supported.
- Readers enable **Pull Request Artifacts** under **Feature preview** in their GitHub account. Without it, the **Artifacts** tab does not show.

## Privacy

An artifact is visible to everyone who can read the pull request: on a public repository, to everyone. Uploaded attachments outlive a deleted artifact. Check reports and screenshots for secrets, tokens and personal data before publishing.

## Development

```bash
shellcheck scripts/*.sh tests/*.bash
bats tests
```

The `install` job downloads the real binary on each supported runner. The `self-test` job publishes a real artifact on this repository's own pull requests.

## License

MIT
