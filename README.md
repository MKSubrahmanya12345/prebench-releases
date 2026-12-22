# PreBench releases

This public repo builds and publishes the PreBench desktop installers. It holds no
app code: the app and its agent live in private repos and are checked out at build
time with read-only deploy keys.

Download PreBench at **https://prebench.space/download**. The files are served from
`dl.prebench.space` (Cloudflare R2). [RELEASES.md](RELEASES.md) lists every release.

## How a release happens

1. In the PreBench repo, run `scripts/release.sh X.Y.Z`. It bumps the version, pushes,
   and starts [`release.yml`](.github/workflows/release.yml) here with the exact app
   and agent commits.
2. Linux, Windows and macOS build in parallel. Each uploads its installers, update
   bundle and checksum list to `releases/vX.Y.Z/` in R2.
3. When Linux and Windows are done (macOS is optional), the finalize job copies the
   release to `releases/latest/`, writes `releases/latest.json`, deletes all but the
   two newest releases to stay inside R2's free 10 GB, and records the release in
   RELEASES.md.

Installed apps find updates through `prebench.space/api/update/<os>`, which redirects
to `releases/latest/update-manifest-<os>.json`.

[`keepalive.yml`](.github/workflows/keepalive.yml) pings the account service every
14 minutes so it does not fall asleep on Render's free plan.

## Secrets

| Secret | What it is |
| --- | --- |
| `PREBENCH_DEPLOY_KEY` | Private half of a read-only deploy key on the PreBench repo |
| `AGENT_DEPLOY_KEY` | Private half of a read-only deploy key on prebench-admin |
| `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_BUCKET`, `R2_PUBLIC_URL` | Cloudflare R2 API token with Object Read and Write on the release bucket, and the bucket's public URL |

Only people with write access can run the workflows. There is no `pull_request`
trigger, so a fork cannot run them with these secrets. Nothing is uploaded as a
GitHub artifact.
