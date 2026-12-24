# The FreeREAC channel

FreeREAC publishes its packages in its own channel, this repository, served at <https://freereac.github.io>. It is the only
home of FreeREAC packages: `libreac`, `reac-pw`, `reac-stageboxes` (and their `-devel`, `-tests`, `-transport` subpackages).

| | |
| --- | --- |
| rpm | `rpm/fedora/{44,45}/{x86_64,aarch64}/` as the release matrix publishes, `SRPMS/` beside them (the `freereac-source` repository, its own signed repodata) |
| deb | `deb/debian/{bookworm,trixie}/<arch>/`, one signed flat index per suite: the suites libreac's and reac-pw's release matrix builds (reac-stageboxes and `freereac-release` are trixie only) |
| key | **one** dedicated FreeREAC release key, `FreeREAC Release Signing Key <packages@freereac.org>`, fingerprint `97C92ED0E2D65B603A93D4711A72E09298D9C0F6`, made for this channel and nothing else (no personal key signs here). The workflows read the fingerprint from one place only, the organisation variable `FREEREAC_RELEASE_KEY_FPR` (set to that fingerprint); `tools/check-channel-key.sh` checks on every pull request that the served key files hold exactly that one key, and the key in the secrets `FREEREAC_PACKAGES_SIGNING_KEY` and `FREEREAC_PACKAGES_SIGNING_PASSPHRASE`; public half `rpm/RPM-GPG-KEY-freereac` and `deb/freereac.asc` |
| retention | the newest 2 versions of each package in each tree; a check fails by name above 2 |

The channel shares no key, no release package and no packages with the OpenMixer channel.

## The one coupling with OpenMixer

OpenMixer does not depend on FreeREAC. Its packages carry `Requires: reac-pw` (a floor only, no epochs) and nothing else of
FreeREAC's. So that dnf and apt find `reac-pw`, `openmixer-release` `Requires: freereac-release`, which ships this channel's
repository file and its one key, and nothing else. A machine that wants only REAC installs `freereac-release` alone.

## Releasing a new build

A release of `libreac` or `reac-pw` has two steps, so that packages which need each other's new versions can be built one after the
other and still reach the machines together.

1. **The tag** `v<version>` on the package repository. Its `release.yml` builds the packages with the shared workflows of
   `Open-Mixer/.github` (`stage: build`) and calls `.github/workflows/stage.yml` of this repository, which signs them with this
   channel's key, lays them in `staging/` and attaches them to a **draft** of the GitHub release. No machine gets them yet.
2. **The publish**, by hand: the run **publish out of staging** of the next section, with one package or several. Then the draft:
   `gh release edit v<version> --draft=false -R FreeREAC/<repository>`.

A package can be built against another one that is still in `staging/`: with the variable `OMX_RELEASE_UNIT` on its repository
(`<source>=<version>`) the shared workflows read `staging/` beside the channel while they build a tag or a run started by hand. It
is set for that release and removed after it. A machine does the same with `staging/rpm/freereac-staging.repo`, or with the
input `staging` of the shared action `add-openmixer`, for dnf and for apt.

What belongs to this channel (its key files, its fingerprint, its label, its repository file) is written once, in
`.github/workflows/channel.yml`, which both `stage.yml` and `publish-staged.yml` call.

`reac-stageboxes`, which nothing is built against, and `freereac-release` (`release-package.yml`) are published by their tag.

## Publishing several packages at once

Two packages that only install together cannot be published one after the other: the first alone would leave the channel with a
package nothing can install, and the check of the publish refuses it (`channel-installability` in `Open-Mixer/.github`). Such a
set goes out of `staging/` in one commit for rpm and one for deb, by the workflow **publish out of staging**
(`.github/workflows/publish-staged.yml`), started by hand:

```bash
gh workflow run publish-staged.yml -R FreeREAC/freereac.github.io -f packages='one@1.2.0 two@3.4.5'                    # dry run
gh workflow run publish-staged.yml -R FreeREAC/freereac.github.io -f packages='one@1.2.0 two@3.4.5' -f publish=true
```

A name is the source package. Without `publish` it is a dry run and writes nothing. In this order, for rpm and deb:

