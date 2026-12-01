# Calagopus-Installer

One command that installs [Calagopus](https://calagopus.com) via **Docker** (recommended; supports themes and
extensions) or the **system package manager** (native APT on Debian/Ubuntu, DNF/RPM on Rocky Linux/AlmaLinux):
the panel and Wings together (All-in-One), the panel alone, or a Wings node. It follows the official guides
([Your first VPS](https://calagopus.com/docs/panel/installation/first-vps),
[Docker panel](https://calagopus.com/docs/panel/installation/docker),
[Package manager panel](https://calagopus.com/docs/panel/installation/package-manager),
[Docker Wings](https://calagopus.com/docs/wings/installation/docker),
[reverse proxy](https://calagopus.com/docs/panel/next-steps/reverse-proxy)) step by step, and can add
free Caloptreyx themes and extensions to Docker installs.

> **Unofficial.** This project is not affiliated with or endorsed by the Calagopus project. Report installer
> problems here, not to Calagopus.

```bash
bash <(curl -sSL https://install.caloptreyx.com)
```

Run it as root: `sudo -i` first. (`sudo bash <(curl ...)` does not work, because sudo closes the descriptor
`<(...)` uses; `curl -sSL https://install.caloptreyx.com | sudo bash` does, with options after `bash -s --`.)
If the short URL is unreachable, use GitHub directly (the `stable` branch is the latest release):

```bash
bash <(curl -sSL https://raw.githubusercontent.com/Caloptreyx/Calagopus-Installer/stable/install.sh)
```

The script downloads the installer from this repository as one tarball, at its own release tag
(`v<version>`), so every file comes from the same release. Everything it does is logged to
`/var/log/calagopus-installer.log` (passwords are never written there).

### Releases and what the short URL serves

`https://install.caloptreyx.com` always serves the **latest published release**, never `main`:

- The `stable` branch points at the latest GitHub release. `.github/workflows/stable.yml` moves it whenever a
  release is published, edited, unpublished or deleted, to whatever `/releases/latest` is then. Drafts and
  pre-releases are never "latest", so they never go live. The workflow refuses a release whose tag is not
  `v` + the `CALA_INSTALLER_VERSION` in its `install.sh`.
- Caddy on the Caloptreyx VPS proxies `install.caloptreyx.com/<path>` to
  `raw.githubusercontent.com/Caloptreyx/Calagopus-Installer/stable/<path>` (`/` is `install.sh`), with no
  redirect, so `curl -s` without `-L` works too. GitHub's raw cache can lag a new release by up to 5 minutes.
- The served `install.sh` downloads the tarball of `v$CALA_INSTALLER_VERSION`, its own release.
- To try another branch or tag: `CALA_INSTALLER_REF=main bash <(curl -sSL https://install.caloptreyx.com)`.

To release: set `CALA_INSTALLER_VERSION` in `install.sh` and date the CHANGELOG entry on `main`, wait for a
green check, then `git tag -a vX.Y.Z -m vX.Y.Z && git push origin vX.Y.Z` and
`gh release create vX.Y.Z --title vX.Y.Z --notes-file <notes>`. No Caddy change is needed.

## Menu

| Option | What it does |
| --- | --- |
| **All-in-One** (default) | Panel and Wings on one server (Docker `compose.aio.yml` / `compose.heavy.aio.yml`, or native `calagopus-panel-aio` package). Recommended for one server. |
| **Panel only** | The standalone panel (Docker `compose.yml` / `compose.heavy.yml`, or native `calagopus-panel` package without Docker), for setups with Wings on other hosts. |
| **Wings node** | Wings node (Docker `compose.local.yml`, or native `calagopus-wings` package), paired with an existing panel. |
| **Extensions** | Adds Caloptreyx themes/extensions to a Docker panel installed with the heavy image (with or without extensions). |
| **Update** | Dumps the database, pulls new Docker images or upgrades the native package, and restarts. Configuration, keys and all data stay. |
| **Uninstall** | Stops and removes containers or native services/packages. Deleting the data needs a second confirmation: typing `DELETE`. |

### Install method: Docker vs Package manager

Every install (`aio`, `panel`, `wings`) asks whether to install with **Docker** (default in non-interactive
mode, `--method docker`) or the **system package manager** (`--method package`):

- **Docker (recommended)**: runs Calagopus from the official compose files in `/opt/calagopus-panel` or
  `/opt/calagopus-wings`, with bundled PostgreSQL and Valkey/Redis, and supports the heavy image and
  Caloptreyx themes/extensions.
- **Package manager (APT / DNF)**: installs the official `calagopus-panel-aio`, `calagopus-panel`, or
  `calagopus-wings` packages from `packages.calagopus.com` with systemd services:
  - Panel/AIO installs set up **PostgreSQL 18**, **Valkey** (or **Redis** on distros without Valkey),
    `/etc/calagopus/.env` (mode 600), and `calagopus-panel.service`. Standalone **Panel only** does not
    install or require Docker; **All-in-One** and **Wings** still install Docker for game server containers.
  - Wings installs set up `calagopus-wings`, `/usr/local/bin/wings`, and `wings.service`.
  - Themes and extensions are not supported on package manager installs (`--method package` conflicts with
    `CALA_HEAVY=yes` and `CALA_EXTENSIONS`).

### All-in-One and Panel only

1. Checks the OS, CPU architecture, RAM, disk and virtualization, and installs `curl`, `openssl`,
   `ca-certificates`, `dig`, `jq`, `unzip` and `ss` if they are missing.
2. Asks for the install method (`docker` or `package`), install directory and time zone (Docker only), an
   optional domain, the administrator account, the firewall, and (for Docker) the panel image and extensions,
   then shows a summary.
3. Sets up the runtime:
   - **Docker**: installs Docker with [get.docker.com](https://get.docker.com) if missing, downloads the
     official compose file, generates the encryption key, binds port 8000 to `127.0.0.1`, sets the time zone,
     and makes `compose.yml` and `wings-config.yml` mode 600.
   - **Package manager**: installs Docker (AIO only), PostgreSQL 18, Valkey/Redis, the `panel` database and
     `calagopus` role, the Calagopus APT/RPM repository and package (`calagopus-panel-aio` or
     `calagopus-panel`), writes `/etc/calagopus/.env` (mode 600) with a new encryption key and `BIND=127.0.0.1`,
     and installs `calagopus-panel.service`.
4. Starts the panel and waits for it on `127.0.0.1:8000`.
5. Creates the administrator account through the panel's own API while it only listens on `127.0.0.1`, then
   completes the wizard's Configuration step: **Application URL** set to the real address, public
   registration off, passkeys on for a domain. The wizard resumes at **Egg Repositories** when you sign in.
6. Makes the panel reachable:
   - **With a domain**: checks the A/AAAA records against the server's public IP (warns on a mismatch, a
     Cloudflare-proxied record or a stray AAAA record), sets `APP_TRUSTED_PROXIES` (Docker gateway, or
     `127.0.0.1,::1` for package installs), installs Caddy and writes the reverse-proxy site from the docs.
     Caddy gets the certificate.
   - **Without a domain**: publishes port 8000 on all addresses (`http://<ip>:8000`) and reminds you that the
     password then crosses the internet in plain text.
7. Optionally configures the firewall, builds the chosen extensions (Docker only), and prints a summary: the
   URL, where the files are, how to update, the backup reminder and the next steps (allocation, egg, server).

It never regenerates the key: if `compose.yml` (Docker) or `/etc/calagopus/.env` (package) already exists,
the install stops and offers Update instead. **Back up `compose.yml` or `/etc/calagopus/.env`**: it holds
the key that decrypts the panel's stored secrets.

If you answer *no* to creating the administrator, the panel stays on `127.0.0.1` and the summary shows the
SSH-tunnel steps from the docs. The panel is never left publicly reachable without an administrator.

### Wings node

Installs Wings to `/opt/calagopus-wings` (Docker) or `/etc/calagopus-wings` (package manager), with game data
in `/var/lib/calagopus-wings`. By default Wings starts without a configuration and waits for pairing: the
installer prints the pairing code from its log, and you add the node with **Admin → Nodes → Create → Pair a
Waiting Node** using `http://<node-ip>:8080`. Alternatively, paste the Panel URL and enrollment code from the
node's **Configuration → Generate Enrollment Command**: Wings then enrolls automatically, and in Docker mode
the installer removes the used code from `compose.yml` afterwards.

## Caloptreyx themes and extensions

For a panel (All-in-One or Panel only), the installer asks which panel image to use:

- **Standard** (default): the regular image. Choose it unless you want extensions.
- **Heavy**: the panel with its source and build tools, so
  [extensions](https://calagopus.com/docs/panel/extensions) can be compiled into it, now or later (the
  **Extensions** menu option, or **Admin → Extensions**). It needs more disk (15 GB free, 30 GB recommended),
  and building extensions needs about 4 GB of RAM (swap counts). Without extensions it starts the panel's
  stock binary and builds nothing, so the first start takes as long as the standard image's (after a
  bigger download). Non-interactive: `CALA_HEAVY=yes` (or `--heavy yes`).

Then it offers the free themes and extensions published by [Caloptreyx](https://github.com/Caloptreyx)
(Mint Theme, Zoron Theme, Extension Updater, World Map, ...; [`extensions.tsv`](extensions.tsv) is the list).
They need the heavy image: picking any after choosing standard switches the install to heavy and says so.
Non-interactively, `CALA_EXTENSIONS` naming extensions implies the heavy image, and together with
`CALA_HEAVY=no` it stops with an error. The heavy image compiles the extensions into the panel inside its
container:

- The build takes several minutes and needs about **4 GB of RAM** (swap counts). With less, the installer
  refuses unless you confirm (or set `CALA_LOW_MEMORY_OK=yes`), and tells you how to add swap.
- Only one theme can be active: if you pick both Mint and Zoron, it asks which one to install.
- Each pick is the latest GitHub release's `.c7s.zip`, verified against its `.sha256` asset or GitHub's own
  checksum, and checked to contain the expected package.
- The archives go into the panel's `build/extensions` directory, the way the docs describe for Docker; the
  panel builds them and switches to the new build by itself. The installer waits for the build and reports
  the result (the panel keeps running on its previous build if it fails).

The list is kept current by CI: a weekly check fails when a Caloptreyx extension release is missing from
`extensions.tsv` or a listed one disappears.

## Supported systems

| OS | Versions | Architectures |
| --- | --- | --- |
| Ubuntu | 22.04, 24.04, 26.04 | x86_64, ARM64 |
| Debian | 12, 13 | x86_64, ARM64 |
| Rocky Linux, AlmaLinux | 9, 10 | x86_64, ARM64 |

Other systems are refused with a message; `CALA_SKIP_OS_CHECK=yes` tries anyway. The installer warns on
OpenVZ and LXC (Docker in LXC needs nesting). Minimum: 1 GB RAM and 5 GB free disk (15 GB with the heavy image);
the docs' example VPS has 2 vCPUs, 4 GB RAM and 40 GB disk.

## Firewall

Optional. On Debian/Ubuntu it uses `ufw`, on the RHEL family `firewalld`, and opens: the SSH port(s) it
detects (or `CALA_SSH_PORT`), 80/443 with a domain or 8000 without, 2022 for SFTP (All-in-One and Wings), 8080
for Wings nodes, and the game ports you enter (TCP and UDP). Note that **Docker's published ports bypass the
host firewall**, as the docs say: your provider's firewall is what really protects them.

## Non-interactive use

Every question has a `CALA_*` variable and an option (`--domain x` is the same as `CALA_DOMAIN=x`). With
`--non-interactive` (or no terminal) the installer never prompts and stops if a required answer is missing.

```bash
curl -sSL https://install.caloptreyx.com | sudo CALA_ADMIN_EMAIL=me@example.com CALA_ADMIN_USERNAME=admin \
  CALA_ADMIN_PASSWORD='a long password' bash -s -- aio --non-interactive --domain panel.example.com
```

| Variable | Meaning |
| --- | --- |
| `CALA_ACTION` | `aio`, `panel`, `wings`, `extensions`, `update`, `uninstall` (or the first argument) |
| `CALA_METHOD` | `docker` (default) or `package` (native APT/RPM package; conflicts with `CALA_HEAVY=yes` / `CALA_EXTENSIONS`) |
| `CALA_PANEL_DIR` / `CALA_WINGS_DIR` | Docker install directories (`/opt/calagopus-panel`, `/opt/calagopus-wings`) |
| `CALA_TIMEZONE` | Container time zone for Docker (default: the host's) |
| `CALA_DOMAIN` | Domain for HTTPS; empty = no domain |
| `CALA_PUBLIC_IP` | Public IPv4 (default: detected) |
| `CALA_IGNORE_DNS` | `yes` = continue when DNS does not point here |
| `CALA_CREATE_ADMIN` | `yes` (default) or `no` (panel stays on 127.0.0.1) |
| `CALA_ADMIN_EMAIL`, `CALA_ADMIN_USERNAME`, `CALA_ADMIN_PASSWORD` | The first administrator |
| `CALA_FIREWALL` | `yes` / `no` (default no) |
| `CALA_SSH_PORT`, `CALA_GAME_PORTS` | Ports for the firewall, e.g. `22`, `25565,25570-25580` |
| `CALA_HEAVY` | `yes` = the heavy panel image (for extensions, now or later); `no` (default) = standard. `no` with `CALA_EXTENSIONS` naming extensions is an error |
| `CALA_EXTENSIONS` | Comma list of keys from `extensions.tsv`, `all` or `none` |
| `CALA_THEME` | The theme to keep when `CALA_EXTENSIONS` names two |
| `CALA_LOW_MEMORY_OK` | `yes` = build extensions with less than 4 GB |
| `CALA_EXTENSION_TIMEOUT` | Seconds to wait for the extension build (3600) |
| `CALA_WINGS_PANEL_URL`, `CALA_WINGS_ENROLL_CODE` | Enroll a Wings node instead of pairing |
| `CALA_UPDATE_BACKUP` | `yes` (default) / `no`: database dump before an update |
| `CALA_UNINSTALL_CONFIRM` | `yes` is required to uninstall without prompts |
| `CALA_REMOVE_DATA`, `CALA_REMOVE_DATA_CONFIRM` | `yes` and `DELETE` to delete all data |
| `CALA_SKIP_OS_CHECK`, `CALA_SKIP_REQUIREMENTS` | `yes` = run on an unsupported OS / below the minimum |
| `CALA_PANEL_TIMEOUT` | Seconds to wait for the panel to start (900) |
| `CALA_INSTALLER_REF` | Branch or tag of this repository the one-liner downloads (default: the script's release tag, `v<version>`) |
| `CALA_LOG_FILE` | Log file (`/var/log/calagopus-installer.log`) |
| `--dry-run` | Detect the system and install the prerequisites, then stop before installing |

`install.sh --help` prints the same list.

## Security notes

- The panel listens only on `127.0.0.1` until the administrator exists; the installer creates the account
  over that loopback address, then turns public registration off before opening the port.
- The admin password is passed to the panel in a request body read from a private temporary file, never on a
  command line, and is not logged.
- `compose.yml` (Docker) or `/etc/calagopus/.env` (package) and `wings-config.yml` are mode 600, as is the log.
- Downloads come from the official sources (get.docker.com, packages.calagopus.com, the PostgreSQL PGDG
  repositories, the calagopus/panel and calagopus/wings repositories, Caddy's package repositories,
  Caloptreyx GitHub releases) over HTTPS; extension archives are checksum-verified when the release publishes
  a checksum.
- Without a domain the panel is plain HTTP: limit port 8000 to your IP in the provider's firewall and enable
  two-factor authentication.

## Uninstall

Choose **Uninstall** in the menu (or `install.sh uninstall`). It removes the containers (Docker) or systemd
service and package (package manager) and, with the installer's Caddy site, takes that site out of the
Caddyfile. Data is kept unless you also answer yes to deleting it **and** type `DELETE`; then the install
directory, the database (including the PostgreSQL `panel` database and `calagopus` role for package installs),
Wings' configuration and every game server's files (`/var/lib/calagopus-wings`) are deleted. PostgreSQL,
Valkey/Redis, Docker, the Caddy package and firewall rules stay.

## Development

```bash
bash tests/run.sh          # unit tests of the pure functions (no root, Docker or network)
bash tests/upstream.sh     # the compose edits still apply to the live upstream files
bash tests/catalog.sh      # extensions.tsv matches the released Caloptreyx extensions
shellcheck install.sh tests/run.sh && shellcheck -e SC2034 lib/*.sh installers/*.sh ui/*.sh
shfmt -d .
```

Never run the installer itself on a machine you care about. CI (`.github/workflows/check.yml`) runs the dry run
in Debian 12/13, Ubuntu 22.04/24.04/26.04, Rocky Linux 9 and AlmaLinux 9/10 containers, and real All-in-One,
Wings, extension and heavy-image-without-extensions installs (with update and uninstall) on a fresh runner.

To try it on a real, disposable machine for free: a local VM with [Multipass](https://multipass.run)
(`multipass launch 24.04 --cpus 2 --memory 4G --disk 30G`) or the cloud images of Debian/Rocky in QEMU or
VirtualBox.

## License

[MIT](LICENSE)
