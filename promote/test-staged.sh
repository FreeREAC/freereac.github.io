#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# test-staged.sh rpm|deb <checkout of Open-Mixer/.github>: staged.sh, and the shared collect.py it feeds, on a small channel
# made here: source "one" with two packages and source "two" at the SAME version, for two processors, signed with a key made
# for the test. Run in a Fedora container for rpm and a Debian one for deb.
# PRE: rpm-build, rpm-sign, gnupg, python3 (rpm) or dpkg-dev, gnupg, gpgv, python3 (deb).
# POST: exit 0 when every case answered as it must; each case that did not is named.
# shellcheck disable=SC2329 # the functions that are a case are called by "passes" and "says"
set -euo pipefail
kind=${1:?rpm or deb} shared=$(readlink -f "${2:?the checkout of Open-Mixer/.github}")
here=$(dirname "$(readlink -f "$0")")
w=$(mktemp -d); trap 'gpgconf --kill gpg-agent 2>/dev/null || true; rm -rf "$w"' EXIT
export GNUPGHOME=$w/gnupg PROMOTE_FROZEN=$here/frozen.txt; mkdir -m 700 "$GNUPGHOME"
bad=0 ch=$w/channel
passes() { local n=$1; shift; if "$@" > "$w/out" 2>&1; then echo "ok   $n"; else echo "FAIL $n"; sed 's/^/     /' "$w/out"; bad=1; fi; }
says() { local n=$1 words=$2; shift 2 # the command is refused, and says why
    if "$@" > "$w/out" 2>&1; then echo "FAIL $n: it passed"; bad=1
    elif grep -qF -- "$words" "$w/out"; then echo "ok   $n"
    else echo "FAIL $n: refused without '$words'"; sed 's/^/     /' "$w/out"; bad=1; fi; }
key() { gpg --batch --quiet --passphrase '' --quick-gen-key "$1 <$1@example.org>" ed25519 sign never; gpg --armor --export "$1" > "$w/$1.asc"; }
key channel; key stranger

