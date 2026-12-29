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
3. When Windows is done (Linux and macOS are optional), the finalize job copies the
   release to `releases/latest/`, writes `releases/latest.json`, deletes all but the
   two newest releases and any Arduino core archive they no longer use, to stay inside
   R2's free 10 GB, and records the release in RELEASES.md.

Installed apps find updates through `prebench.space/api/update/<os>`, which redirects
to `releases/latest/update-manifest-<os>.json`.

[`update-web.yml`](.github/workflows/update-web.yml) puts a version on app.prebench.space.
With no inputs it ships the newest `main` of the app and the agent. It builds on the web
server, which keeps the build log (`~/web-build.log`).

[`keepalive.yml`](.github/workflows/keepalive.yml) pings the account service every
14 minutes so it does not fall asleep on Render's free plan.

## Why a release is fast, and when it is not

A release used to take about 50 minutes. Most of that was the Arduino cores (ESP32, RP2040,
AVR, several GB of toolchains) being installed, packed and uploaded again for every
release, twice on Linux. Now:

- **Cores are stored once per version.** `scripts/build-arduino-cores.sh` reads the newest
  stable version of each core from the Arduino indexes and looks for
  `cores/shared/<platform>/<vendor>-<version>.tar.gz` in R2 (with a `.json` beside it
  holding the sha256 and size). If it is there, the build skips the install, the packing
  and the upload. If not, it installs that exact version, packs it, checks it, uploads it,
  and writes the `.json` last.
- **Each platform publishes its core list** as `releases/<tag>/arduino-cores-<platform>.json`.
  Finalize deletes any `cores/shared/` archive that no kept release lists.
- **The compiled agent is cached** in Actions per agent commit. The cache holds only the
  compiled modules, which ship in the public installers anyway, never the agent source.
- **Linux stages once** for both the `.tar.gz` and the `.deb` (`PREBENCH_KEEP_STAGE=1`, then
  `PREBENCH_REUSE_STAGE=1`), packs with pigz, and builds the `.deb` with `xz -1`.
- **Windows zips with 7-Zip** instead of PowerShell's `Compress-Archive`.

Measured times:

| Release | Linux | Windows | macOS arm64 | macOS x64 | Whole run |
| --- | --- | --- | --- | --- | --- |
| v0.1.51, before | 32 min | 36 min | 4 min | 9 min | about 50 min |
| v0.1.53, caches warm on Linux | 3 min | 27 min (first Windows core pack) | 3 min | 7.5 min | 29 min |

A run is slow again only when something has to be built for the first time on a
platform. That happens when a new version of a core is published upstream, which costs
10 to 20 minutes once, or when the agent changes, which costs 1 to 3 minutes to compile.
Actions minutes in the public repo are free either way.

## Secrets

| Secret | What it is |
| --- | --- |
| `PREBENCH_DEPLOY_KEY` | Private half of a read-only deploy key on the PreBench repo |
| `AGENT_DEPLOY_KEY` | Private half of a read-only deploy key on prebench-admin |
| `SITE_DEPLOY_KEY` | Private half of a read-only deploy key on prebench-site (its `web-app/` holds the build files) |
| `STUDIO_SSH_KEY`, `STUDIO_KNOWN_HOSTS` | SSH key that can only submit a web build to the web server, and that server's host keys |
| `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_BUCKET`, `R2_PUBLIC_URL` | Cloudflare R2 API token with Object Read and Write on the release bucket, and the bucket's public URL |

Only people with write access can run the workflows. There is no `pull_request`
trigger, so a fork cannot run them with these secrets. Nothing is uploaded as a
GitHub artifact.
