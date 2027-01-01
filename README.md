# FreeREAC package repository

The package repository of FreeREAC, the free implementation of the Roland REAC audio network: signed packages of `libreac`,
`reac-pw` and `reac-stageboxes`. It is the only home of FreeREAC packages and has a signing key of its own.

| tree | contents |
| --- | --- |
| `rpm/fedora/{44,45}/{x86_64,aarch64}/` | the dnf repository (`repodata/` signed) |
| `rpm/fedora/{44,45}/SRPMS/` | the source rpms (`freereac-source`, disabled by default) |
| `deb/debian/{bookworm,trixie}/` | the apt repository, one signed flat index per suite |
| `rpm/RPM-GPG-KEY-freereac`, `deb/freereac.asc` | the one public signing key |
| `import/manifest.txt` | the exact files moved in from the OpenMixer channel |

Fedora 45 and Debian trixie receive new versions. Fedora 44 and Debian bookworm stay served as they are and receive none.

Install:

```bash
# Fedora 45
sudo dnf install https://freereac.github.io/rpm/freereac-release.noarch.rpm
sudo dnf install reac-pw

# Debian trixie, Raspberry Pi OS
curl -fsSLO https://freereac.github.io/deb/freereac-release.deb
sudo apt install ./freereac-release.deb
sudo apt update
sudo apt install reac-pw
```

Every package and the repository metadata are signed (`gpgcheck=1`, `repo_gpgcheck=1`). The design, the release path, the way packages are moved in and the order of the prune of the OpenMixer
channel's copies are in [docs/design.md](docs/design.md).
