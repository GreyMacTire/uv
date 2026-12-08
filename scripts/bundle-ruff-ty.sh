#!/usr/bin/env sh
## Add `ruff` and `ty` for a target to the directory of `uv`, for a release archive.
##
## This build cannot download either binary, so `uv format` and `uv check` run them from the
## directory of the `uv` executable. The binaries are the official Astral releases.
##
## Usage:
##
##   $ scripts/bundle-ruff-ty.sh <target> <directory>
##
## The executables of the target triple are placed in the directory, which is created if needed.
## Next to `uv` and `uvx`, they are every file the archive needs.
##
## A new version of either binary needs its version and the checksums of its four archives below.
## The release publishes each checksum in a `.sha256` file next to the archive.

set -eu

RUFF_VERSION="0.15.22"
TY_VERSION="1.1.0"
RELEASES="https://releases.astral.sh/github"

if [ "$#" -ne 2 ]; then
    echo "Usage: $0 <target> <directory>" >&2
    exit 2
fi

target=$1
directory=$2

# The Windows archives are zip files with the executable alone. The others are tarballs with the
# executable in a directory named after the archive.
executable_suffix=""
archive_extension="tar.gz"
case "$target" in
    *-windows-*)
        executable_suffix=".exe"
        archive_extension="zip"
        ;;
esac

# The SHA256 checksums of the release archives, by binary and target. An archive without one is
# not used.
archive_sha256() {
    case "$1 $2" in
        # ruff 0.15.22
        "ruff x86_64-unknown-linux-gnu")
            echo "d535a4be6504146e757eff67b992f11a293a7a108be22e2a5898b32c32565996"
            ;;
        "ruff x86_64-pc-windows-msvc")
            echo "6e5419593984941405e9add902e89c6ea4af87d97919ac5ef82e1bc4e43bbd8d"
            ;;
        "ruff x86_64-apple-darwin")
            echo "687a9ceb88ab85dab061026d5017218225a481121b1a40862cc8f92b56f18090"
            ;;
        "ruff aarch64-apple-darwin")
            echo "a2881af26fd1d19f4932c4ddf1e70b4e0efcf48513c5dae082564e03f0b467a3"
            ;;
        # ty 1.1.0
        "ty x86_64-unknown-linux-gnu")
            echo "097a284d737e32e26cd7eed8b2677516edaa960a91a9dc961356af5cbc7bc4c1"
            ;;
        "ty x86_64-pc-windows-msvc")
            echo "cc813cf1a44aab0e331010712cb805837ea8c670f8e3123cc84a69902c2d401b"
            ;;
        "ty x86_64-apple-darwin")
            echo "ca55cda4d53fbc120570770d09533aca2bffe21a95f0ca4a0a6674fb09f08381"
            ;;
        "ty aarch64-apple-darwin")
            echo "851da936d2215a7337607d92bff755d54f31064c1aabd14493b09f520b00306b"
            ;;
        *)
            echo "No checksum of $1 for $2" >&2
            return 1
            ;;
    esac
}

sha256() {
    if command -v sha256sum > /dev/null 2>&1; then
        sha256sum "$1"
    else
        # macOS
        shasum -a 256 "$1"
    fi | cut -d ' ' -f 1
}

mkdir -p "$directory"
# The script works in a temporary directory, so the destination is resolved first.
directory=$(cd "$directory" && pwd)
temporary_directory=$(mktemp -d)
trap 'rm -rf "$temporary_directory"' EXIT
cd "$temporary_directory"

for binary in ruff ty; do
    case "$binary" in
        ruff) version="$RUFF_VERSION" ;;
        ty) version="$TY_VERSION" ;;
    esac
    archive="$binary-$target.$archive_extension"
    curl -fsSL --retry 10 -o "$archive" \
        "$RELEASES/$binary/releases/download/$version/$archive"
    expected=$(archive_sha256 "$binary" "$target")
    actual=$(sha256 "$archive")
    if [ "$actual" != "$expected" ]; then
        echo "$archive: SHA256 mismatch, expected $expected, got $actual" >&2
        exit 1
    fi
    case "$archive_extension" in
        tar.gz)
            tar xzf "$archive"
            unpacked="$binary-$target/$binary"
            ;;
        zip)
            7z x "$archive" > /dev/null
            unpacked="$binary"
            ;;
    esac
    cp "$unpacked$executable_suffix" "$directory/"
done

echo "Added ruff $RUFF_VERSION and ty $TY_VERSION for $target to $directory"
