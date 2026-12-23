# CI Runners — WPE WebKit BaseApp

The rules this repository's runners follow, as Iris-Core applies them,
restated here so this repository stands alone, each with where it lives in
`.github/`. Read this
before writing or changing a workflow.

This repository is public, partly so its standard GitHub-hosted runners are
free (it holds nothing proprietary): 4
CPUs, 16 GB of memory and a 14 GB SSD, x86_64 (`ubuntu-24.04`) and arm64
(`ubuntu-24.04-arm`) (GitHub's runner reference and billing pages, read
2026-11-15). A runner still does only work whose result is wanted, and never
the same work twice: one WebKit build takes hours.

## When a runner runs

| Rule | Here |
|---|---|
| Only where a result is wanted: non-draft pull requests, releases, by hand. Never on a branch push or for documents only | `ci.yml`: `pull_request` (not drafts) and `workflow_dispatch`; its `changes` job builds nothing for a change to documents alone, and `ci-result` reports either way. `release.yml` is the only way a release builds: by hand, from `main`; it calls `_build-release.yml`, which has no trigger of its own |
| A new commit cancels its pull request's running run | `ci.yml` `concurrency` |
| Serialize only what must be | `release.yml`: the `release` group on the `tag` job only |
| Cheapest first | Both cells are Linux at the same price, so they run side by side; the package check's own tests run before either (`ci.yml` `tests`), since a broken check would pass a broken build |
| Prove it locally first, and check that the local run can fail as the runner would | The manifest's aarch64 build was proven on an Arch Linux ARM machine (Iris-Core's Flatpak, 2026-11-14), where it also failed as a runner would: out of memory at three jobs, a BTI fault, a deleted library. x86_64 cannot be built locally there, so `tests/check_baseapp.py` asserts what matters directly on every build: the library a file and stripped, no BTI on aarch64, no X11, the headers and pkg-config files at the pinned version. Its rules are tested on fake folders (`tests/test_check_baseapp.py`) |

## Workflows are modules

| Rule | Here |
|---|---|
| A module (`workflow_call` only) starts with `_`; an entry point does not | `_build.yml` (one architecture) and `_build-release.yml` (both, then the Release) are modules; `ci.yml` and `release.yml` are entry points. Composite actions, when there are any, are modules too |
| One reusable workflow per build, called per architecture | `_build.yml`, called by `ci.yml` and `_build-release.yml` once per architecture, with what differs as inputs (the release's tag, the bundle's retention) |
| Tags are counted, never typed, so a release's name cannot be mistyped or reused | `release.yml`'s `tag` job tags `v<WPE version>-<build>`: the version the manifest pins, the build number one more than that version's highest tag (`.github/scripts/release_tag.sh`, tested by `tests/test_release_tag.py`) |
| Commands in a script, not YAML | `.github/scripts/baseapp.sh`, one phase a step (`packages`, `build`, `cache-stats`, `check`, `bundle`); shellcheck-clean, runnable outside a runner |
| Prebuilt over built | The Freedesktop SDK and its LLVM extension come prebuilt from Flathub, and flatpak-builder from this repository's release `flatpak-builder-1.4.12-1` (built once from upstream's source, since Flathub deletes its old builds); WPE is built here precisely so Iris-Core's builds get it prebuilt |

## Caches

| Rule | Here |
|---|---|
| Caches in GitHub's cache | The compiler cache (ccache, through flatpak-builder) is one GitHub cache entry per run attempt and architecture, `wpe-ccache-<arch>-<run id>-<attempt>`, the newest restored by its prefix; the attempt is in the key because an entry cannot be overwritten and a re-run keeps its run's ID. A cache belongs to the ref that saved it, so a pull request reads its own and `main`'s, and only a release on `main` fills `main`'s. The workflows hold no cloud credential. **What it costs:** GitHub deletes an entry not read for 7 days and holds 10 GB a repository by default, evicting the oldest past that ([GitHub's dependency caching reference](https://docs.github.com/en/actions/reference/workflows-and-actions/dependency-caching), usage limits and eviction policy). Releases come only when the WPE pin moves, usually further apart than 7 days, so most release builds start cold; a pull request's later runs within a week reuse its earlier ones. That is accepted for a build that runs only on a version change |
| Restore first, save as soon as filled; partial work with `always()` | `_build.yml`: restored before the build; saved right after it under `always()`. The build step's timeout (300 minutes) is shorter than the job's (345), so a build that runs long still saves what it compiled |
| Keys from content | A WPE pin bump changes the sources ccache hashes; ccache itself keys each object by its preprocessed source and flags, so one cache line per architecture serves every release |
| Keep what passed, briefly; every upload names its retention | A pull request's bundles: 2 days. A release's: 1 day, until the Release has them |

## Robustness

| Rule | Here |
|---|---|
| Pin what can move | Runner images (`ubuntu-24.04`, `ubuntu-24.04-arm`); actions by commit SHA, updated by Dependabot; flatpak-builder by its release archive's SHA-256 per architecture; WPE, Ruby and libyaml by version and SHA-256 |
| Survive a mirror outage | `baseapp.sh` `apt_install`: one retry through kernel.org's Ubuntu mirror (x86_64; kernel.org has no ubuntu-ports) |
| Bound everything | A timeout on every job and on the build step; `WEBKIT_NINJA_LINK_MAX=1`, one WebKit link at a time in 16 GB; `packages` fails unless 25 GB of disk is free |
| Fail loudly | `check_baseapp.py` before bundling; the bundle must be non-empty and under GitHub's 2 GiB asset limit; `release.yml` checks both architectures and their SHA-256s before it publishes, and a tag that exists already fails at its creation |
