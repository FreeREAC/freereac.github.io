#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# staged.sh: what .github/workflows/publish-staged.yml asks about the finished packages in staging/ of this repository.
# It names no package, builds nothing, signs nothing and writes nothing to the channel.
#
#   staged.sh plan <checkout> <name>@<version>...
#       One line "<rpm|deb> <name> <version> <releases, with commas>" for each package and each kind it is staged for.
#       <name> is the SOURCE package. Refused, naming the case: anything that is not <name>@<version>, a package named
#       twice, one that is not staged at all, and one the channel serves as rpm or as deb that is not staged as that kind.
#   staged.sh binaries rpm|deb <checkout> <name> <version>
#       The packages in staging/ built from that source at that version, one a line, without the debug packages.
#   staged.sh only rpm|deb <dir> <name>
#       Takes the packages of every other source out of <dir>, naming each: two sources can have the same version.
#   staged.sh vouch rpm|deb <checkout> <key file> <dir>
#       Every package of <dir> is vouched for by the channel's key, or the call fails naming those that are not: an rpm by
#       its own signature, a deb by its SHA256 in the Packages of staging/ that the signed InRelease names. The publish
#       signs an rpm that carries no signature, so an unsigned one must stop here.
#   staged.sh install rpm|deb files|channel <dir>
#       Installs the packages of <dir> for this release and processor, all in one transaction, without the source and the
#       debug packages: the files themselves, or the same versions from the channel, tried until the channel serves them.
set -euo pipefail
usage() { sed -n '5,/^set -/p' "$0" | sed '$d; s/^# \{0,1\}//' >&2; exit 2; }
refuse() { echo "refused: $*" >&2; exit 1; }

# "<package> <version>" of every package of source <name> in a Packages file, of one version when it is given
debs() { # <Packages> <name> [<version>]
    awk -v name="$2" -v ver="${3:-}" '
        function row() {
            if (p != "" && (s == "" ? p : s) == name && (ver == "" || v == ver || index(v, ver "-") == 1)) print p, v
            p = s = v = "" }
        /^Package: / {p = $2} /^Source: / {s = $2} /^Version: / {v = $2} /^$/ {row()} END {row()}' "$1"
}

# the source package an rpm or a deb was built from
source_of() { # rpm|deb <file>
    local s
    if [ "$1" = rpm ]; then
        s=$(rpm -qp --nosignature --qf '%{SOURCERPM}' "$2")
        [ "$s" != "(none)" ] || { rpm -qp --nosignature --qf '%{NAME}' "$2"; return; }
        printf '%s' "${s%-*-*}"
    else
        s=$(dpkg-deb -f "$2" Source)
        [ -n "$s" ] || s=$(dpkg-deb -f "$2" Package)
        printf '%s' "${s%% *}"
    fi
}

releases_of() { # rpm|deb <tree> <name> [<version>]: the releases of the tree that hold the source package
    local f d
    if [ "$1" = rpm ]; then
        for f in "$2"/fedora/*/SRPMS/"$3"-*.src.rpm; do
            d=${f##*/}
            [[ ${d#"$3-"} =~ ^([0-9][^-]*)-[0-9][0-9.]*\.fc[0-9]+\.src\.rpm$ ]] || continue
            [ "${BASH_REMATCH[1]}" = "${4:-${BASH_REMATCH[1]}}" ] || continue
            d=${f%/SRPMS/*}; echo "${d##*/}"
        done
    else
        for f in "$2"/debian/*/Packages; do
            [ -f "$f" ] && [ -n "$(debs "$f" "$3" "${4:-}")" ] || continue
            d=${f%/Packages}; echo "${d##*/}"
        done
    fi | sort -u
}

plan() { # <checkout> <name>@<version>...
    local root=$1 p name version kind releases found seen=' '
    shift
    [ "$#" -gt 0 ] || refuse "no package is named"
    for p in "$@"; do
        [[ $p =~ ^([a-z0-9][a-z0-9+.-]*)@([0-9][0-9A-Za-z.+~]*)$ ]] || refuse "'$p' is not <source package>@<version>"
        name=${BASH_REMATCH[1]} version=${BASH_REMATCH[2]} found=
        [[ $seen != *" $name "* ]] || refuse "$name is named twice"
        seen+="$name "
        for kind in rpm deb; do
            releases=$(releases_of "$kind" "$root/staging/$kind" "$name" "$version" | paste -sd,)
            if [ -n "$releases" ]; then
                found=1; echo "$kind $name $version $releases"
            elif [ -n "$(releases_of "$kind" "$root/$kind" "$name")" ]; then
                refuse "the channel serves $name as $kind and staging/$kind holds no $name $version"
            fi
        done
        [ -n "$found" ] || refuse "staging/ holds no $name $version"
    done
}

binaries() { # rpm|deb <checkout> <name> <version>
    local f
    if [ "$1" = rpm ]; then
        for f in "$2"/staging/rpm/fedora/*/*/*-"$4"-*.rpm; do
            [ -f "$f" ] && [[ $f != *.src.rpm ]] || continue
            [ "$(source_of rpm "$f")" != "$3" ] || rpm -qp --nosignature --qf '%{NAME}\n' "$f"
        done | awk '!/-debug(info|source)$/'
    else
        for f in "$2"/staging/deb/debian/*/Packages; do debs "$f" "$3" "$4"; done | awk '$1 !~ /-dbgsym$/ {print $1}'
    fi | sort -u
}

only() { # rpm|deb <dir> <name>
    local f s left=0
    while IFS= read -r f; do
        s=$(source_of "$1" "$f")
        if [ "$s" = "$3" ]; then left=$((left + 1)); else echo "left out ${f##*/}: built from $s"; rm -f "$f"; fi
    done < <(find "$2" -name "*.$1" | sort)
    [ "$left" -gt 0 ] || refuse "$2 holds no package of $3"
    echo "$left files of $3"
}

