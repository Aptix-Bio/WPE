#!/usr/bin/env bash
# Copyright (c) 2026 Aptix Bio. All rights reserved.
#
# The BaseApp's build for one architecture, a phase per step of
# .github/workflows/_build.yml, so the compiler cache is restored before the
# build and saved right after it (ci_runners.md):
#
#   baseapp.sh <x86_64|aarch64> packages | build | cache-stats | check | bundle
#
# The compiler cache is $WORK/state/ccache, which the workflow restores and
# saves through GitHub's cache around the build. A release's run names its tag
# in WPE_TAG (v<version>-<n>, .github/scripts/release_tag.sh), which names the
# bundle; any other run's bundle is named for the WPE version alone. Runs
# outside a runner too, from the repository's root, with flatpak and
# flatpak-builder installed (packages is the runner's own setup, Ubuntu 24.04's).
set -euo pipefail

arch=${1:?architecture: x86_64 or aarch64} phase=${2:?phase}
case $arch in x86_64|aarch64) ;; *) echo "baseapp.sh: unknown architecture $arch" >&2; exit 2 ;; esac

id=com.aptixbio.WPEWebKit.BaseApp
manifest=$id.yml
version=$(.github/scripts/release_tag.sh version)
if [ -n "${WPE_TAG:-}" ]; then
    [[ $WPE_TAG =~ ^v${version//./\.}-[1-9][0-9]*$ ]] || { echo "baseapp.sh: WPE_TAG is '$WPE_TAG'; the manifest pins WPE $version" >&2; exit 2; }
    release=${WPE_TAG#v}
else
    release=$version
fi
branch=$(sed -n "s/^branch: '\(.*\)'$/\1/p" "$manifest")
: "${branch:?$manifest names no branch}"
work=${WORK:-$PWD/_work}
state=$work/state builddir=$work/build repo=$work/repo out=$PWD/out
bundle=$out/$id-$release-$arch.flatpak
# flatpak-builder 1.4.12, built once from upstream's release tarball on Ubuntu
# 24.04 and published in this repository's release flatpak-builder-1.4.12-1,
# with its licenses and source beside it; pinned by SHA-256 per architecture.
# It replaces Flathub's org.flatpak.Builder, whose old builds Flathub deletes
# (on 2026-12-23 the x86_64 build pinned here answered "Server returned status
# 404"). It runs on the runner itself and needs the packages below.
builder_release=https://github.com/Aptix-Bio/WPE/releases/download/flatpak-builder-1.4.12-1
builder_name=flatpak-builder-1.4.12-ubuntu24.04-$arch
declare -A builder_sha256=(
    [x86_64]=71935c61be4f4b7966ed16e013d5d8770da46f302fc7ae41edf0bea3149c5c57
    [aarch64]=3d4a814354d7e74f637d8125d45710983974a411008f9b5c3a91e3cd0e3b9ea9
)
builder_packages=(flatpak ostree debugedit appstream appstream-compose elfutils git patch xz-utils
    libcurl4t64 libjson-glib-1.0-0 libyaml-0-2)
builder=(flatpak-builder)
build_args=(--user --install-deps-from=flathub --ccache --force-clean --disable-rofiles-fuse
    --state-dir="$state" --repo="$repo" --jobs="$(nproc)" "$builddir" "$manifest")
# ccache itself is the SDK's (the runner has none), run on the cache the builder
# fills; no session bus needed (tried with DBUS_SESSION_BUS_ADDRESS unset, 2026-11-15).
sdk=$(sed -n 's/^sdk: //p' "$manifest")//$(sed -n "s/^runtime-version: '\(.*\)'$/\1/p" "$manifest")
ccache_sdk() { flatpak run --user --filesystem="$state/ccache" --env=CCACHE_DIR="$state/ccache" --command=ccache "$sdk" "$@"; }
# The build tree reached 3.7 GB halfway (measured 2026-11-14), the SDK and its
# LLVM extension add about 3 GB, the cache and the bundle about 3 GB more.
needed_gb=25

# apt with one retry through a mirror outside ubuntu.com, as Eclipse2's
# release_target.sh does after a runner's DNS resolved no *.ubuntu.com host for
# over an hour (2026-11-11). kernel.org carries no ubuntu-ports, so an arm64
# runner's ports.ubuntu.com source stays as it is.
fallback_mirror=http://mirrors.edge.kernel.org/ubuntu/
apt_try() { sudo apt-get update -q && sudo apt-get install -y --no-install-recommends "$@"; }
apt_install() {
    apt_try "$@" && return
    [ "$arch" = x86_64 ] || return 1
    echo "baseapp.sh: apt failed through Ubuntu's mirrors; retrying through $fallback_mirror" >&2
    sudo sed -i -E "s#^URIs: .*#URIs: $fallback_mirror#" /etc/apt/sources.list.d/ubuntu.sources
    apt_try "$@"
}

case $phase in
packages)
    # Room for WebKit: the runner's preinstalled toolchains the build never uses.
    sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL /usr/local/share/boost
    apt_install "${builder_packages[@]}"
    # Ubuntu 24.04 confines unprivileged user namespaces through AppArmor,
    # which flatpak-builder's bubblewrap sandbox needs.
    sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0
    flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
    mkdir -p "$work"
    curl -sSfL --retry 3 -o "$work/$builder_name.tar.gz" "$builder_release/$builder_name.tar.gz"
    echo "${builder_sha256[$arch]}  $work/$builder_name.tar.gz" | sha256sum --check --strict
    tar -xzf "$work/$builder_name.tar.gz" -C "$work"
    sudo install -m 0755 "$work/$builder_name/flatpak-builder" /usr/local/bin/flatpak-builder
    free -m
    available=$(df --output=avail -BG "$PWD" | tail -1 | tr -dc 0-9)
    echo "baseapp.sh: ${available} GB free, $(nproc) processors"
    [ "$available" -ge "$needed_gb" ] || { echo "baseapp.sh: ${available} GB free; WebKit needs ${needed_gb} GB" >&2; exit 1; } ;;
build)
    "${builder[@]}" --version
    # Bounded, so the cache stays a few GB; WebKit's objects compressed fill about 1 to 2.
    mkdir -p "$state/ccache"
    printf 'max_size = 4G\n' > "$state/ccache/ccache.conf"
    # The SDK first, for its ccache: this run's hits and misses alone, which
    # cache-stats prints, failed or timed-out builds' too.
    "${builder[@]}" --install-deps-only "${build_args[@]}"
    ccache_sdk --zero-stats
    "${builder[@]}" "${build_args[@]}" ;;
cache-stats)
    # How much of this build the cache served. Only a build that stopped before
    # the SDK was installed has none, and saying so fails nothing.
    if flatpak info --user "$sdk" > /dev/null 2>&1; then ccache_sdk --show-stats
    else echo "baseapp.sh: $sdk is not installed; no compiler cache statistics" >&2; fi ;;
check)
    python3 tests/check_baseapp.py "$builddir" "$arch" "$version" ;;
bundle)
    mkdir -p "$out"
    flatpak build-bundle --arch="$arch" "$repo" "$bundle" "$id" "$branch"
    # A Release asset is at most 2 GiB (Eclipse2's release_export.sh checks the same).
    size=$(stat -c %s "$bundle")
    [ "$size" -gt 0 ] && [ "$size" -lt $((2 << 30)) ] || { echo "baseapp.sh: $bundle is $size bytes" >&2; exit 1; }
    (cd "$out" && sha256sum "$(basename "$bundle")" > "$(basename "$bundle").sha256")
    ls -l "$out" ;;
*) echo "baseapp.sh: unknown phase $phase (packages, build, cache-stats, check, bundle)" >&2; exit 2 ;;
esac
