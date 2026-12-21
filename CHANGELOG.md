# Changelog

## 0.1.3 (unreleased)

- Wings node installs now offer an HTTPS certificate option (`CALA_WINGS_CERT` / `--wings-cert`):
  - `none` (default): plain HTTP on port 8080.
  - `letsencrypt`: checks DNS, installs Certbot, obtains a standalone Let's Encrypt certificate on port 80,
    installs a renewal deploy hook (`/etc/letsencrypt/renewal-hooks/deploy/wings-certs.sh`) copying into
    `/etc/ssl/certs/wings/`, enables the Certbot renewal timer, and enables Wings' built-in SSL on port 8080
    via `CALAGOPUS_API_SSL_*` overrides.
  - `caddy`: checks DNS, binds Wings' port 8080 to `127.0.0.1`, sets `CALAGOPUS_API_TRUSTED_PROXIES` to the
    Docker network gateway, and configures Caddy to serve Wings over HTTPS on port 443.
  - `custom`: validates an existing PEM certificate and unencrypted private key match, copies them into
    `/etc/ssl/certs/wings/` (`644`/`600`), and enables Wings' built-in SSL on port 8080.
  - `selfsigned`: generates a 365-day ECDSA P-256 certificate in `/etc/ssl/certs/wings/` for the domain or
    server IP and enables Wings' built-in SSL on port 8080.
- Scoped Caddyfile management so Panel and Wings sites managed by the installer coexist cleanly and uninstall
  removes only the matching site (plus the Wings renewal hook and `/etc/ssl/certs/wings/` files when deleting
  data).
- Firewall port rules for Wings now open port `80` with `letsencrypt` and `80`/`443` (instead of `8080`) with
  `caddy`.

## 0.1.2 (2026-11-30)

- Panel-only and All-in-One installs ask for the panel image: **standard** (default) or **heavy**, the image
  that extensions need. The heavy image can now be installed without picking any extension, ready for
  extensions later (the installer's Extensions action, or Admin -> Extensions). Non-interactive:
  `CALA_HEAVY=yes|no` or `--heavy yes|no`.
- Picking an extension still means the heavy image: interactively, choosing standard and then picking
  extensions switches to heavy and says so; non-interactively, `CALA_HEAVY=no` together with
  `CALA_EXTENSIONS` naming extensions stops with an error before anything is installed.
- The summary names the image (standard or heavy), and the end summary of a heavy install without extensions
  explains how to add them later.
- `CALA_EXTENSIONS` naming extensions on a server with too little memory for the build (without
  `CALA_LOW_MEMORY_OK=yes`) now still installs the heavy image, so the extensions can be added later.
- The extension list offers MC Startup Flags and Server Importer.

## 0.1.1 (2026-11-23)

- The one-liner exited with status 1 (and printed `tmp: unbound variable`) after the installer finished,
  whatever the installer's own status, and left its download in `/tmp`. It now passes the installer's exit
  status through and removes the download.

## 0.1.0 (2026-11-23)

First version.

- One-command installer: `bash <(curl -sSL https://install.caloptreyx.com)`, which always serves the latest
  published release (the `stable` branch, moved by `.github/workflows/stable.yml`). The bootstrapper downloads
  the installer as one tarball at its own release tag (`CALA_INSTALLER_REF` overrides it, e.g. `main`).
- Menu: All-in-One (default), Panel only, Wings node, Extensions, Update, Uninstall. Docker only.
- Follows the official guides: Docker from get.docker.com, the official compose files, `openssl rand -hex 16`
  encryption key, panel bound to 127.0.0.1 until the administrator exists, `chmod 600` on compose.yml and
  wings-config.yml, refuses to install over an existing install.
- Creates the first administrator over the loopback API and sets the Application URL, turns public
  registration off and enables passkeys for a domain.
- Optional HTTPS: DNS checks (A/AAAA against the public IP, Cloudflare proxy, stray AAAA), Caddy with the docs'
  reverse-proxy site, `APP_TRUSTED_PROXIES` set to the Docker gateway.
- Optional firewall: ufw (Debian/Ubuntu) or firewalld (Rocky/AlmaLinux), keeping the detected SSH port(s) open.
- Wings node: pairing-code mode, or enrollment with the panel URL and code.
- Optional Caloptreyx themes/extensions on the heavy image: checksum-verified latest releases, one theme at
  a time, memory check (about 4 GB), waits for the build and reports its result.
- Update with a database dump first; uninstall with a typed second confirmation before deleting data.
- Supported: Ubuntu 22.04/24.04/26.04, Debian 12/13, Rocky Linux and AlmaLinux 9/10, x86_64 and ARM64.
- Non-interactive mode: every prompt has a `CALA_*` variable and `--option`; `--dry-run` stops before Docker.
- Log at `/var/log/calagopus-installer.log`; on failure the last lines and the troubleshooting link are shown.
