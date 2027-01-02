#!/bin/sh
# Installs Mote @VERSION@ for macOS or Linux, or upgrades to it:
#
#     curl -fsSL https://github.com/mote-lang/mote/releases/latest/download/install.sh | bash
#
# It needs no administrator, and changes only two folders:
#     ~/.mote          the versions of Mote. MOTE_HOME names another folder
#     ~/.local/bin     gets the link `mote`. MOTE_BIN names another folder
# To remove Mote, delete ~/.mote and ~/.local/bin/mote.
#
# tools/package.py writes the version and the checksums into this file, so each release has its own. Everything is in one
# function that the last line calls. So if only a part of this file arrives, nothing happens.

fail() {
    echo "mote: $1" >&2
    exit 1
}

# Can the Mote in the folder $1 compile and run a program?
works() {
    [ "$(echo 'import std/strings; void main() { print(strings.upper("works")); }' |
        "$1/bin/mote" run - 2>/dev/null)" = WORKS ]
}

main() {
    set -eu
    version='@VERSION@'
    store=${MOTE_STORE:-https://github.com/mote-lang/mote/releases} # the tests use a folder

    note=
    case $(uname -s)-$(uname -m) in
    Darwin-x86_64) system=mac-x86_64 sum='@mac@' ;;
    Darwin-arm64)
        system=mac-x86_64 sum='@mac@'
        arch -x86_64 /usr/bin/true 2>/dev/null ||
            fail 'on this Mac, Mote needs Rosetta. To install that: softwareupdate --install-rosetta'
        note='This is the version for Intel processors, which runs with Rosetta. That was not tried yet.'
        ;;
    Linux-x86_64 | Linux-amd64) system=linux-x86_64 sum='@linux@' ;;
    Linux-aarch64 | Linux-arm64) system=linux-arm64 sum='@arm@' ;;
    *) fail "there is no package for this system, $(uname -s) on $(uname -m)" ;;
    esac
    [ ${#sum} -eq 64 ] || fail 'this file has no checksum for this system. Take the one from a release'
    for tool in curl tar gzip; do
        command -v $tool >/dev/null || fail "$tool is needed, and was not found"
    done

    home=${MOTE_HOME:-${HOME:?}/.mote}
    bin=${MOTE_BIN:-${HOME:?}/.local/bin}
    mkdir -p "$home/versions" "$bin" || fail 'these folders cannot be made'
    home=$(cd "$home" && pwd)
    bin=$(cd "$bin" && pwd)
    name=mote-$version-$system
    place=$home/versions/$name

    # Never replace a `mote` that something else put there.
    before=
    if [ -L "$bin/mote" ]; then before=$(readlink "$bin/mote"); fi
    case $before in
    "$home"/versions/*/bin/mote) before=${before%/bin/mote} ;;
    *) [ ! -L "$bin/mote" ] && [ ! -e "$bin/mote" ] ||
        fail "$bin/mote is there already, and is not from this installer. Remove it, or set MOTE_BIN to another folder" ;;
    esac

    if [ "$before" = "$place" ] && works "$place"; then
        echo "Mote $version is installed already."
    else
        if ! works "$place"; then
            temp=$home/versions/.new-$$
            trap 'rm -rf "$temp"' EXIT
            trap 'exit 1' HUP INT TERM
            mkdir "$temp"
            echo "Downloading Mote $version for $system"
            curl -fsSL --retry 3 -o "$temp/package" "$store/download/v$version/$name.tar.gz" ||
                fail 'the package cannot be downloaded. Nothing was changed'
            found=$( (sha256sum "$temp/package" 2>/dev/null || shasum -a 256 "$temp/package") | cut -d ' ' -f 1)
            [ "$found" = "$sum" ] || fail 'the package does not have the right checksum. Nothing was changed'
            tar -xzf "$temp/package" -C "$temp" || fail 'the package cannot be unpacked. Nothing was changed'
            works "$temp/$name" || fail 'this version does not work on this computer. Nothing was changed'
            rm -rf "$place" # only if it was damaged
            mv "$temp/$name" "$place"
        fi
        # `mv` replaces the link in one step, so there is a complete `mote` at every moment.
        ln -s "$place/bin/mote" "$bin/.mote-$$"
        mv -f "$bin/.mote-$$" "$bin/mote"
        echo "Mote $version is installed: $bin/mote"
        [ -z "$note" ] || echo "$note"

        # Keep the version that was used before, and remove older ones.
        if [ "$before" != "$place" ]; then
            for old in "$home"/versions/mote-*; do
                [ "$old" = "$place" ] || [ "$old" = "$before" ] || rm -rf "$old"
            done
        fi
    fi
    printf '%s\n' "$bin" >"$home/bin-folder" # for `mote upgrade`

    if [ "$(command -v mote || true)" != "$bin/mote" ]; then
        echo 'To start it as `mote`, add this line to the settings of your shell, such as ~/.zshrc or ~/.bashrc:'
        echo "    export PATH=\"$bin:\$PATH\""
    fi
}

main