1. The packages are found in `staging/` with their releases. One that is missing as rpm or as deb while the channel serves it as
   that kind is refused.
2. Each is taken out whole, for both processors, and the channel's key must vouch for every file.
3. The shared check asks whether the channel with all of them in it still installs everything that installs today.
4. With `publish`, from `main` alone, they are signed and published, the rpms first.
5. Clean systems of both processors install them: the files themselves in a dry run, from the channel after a publish.

One package works the same way. The files stay in `staging/` after a publish. `promote/frozen.txt` names the releases the channel
still serves and nothing builds any more; `promote/test-staged.sh` tries the parts on a small channel of its own.

## Populating the channel: a move, not a re-release

The versions the OpenMixer channel already carries are moved here by `.github/workflows/import.yml`, run once by the merge of a
reviewed PR that changes `import/manifest.txt` (exact file names and sha256, newest 2 versions per package per tree, generated by `tools/manifest.py generate` from the OpenMixer channel's own indexes; every pull request runs `tools/manifest.py verify --head` so a manifest the channel has since pruned or moved is refused in the PR, not when the import runs). The channel has two dnf trees and the repository file reads both, `freereac` (`fedora/<release>/$basearch`) and `freereac-noarch` (`fedora/<release>/noarch`), as `openmixer.repo` does: the architecture directories hold what the import places (a noarch package of the OpenMixer channel's noarch tree is placed inside each of them), and the `noarch/` tree holds what the shared publish places there (freereac-release, and future noarch releases per the release matrix); the import never writes it. The run:

1. downloads each listed file from the OpenMixer channel and refuses a checksum that is not the manifest's, an rpm whose current
   OpenMixer signature does not verify, and a deb the OpenMixer signed index does not list with that sha256;
2. `rpmsign --delsign` then `--addsign` with the FreeREAC key: only the rpm signature header changes, the payload and the header
   are the released bytes; the debs are copied as they are (a deb carries no signature, the signed index vouches for it);
3. regenerates and signs the rpm repodata of each tree and the deb index, serves the key's public half, keeps the newest 2;
4. records the tree in one signed commit, then proves a clean `dnf install` (Fedora 44, 45) and `apt-get install` (trixie) from
   the tree with signature checks on, and lists every source rpm from the release's `SRPMS/`, when it has one and installs `reac-pw` on bookworm.

A move covers every tree the OpenMixer channel serves a FreeREAC file in: the architecture trees, `SRPMS/`, and every suite
(`tools/manifest.py generate` reads `--arch x86_64 aarch64 noarch SRPMS --suite bookworm trixie` by default). A file left in the
OpenMixer channel that this channel does not serve is a gap, and Open-Mixer/.github's `remove-freereac-packages` keeps it there
(FreeREAC/freereac.github.io#12: 8 source rpms and 14 bookworm debs, moved by the second manifest). No source rpm of a retired
Fedora release is served: Fedora 44 is dropped (owner rulings 2026-11-19 and 2026-11-23), so `rpm/fedora/44/SRPMS/` was
removed whole (#14), `tools/check-retired-sources.sh` refuses one in the tree or the manifest, and `tools/manifest.py generate`
reads `--fedora 45` by default. The fc44 binaries are not covered by that rule. The manifest lists the files
of one move: the next move replaces it, because the files of the last one are served here and the OpenMixer channel's index
no longer lists them (`tools/manifest.py verify` would refuse every such line).

The key never reaches a session: it is a secret used inside the run. The import also drops any package already in the tree that this key does not vouch for (one signed by a retired key). There is no dispatch trigger.

## The prune of the OpenMixer channel's copies, in order

1. Merge the manifest PR; wait for `channel import` green, including the three `prove` jobs.
2. Check the served channel: `curl https://freereac.github.io/rpm/fedora/44/x86_64/repodata/repomd.xml` answers, and a clean
   machine installs `reac-pw` from it with `freereac-release` alone.
3. Release `freereac-release`, then the `openmixer-release` that requires it (reviewed PRs; a tag each).
4. Only then, one reviewed PR in `Open-Mixer/open-mixer.github.io` removes the FreeREAC package files from `rpm/` and `deb/`
   and regenerates and signs the metadata. Not before.