vouch() { # rpm|deb <checkout> <key file> <dir>
    local kind=$1 root=$2 key=$3 dir=$4 tmp f out suite good n=0 bad=0
    tmp=$(mktemp -d)
    if [ "$kind" = rpm ]; then
        rpmkeys --root "$tmp" --import "$key"
        while IFS= read -r f; do
            n=$((n + 1)); out=$(rpmkeys --root "$tmp" --checksig "$f" 2>&1) || true
            case $out in
                *": digests signatures OK") echo "vouched ${f##*/}" ;;
                *) echo "refused ${f##*/}: not signed with the channel's key ($out)" >&2; bad=1 ;;
            esac
        done < <(find "$dir" -name '*.rpm' | sort)
    else
        gpg --batch --yes --homedir "$tmp" --output "$tmp/key.gpg" --dearmor "$key"
        for suite in "$dir"/*/; do
            suite=${suite%/}; suite=${suite##*/}; f=$root/staging/deb/debian/$suite; good=
            # gpgv leaves the text the signature covers; the Packages beside it is read only when that text names its sum
            if gpgv --quiet --keyring "$tmp/key.gpg" --output "$tmp/$suite" "$f/InRelease"; then
                out=$(awk '/^SHA256:/ {s = 1; next} /^[^ ]/ {s = 0} s && $3 == "Packages" {print $1}' "$tmp/$suite")
                if [ "$out" = "$(sha256sum < "$f/Packages" | cut -d' ' -f1)" ]; then
                    good=$(awk '/^Filename:/ {n = $2} /^SHA256:/ {print $2, n}' "$f/Packages")
                else echo "refused: $f/Packages is not the file its InRelease names" >&2; fi
            else echo "refused: $f/InRelease is not signed with the channel's key" >&2; fi
            while IFS= read -r f; do
                n=$((n + 1)); out="$(sha256sum < "$f" | cut -d' ' -f1) ./$(dpkg-deb -f "$f" Architecture)/${f##*/}"
                if grep -qxF -- "$out" <<< "$good"; then echo "vouched $suite/${f##*/}"
                else echo "refused $suite/${f##*/}: not in the signed index of staging" >&2; bad=1; fi
            done < <(find "$dir/$suite" -name '*.deb' | sort)
        done
    fi
    rm -rf "$tmp"
    [ "$n" -gt 0 ] || refuse "no $kind under $dir"
    [ "$bad" = 0 ] || refuse "the channel's key does not vouch for every file"
}

install() { # rpm|deb files|channel <dir>
    local dir=$3 f name version arch source try what=() names=()
    [ "$1" = rpm ] || dir=$3/$(. /etc/os-release && echo "$VERSION_CODENAME") # debs lie one directory a suite
    while IFS= read -r f; do
        if [ "$1" = rpm ]; then
            read -r name version arch source < <(rpm -qp --nosignature --qf '%{NAME} %{VERSION}-%{RELEASE} %{ARCH} %{SOURCERPM}\n' "$f")
            [ "$source" != "(none)" ] && [[ $name != *-debuginfo && $name != *-debugsource ]] || continue
            [ "$arch" = noarch ] || [ "$arch" = "$(uname -m)" ] || continue
            [[ $version != *.fc* || $version = *"$(rpm -E '%{?dist}')" ]] || continue
            names+=("$name-$version.$arch")
        else
            name=$(dpkg-deb -f "$f" Package); version=$(dpkg-deb -f "$f" Version); arch=$(dpkg-deb -f "$f" Architecture)
            [[ $name != *-dbgsym ]] || continue
            [ "$arch" = all ] || [ "$arch" = "$(dpkg --print-architecture)" ] || continue
            names+=("$name=$version")
        fi
        what+=("$(readlink -f "$f")")
    done < <(find "$dir" -name "*.$1" | sort)
    [ "${#names[@]}" -gt 0 ] || refuse "no package under $dir fits this machine"
    [ "$2" = files ] || what=("${names[@]}")
    # Pages serves a publish some minutes late: 60 tries, half a minute apart. The files are there or not: one try.
    for try in $(seq 1 60); do
        if [ "$1" = rpm ]; then
            dnf clean -q expire-cache || true
            if dnf install -y --setopt=install_weak_deps=False "${what[@]}"; then break; fi
        else
            apt-get update -qq || true
            if apt-get install -y --no-install-recommends "${what[@]}"; then break; fi
        fi
        [ "$2" = channel ] && [ "$try" -lt 60 ] || refuse "not installable in a clean system: ${names[*]}"
        echo "try $try: the channel does not serve them all yet"; sleep 30
    done
    for f in "${names[@]}"; do
        if [ "$1" = rpm ]; then rpm -q "$f"; continue; fi
        [ "$(dpkg-query -W -f '${Package}=${Version}' "${f%%=*}")" = "$f" ] || refuse "$f is not the version installed"
        echo "$f"
    done
}

case ${1:-}/$# in
    plan/[2-9] | plan/[1-9][0-9] | binaries/5 | only/4 | vouch/5 | install/4) "$@" ;;
    *) usage ;;
esac