if [ "$kind" = rpm ]; then
    release=45 arches=(x86_64 aarch64) names="one one-tools"
    make_rpms() { # <source> <version> <subpackage>...
        { printf 'Name: %s\nVersion: %s\nRelease: 1%%{?dist}\nSummary: test\nLicense: MIT\n%%description\ntest\n%%files\n' "$1" "$2"
          for a in "${@:3}"; do printf '%%package %s\nSummary: test\n%%description %s\ntest\n%%files %s\n' "$a" "$a" "$a"; done; } > "$w/$1.spec"
        for a in "${arches[@]}"; do
            rpmbuild -ba --quiet --target "$a" --define "_topdir $w/build" --define 'dist .fc45' --define 'debug_package %{nil}' "$w/$1.spec"
            mkdir -p "$ch/staging/rpm/fedora/45/$a"; mv "$w/build/RPMS/$a"/*.rpm "$ch/staging/rpm/fedora/45/$a/"
        done
        mkdir -p "$ch/staging/rpm/fedora/45/SRPMS"; mv "$w/build/SRPMS"/*.rpm "$ch/staging/rpm/fedora/45/SRPMS/"
    }
    sign() { rpmsign --addsign --define "_openpgp_sign_id $1" --define "_gpg_name $1" "${@:2}" > /dev/null; }
    make_rpms one 1.2.0 tools debuginfo; make_rpms two 1.2.0
    mapfile -t made < <(find "$ch" -name '*.rpm'); sign channel "${made[@]}"
    # what the channel serves: the last version, and an older one in a release nothing builds any more
    mkdir -p "$ch"/rpm/fedora/{44,45}/{x86_64,SRPMS}
    touch "$ch"/rpm/fedora/44/x86_64/one-1.0.0-1.fc44.x86_64.rpm "$ch"/rpm/fedora/45/{x86_64/one-1.1.0-1.fc45.x86_64,SRPMS/one-1.1.0-1.fc45.src}.rpm
    lost=$ch/staging/rpm/fedora/45/aarch64/one-tools-1.2.0-1.fc45.aarch64.rpm
else
    release=trixie arches=(amd64 arm64) names="one-dev one1"
    make_deb() { # <package> <source or empty> <version> <architecture>
        local d=$w/deb/$1_$3_$4 to=$ch/staging/deb/debian/trixie/$4
        mkdir -p "$d/DEBIAN" "$to"
        { printf 'Package: %s\nVersion: %s\nArchitecture: %s\nMaintainer: test <test@example.org>\nDescription: test\n' "$1" "$3" "$4"
          [ -z "$2" ] || printf 'Source: %s\n' "$2"; } > "$d/DEBIAN/control"
        dpkg-deb --build "$d" "$to/$1_$3_$4.deb" > /dev/null
    }
    index() ( # <key>: the index of the staging suite as the publish makes it
        cd "$ch/staging/deb/debian/trixie"; rm -f InRelease
        dpkg-scanpackages -m . 2>/dev/null > Packages
        printf 'Suite: trixie\nSHA256:\n %s %s Packages\n' "$(sha256sum < Packages | cut -d' ' -f1)" "$(stat -c %s Packages)" |
            gpg --batch --local-user "$1" --clearsign > InRelease 2>/dev/null )
    for a in "${arches[@]}"; do make_deb one1 one 1.2.0 "$a"; make_deb one1-dbgsym one 1.2.0 "$a"; make_deb two '' 1.2.0 "$a"; done
    make_deb one-dev one 1.2.0 all
    index channel
    mkdir -p "$ch"/deb/debian/{bookworm,trixie}/amd64
    touch "$ch"/deb/debian/bookworm/amd64/one1_1.0.0_amd64.deb "$ch"/deb/debian/trixie/amd64/one1_1.1.0_amd64.deb
    printf 'Package: one1\nSource: one\nVersion: 1.1.0\n' > "$ch/deb/debian/trixie/Packages"
    lost=$ch/staging/deb/debian/trixie/arm64/one1_1.2.0_arm64.deb
fi
staged() { "$here/staged.sh" "$@"; }
collect() { rm -rf "$w/got"; python3 -I "$shared/.github/actions/promote-staged/collect.py" "$ch" "$kind" --name one --version 1.2.0 \
    --binaries "$names" --releases "$release" --arches "${arches[*]}" --commit real --out "$w/got"; }
gives() { [ "$("${@:2}" | xargs)" = "$1" ]; }

passes "two packages are found, each with its release" gives "$kind one 1.2.0 $release $kind two 1.2.0 $release" staged plan "$ch" one@1.2.0 two@1.2.0
says "a version that is not staged" "holds no one 1.3.0" staged plan "$ch" one@1.3.0
says "a longer version is not the one asked for" "holds no one 1.2" staged plan "$ch" one@1.2
says "a package that is not there at all" "staging/ holds no three 1.2.0" staged plan "$ch" three@1.2.0
says "a package named twice" "named twice" staged plan "$ch" one@1.2.0 one@1.2.0
# shellcheck disable=SC2016 # the text itself is the case
says "a name that is no package name" "is not <source package>@<version>" staged plan "$ch" 'one@1.2.0;id' '$(id)@1'
says "no package" "no package is named" staged plan "$ch"
passes "the packages of one source, without its debug packages and without the other source" gives "$names" staged binaries "$kind" "$ch" one 1.2.0
mv "$lost" "$w/lost"
says "a package that one processor lacks" "holds no" collect
mv "$w/lost" "$lost"
passes "the whole set is collected, past the release nothing builds any more" collect
passes "the other source at the same version is left out" staged only "$kind" "$w/got" one
passes "nothing of the other source is left" gives "" find "$w/got" -name 'two*'
passes "the channel's key vouches for the set" staged vouch "$kind" "$ch" "$w/channel.asc" "$w/got"
says "a key that is not the channel's vouches for nothing" "refused" staged vouch "$kind" "$ch" "$w/stranger.asc" "$w/got"
if [ "$kind" = rpm ]; then
    rpmsign --delsign "$w/got/one-1.2.0-1.fc45.x86_64.rpm" > /dev/null
    says "an rpm without a signature" "refused one-1.2.0-1.fc45.x86_64.rpm" staged vouch rpm "$ch" "$w/channel.asc" "$w/got"
    sign stranger "$w/got/one-1.2.0-1.fc45.x86_64.rpm"
    says "an rpm signed with another key" "refused one-1.2.0-1.fc45.x86_64.rpm" staged vouch rpm "$ch" "$w/channel.asc" "$w/got"
    rm "$ch"/staging/rpm/fedora/45/SRPMS/one-1.2.0-1.fc45.src.rpm
    says "a kind the channel serves and staging lacks" "the channel serves one as rpm" staged plan "$ch" one@1.2.0
else
    suite=$ch/staging/deb/debian/trixie other=$w/deb/one1_1.2.0_arm64
    echo 'Homepage: https://example.org' >> "$other/DEBIAN/control"
    dpkg-deb --build "$other" "$w/got/trixie/one1_1.2.0_arm64.deb" > /dev/null
    says "a deb that is not the one the index names" "refused trixie/one1_1.2.0_arm64.deb" staged vouch deb "$ch" "$w/channel.asc" "$w/got"
    cp "$w/got/trixie/one1_1.2.0_arm64.deb" "$suite/arm64/"; cp "$suite/InRelease" "$w/InRelease"; index channel; cp "$w/InRelease" "$suite/InRelease"
    says "a deb changed together with its index" "is not the file its InRelease names" staged vouch deb "$ch" "$w/channel.asc" "$w/got"
    index stranger
    says "an index signed with another key" "is not signed with the channel's key" staged vouch deb "$ch" "$w/channel.asc" "$w/got"
    rm "$ch"/staging/deb/debian/trixie/Packages
    says "a kind the channel serves and staging lacks" "the channel serves one as deb" staged plan "$ch" one@1.2.0
fi
exit "$bad"
