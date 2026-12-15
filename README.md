# pr-artifact-action

Publish a Markdown or HTML report to a pull request's **Artifacts** tab from GitHub Actions.

[Pull request artifacts](https://docs.github.com/pull-requests/how-tos/review-pull-requests/adding-artifacts-to-a-pull-request) are in public preview. This action wraps the [`gh-pr-artifact`](https://github.com/github/gh-pr-artifact) extension and adds what each workflow would otherwise rewrite:

- **Pinned binary**: the release asset is downloaded and checked against a SHA256 before it runs. A mismatch always fails the step.
- **No stale reports**: when the pull request has moved past the commit the report describes, nothing is published.
- **Never blocks a pull request**: a failed publication only warns, unless `fail-on-error: true`.
- **Read-only tokens skipped**: fork and Dependabot `pull_request` runs are skipped with a notice instead of failing.
- **Outputs**: `status`, `number` and `url`, plus a link in the job summary.

## Usage

```yaml
on: pull_request

permissions:
  contents: write        # only needed for attachments
  pull-requests: write

jobs:
  report:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      # ... produce report.md and screenshots/
      - uses: navidemad/pr-artifact-action@v1
        with:
          name: Visual diff
          body-file: report.md
          attachments: |
            screenshots/before.png
            screenshots/after.png
```

Reference each attachment from the Markdown with its relative path, such as `![After](./screenshots/after.png)`. The extension replaces it with the uploaded URL. Attachments are only allowed in Markdown artifacts. Images are limited to 10 MiB and videos to 100 MiB, with at most 50 files per artifact.

Publishing the same `name` again saves a new version of the same artifact, tied to the commit. Use one stable name per report.

### Inputs

| Input | Default | Description |
|---|---|---|
| `name` | required | Artifact name |
| `body-file` | required | `.md` file, or `.html`/`.htm` for an interactive artifact |
| `attachments` | `""` | Files to upload, one per line |
| `pull-request` | event's pull request | Pull request number |
| `commit` | event's head SHA | Full SHA the report describes. Empty string to skip the freshness check |
| `repository` | `github.repository` | `OWNER/REPO` |
| `token` | `github.token` | Needs `pull-requests: write`, and `contents: write` for attachments |
| `working-directory` | `.` | Base for `body-file` and `attachments` |
| `fail-on-error` | `false` | Fail the step when the publication fails |
| `version` / `sha256` | `v0.5.1` | Another `gh-pr-artifact` release, with the SHA256 of the runner's asset |

### Outputs

| Output | Values |
|---|---|
| `status` | `created`, `updated`, `partial` (saved, but an attachment failed), `failed`, `skipped-stale`, `skipped-read-only` |
| `number` | Artifact number |
| `url` | `https://github.com/OWNER/REPO/pull/N/artifacts/NUMBER` |

## Pull requests from forks

A `pull_request` run from a fork gets a read-only token, so the action skips it. To report on fork pull requests, build the report in the `pull_request` workflow, upload it with `actions/upload-artifact`, and publish it from a `workflow_run` workflow, which has a write token. Pass `pull-request` and `commit` explicitly there. Treat the downloaded report as untrusted data: publish it, but never execute it.

## Viewing artifacts

During the preview, each reader enables **Pull Request Artifacts** under **Feature preview** in their GitHub account. Without it, the **Artifacts** tab does not show.

## Privacy

An artifact is visible to everyone who can read the pull request. On a public repository, that means everyone. Check reports and screenshots for secrets, tokens and personal data before publishing.

## Development

```bash
shellcheck scripts/*.sh tests/*.bash
bats tests
```

The `self-test` job publishes a real artifact on this repository's own pull requests.

## License

MIT
