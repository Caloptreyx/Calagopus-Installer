# shellcheck shell=bash
# Native package manager installs (APT on Debian/Ubuntu, DNF/RPM on Rocky/AlmaLinux):
# repositories, PostgreSQL 18, Valkey/Redis, .env and pg_hba.conf edits, and systemd services.

CALA_PKG_PANEL_DIR="/etc/calagopus"
CALA_PKG_WINGS_DIR="/etc/calagopus-wings"
CALA_SYSTEMD_DIR="/etc/systemd/system"
CALA_PANEL_ENV_URL="https://raw.githubusercontent.com/calagopus/panel/refs/heads/main/.env.example"
CALA_PANEL_SERVICE="calagopus-panel"
CALA_WINGS_SERVICE="wings"

CALA_APT_KEYRING="/usr/share/keyrings/calagopus-archive-keyring.gpg"
CALA_APT_LIST="/etc/apt/sources.list.d/calagopus.list"
CALA_RPM_REPO="/etc/yum.repos.d/calagopus.repo"
CALA_PGDG_KEYRING="/usr/share/keyrings/postgresql-archive-keyring.gpg"
CALA_PGDG_LIST="/etc/apt/sources.list.d/pgdg.list"

# --- pure helpers (no system access; covered by tests/test_pkg.sh) -------------------------------

# Prints the Calagopus package name for MODE (aio, panel or wings).
cala_panel_package_name() {
  case "$1" in
    aio) printf calagopus-panel-aio ;;
    panel) printf calagopus-panel ;;
    wings) printf calagopus-wings ;;
    *) return 1 ;;
  esac
}

# Prints the installed binary path for MODE (aio, panel or wings).
cala_panel_binary_path() {
  case "$1" in
    aio) printf /usr/local/bin/calagopus-panel-aio ;;
    panel) printf /usr/local/bin/calagopus-panel ;;
    wings) printf /usr/local/bin/calagopus-wings ;;
    *) return 1 ;;
  esac
}

# Prints the PGDG RPM repository package URL for a RHEL-family version and architecture.
cala_pgdg_rpm_url() {
  local major="${1%%.*}" arch="$2"
  [[ "$major" =~ ^[0-9]+$ && -n "$arch" ]] || return 1
  printf 'https://download.postgresql.org/pub/repos/yum/reporpms/EL-%s-%s/pgdg-redhat-repo-latest.noarch.rpm' "$major" "$arch"
}

# Prints the install method ("docker" or "package") for DIR. Defaults to "docker" when older state
# files omit METHOD.
cala_install_method() {
  local dir="$1" method
  method="$(cala_state_value "$dir" METHOD)"
  if [[ -n "$method" ]]; then
    printf '%s' "$method"
  elif [[ -f "$dir/compose.yml" ]]; then
    printf docker
  elif [[ "$dir" == "$CALA_PKG_PANEL_DIR" || "$dir" == "$CALA_PKG_WINGS_DIR" ]]; then
    printf package
  else
    printf docker
  fi
}

# Sets KEY=VALUE in an .env file, replacing an existing KEY=... line or appending it. Uses pure
# bash I/O so secrets (DATABASE_URL, APP_ENCRYPTION_KEY) never appear in process arguments and
# special characters (&, /, \) need no escaping.
cala_env_set() {
  local file="$1" key="$2" value="$3" tmp line found=0
  [[ -f "$file" ]] || return 1
  tmp="$(mktemp "${file}.XXXXXX")"
  chmod 600 "$tmp"
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    if [[ "$line" =~ ^[[:space:]]*"$key"= ]]; then
      if ((found == 0)); then
        printf '%s=%s\n' "$key" "$value"
        found=1
      fi
    else
      printf '%s\n' "$line"
    fi
  done <"$file" >"$tmp"
  if ((found == 0)); then
    printf '%s=%s\n' "$key" "$value" >>"$tmp"
  fi
  cat "$tmp" >"$file"
  rm -f "$tmp"
  grep -qxF "${key}=${value}" "$file"
}

cala_env_set_key() {
  local file="$1" key="$2"
  grep -qE '^APP_ENCRYPTION_KEY="?CHANGEME"?([[:space:]]*(#.*)?)?$' "$file" || return 1
  cala_env_set "$file" APP_ENCRYPTION_KEY "\"$key\""
}

cala_env_set_database_url() {
  local file="$1" url="$2"
  grep -qE '^DATABASE_URL=' "$file" || return 1
  cala_env_set "$file" DATABASE_URL "\"$url\""
}

# Ensures pg_hba.conf allows scram-sha-256 for user calagopus on database panel over 127.0.0.1/32
# and ::1/128, inserted before catch-all host rules (RHEL PGDG defaults to ident on localhost).
# Idempotent and preserves the existing file's owner and mode.
cala_pg_hba_ensure_calagopus() {
  local file="$1" has_v4=0 has_v6=0 inserted=0 tmp line
  [[ -f "$file" ]] || return 1
  grep -qE '^[[:space:]]*host[[:space:]]+panel[[:space:]]+calagopus[[:space:]]+127\.0\.0\.1/32[[:space:]]+scram-sha-256([[:space:]]|$)' "$file" && has_v4=1
  grep -qE '^[[:space:]]*host[[:space:]]+panel[[:space:]]+calagopus[[:space:]]+::1/128[[:space:]]+scram-sha-256([[:space:]]|$)' "$file" && has_v6=1
  if ((has_v4 == 1 && has_v6 == 1)); then
    return 0
  fi
  tmp="$(mktemp "${file}.XXXXXX")"
  chmod 600 "$tmp"
  while IFS= read -r line || [[ -n "$line" ]]; do
    if ((inserted == 0)) && [[ "$line" =~ ^[[:space:]]*host(ssl|nossl|gssenc|nogssenc)?[[:space:]] ]]; then
      ((has_v4 == 0)) && printf 'host    panel           calagopus       127.0.0.1/32            scram-sha-256\n'
      ((has_v6 == 0)) && printf 'host    panel           calagopus       ::1/128                 scram-sha-256\n'
      inserted=1
    fi
    printf '%s\n' "$line"
  done <"$file" >"$tmp"
  if ((inserted == 0)); then
    ((has_v4 == 0)) && printf 'host    panel           calagopus       127.0.0.1/32            scram-sha-256\n' >>"$tmp"
    ((has_v6 == 0)) && printf 'host    panel           calagopus       ::1/128                 scram-sha-256\n' >>"$tmp"
  fi
  cat "$tmp" >"$file"
  rm -f "$tmp"
  grep -qE '^[[:space:]]*host[[:space:]]+panel[[:space:]]+calagopus[[:space:]]+127\.0\.0\.1/32[[:space:]]+scram-sha-256([[:space:]]|$)' "$file" &&
    grep -qE '^[[:space:]]*host[[:space:]]+panel[[:space:]]+calagopus[[:space:]]+::1/128[[:space:]]+scram-sha-256([[:space:]]|$)' "$file"
}

# --- package repositories, PostgreSQL 18, Valkey/Redis and services ------------------------------

cala_package_installed() {
  local pkg="$1"
  case "$OS_FAMILY" in
    debian) dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q 'install ok installed' ;;
    rhel) rpm -q "$pkg" >/dev/null 2>&1 ;;
    *) return 1 ;;
  esac
}

cala_pkg_upgrade() {
  local pkg="$1"
  case "$OS_FAMILY" in
    debian)
      cala_run "Updating the package lists" env DEBIAN_FRONTEND=noninteractive apt-get update
      CALA_APT_UPDATED=1
      cala_run "Upgrading $pkg" env DEBIAN_FRONTEND=noninteractive apt-get install -y --only-upgrade "$pkg"
      ;;
    rhel)
      cala_run "Upgrading $pkg" dnf upgrade -y "$pkg"
      ;;
    *)
      cala_die "cannot upgrade $pkg on this OS automatically"
      ;;
  esac
}

cala_pkg_remove() {
  local pkg="$1"
  cala_package_installed "$pkg" || return 0
  case "$OS_FAMILY" in
    debian)
      cala_run "Removing $pkg" env DEBIAN_FRONTEND=noninteractive apt-get remove -y "$pkg"
      ;;
    rhel)
      cala_run "Removing $pkg" dnf remove -y "$pkg"
      ;;
    *)
      cala_warn "cannot remove $pkg automatically on this OS"
      ;;
  esac
}

cala_add_calagopus_repo() {
  case "$OS_FAMILY" in
    debian)
      mkdir -p /usr/share/keyrings
      cala_run "Downloading the Calagopus APT signing key" curl -fsSL --retry 3 https://packages.calagopus.com/pub.gpg -o "$CALA_APT_KEYRING"
      chmod o+r "$CALA_APT_KEYRING"
      printf 'deb [signed-by=%s] https://packages.calagopus.com/deb stable main\n' "$CALA_APT_KEYRING" >"$CALA_APT_LIST"
      chmod o+r "$CALA_APT_LIST"
      CALA_APT_UPDATED=0
      cala_ok "Calagopus APT repository configured"
      ;;
    rhel)
      cala_run "Importing the Calagopus RPM signing key" rpm --import https://packages.calagopus.com/pubring.gpg
      cat >"$CALA_RPM_REPO" <<'EOF'
[calagopus]
name=Calagopus Repository
baseurl=https://packages.calagopus.com/rpm
enabled=1
gpgcheck=1
gpgkey=https://packages.calagopus.com/pubring.gpg
EOF
      chmod o+r "$CALA_RPM_REPO"
      cala_ok "Calagopus RPM repository configured"
      ;;
    *)
      cala_die "package manager installs require APT (Debian/Ubuntu) or DNF/RPM (Rocky/AlmaLinux)"
      ;;
  esac
}

cala_pg_bin() {
  local tool="$1"
  if [[ -x "/usr/pgsql-18/bin/$tool" ]]; then
    printf '/usr/pgsql-18/bin/%s' "$tool"
  else
    command -v "$tool"
  fi
}

cala_pg_port() {
  local port=""
  if command -v pg_lsclusters >/dev/null 2>&1; then
    port="$(pg_lsclusters -h 2>/dev/null | awk '$1 == "18" && $2 == "main" { print $3; exit }')"
    [[ -n "$port" ]] || port="$(pg_lsclusters -h 2>/dev/null | awk '$1 == "18" { print $3; exit }')"
  fi
  printf '%s' "${port:-5432}"
}

cala_install_postgresql() {
  case "$OS_FAMILY" in
    debian)
      if ((CALA_APT_UPDATED == 0)); then
        cala_run "Updating the package lists" env DEBIAN_FRONTEND=noninteractive apt-get update
        CALA_APT_UPDATED=1
      fi
      if ! apt-cache policy postgresql-18 2>/dev/null | grep -q 'Candidate: [0-9]'; then
        cala_info "PostgreSQL 18 is not in this OS's repositories; adding the official PGDG repository"
        local codename="${OS_CODENAME:-}"
        if [[ -z "$codename" ]] && command -v lsb_release >/dev/null 2>&1; then
          codename="$(lsb_release -cs 2>/dev/null || true)"
        fi
        [[ -n "$codename" ]] || cala_die "could not determine the Debian/Ubuntu release codename for the PostgreSQL repository"
        command -v gpg >/dev/null 2>&1 || cala_pkg_install gnupg
        mkdir -p /usr/share/keyrings
        cala_run "Adding the PostgreSQL signing key" bash -c \
          "curl -fsSL --retry 3 https://www.postgresql.org/media/keys/ACCC4CF8.asc | gpg --batch --yes --dearmor -o '$CALA_PGDG_KEYRING'"
        chmod o+r "$CALA_PGDG_KEYRING"
        printf 'deb [signed-by=%s] https://apt.postgresql.org/pub/repos/apt %s-pgdg main\n' "$CALA_PGDG_KEYRING" "$codename" >"$CALA_PGDG_LIST"
        chmod o+r "$CALA_PGDG_LIST"
        CALA_APT_UPDATED=0
      fi
      cala_pkg_install postgresql-18
      if [[ -f /etc/postgresql/18/main/pg_hba.conf ]]; then
        cala_pg_hba_ensure_calagopus /etc/postgresql/18/main/pg_hba.conf ||
          cala_fail "could not update /etc/postgresql/18/main/pg_hba.conf"
      fi
      cala_run "Starting PostgreSQL" systemctl enable --now postgresql
      if systemctl list-unit-files postgresql@18-main.service >/dev/null 2>&1; then
        cala_run "Starting PostgreSQL 18 cluster" systemctl restart postgresql@18-main
      fi
      ;;
    rhel)
      if ! rpm -q pgdg-redhat-repo >/dev/null 2>&1; then
        local pgdg_url
        pgdg_url="$(cala_pgdg_rpm_url "$OS_VERSION" "$OS_ARCH")" ||
          cala_die "could not determine the PGDG repository URL for $OS_VERSION ($OS_ARCH)"
        cala_run "Adding the PostgreSQL PGDG repository" dnf install -y "$pgdg_url"
      fi
      cala_run "Disabling the default PostgreSQL module" bash -c 'dnf -qy module disable postgresql || true'
      cala_pkg_install postgresql18-server postgresql18-contrib
      if [[ ! -f /var/lib/pgsql/18/data/PG_VERSION ]]; then
        cala_run "Initializing the PostgreSQL 18 database cluster" /usr/pgsql-18/bin/postgresql-18-setup initdb
      fi
      cala_pg_hba_ensure_calagopus /var/lib/pgsql/18/data/pg_hba.conf ||
        cala_fail "could not update /var/lib/pgsql/18/data/pg_hba.conf"
      cala_run "Starting PostgreSQL 18" systemctl enable --now postgresql-18
      cala_run "Reloading PostgreSQL 18" systemctl reload postgresql-18
      ;;
    *)
      cala_die "cannot install PostgreSQL 18 automatically on this OS"
      ;;
  esac
  local pg_port pg_isready_bin
  pg_port="$(cala_pg_port)"
  pg_isready_bin="$(cala_pg_bin pg_isready)"
  (cd / && runuser -u postgres -- "$pg_isready_bin" -p "$pg_port" >/dev/null 2>&1) ||
    cala_fail "PostgreSQL 18 is not accepting connections on port $pg_port"
  cala_ok "PostgreSQL 18 is running on port $pg_port"
}

cala_install_valkey() {
  if cala_port_in_use 6379; then
    cala_ok "A cache server (Valkey/Redis) is already listening on port 6379"
    return 0
  fi
  case "$OS_FAMILY" in
    debian)
      if ((CALA_APT_UPDATED == 0)); then
        cala_run "Updating the package lists" env DEBIAN_FRONTEND=noninteractive apt-get update
        CALA_APT_UPDATED=1
      fi
      if apt-cache policy valkey 2>/dev/null | grep -q 'Candidate: [0-9]'; then
        cala_pkg_install valkey
        cala_run "Starting Valkey" systemctl enable --now valkey-server
        cala_ok "Valkey is running"
      else
        cala_pkg_install redis-server
        cala_run "Starting Redis" systemctl enable --now redis-server
        cala_ok "Redis is running"
      fi
      ;;
    rhel)
      if dnf info valkey >/dev/null 2>&1; then
        cala_pkg_install valkey
        cala_run "Starting Valkey" systemctl enable --now valkey
        cala_ok "Valkey is running"
      else
        cala_pkg_install redis
        cala_run "Starting Redis" systemctl enable --now redis
        cala_ok "Redis is running"
      fi
      ;;
    *)
      cala_die "cannot install Valkey or Redis automatically on this OS"
      ;;
  esac
}

# Generates a 32-char alphanumeric password without pipelines that can trigger SIGPIPE.
cala_random_alnum_32() {
  local raw
  raw="$(openssl rand -base64 64)"
  raw="${raw//[^A-Za-z0-9]/}"
  ((${#raw} >= 32)) || return 1
  printf '%s' "${raw:0:32}"
}

# Creates (or updates password of) role calagopus and database panel owned by calagopus.
# Passes the password via stdin to psql so it never appears in process arguments or logs.
cala_setup_panel_database() {
  local pg_port="$1" db_pass="$2" psql_bin
  psql_bin="$(cala_pg_bin psql)"
  [[ -n "$psql_bin" ]] || cala_fail "psql not found"
  cala_info "Configuring PostgreSQL role 'calagopus' and database 'panel'"
  if ! (cd / && runuser -u postgres -- "$psql_bin" -p "$pg_port" -q -v ON_ERROR_STOP=1) >>"${CALA_LOG_FILE:-/dev/null}" 2>&1 <<EOF; then
DO \$\$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'calagopus') THEN
    CREATE ROLE calagopus WITH LOGIN PASSWORD '${db_pass}';
  ELSE
    ALTER ROLE calagopus WITH LOGIN PASSWORD '${db_pass}';
  END IF;
END
\$\$;
EOF
    cala_fail "Creating PostgreSQL role 'calagopus' failed"
  fi
  if ! (cd / && runuser -u postgres -- "$psql_bin" -p "$pg_port" -tAc "SELECT 1 FROM pg_database WHERE datname = 'panel'" 2>>"${CALA_LOG_FILE:-/dev/null}") | grep -qx 1; then
    cala_run "Creating PostgreSQL database 'panel'" bash -c \
      "cd / && runuser -u postgres -- '$psql_bin' -p '$pg_port' -v ON_ERROR_STOP=1 -c 'CREATE DATABASE panel OWNER calagopus;'"
  else
    cala_run "Ensuring 'calagopus' owns PostgreSQL database 'panel'" bash -c \
      "cd / && runuser -u postgres -- '$psql_bin' -p '$pg_port' -v ON_ERROR_STOP=1 -c 'ALTER DATABASE panel OWNER TO calagopus;'"
  fi
  cala_run "Granting privileges on database 'panel' to 'calagopus'" bash -c \
    "cd / && runuser -u postgres -- '$psql_bin' -p '$pg_port' -d panel -v ON_ERROR_STOP=1 -c 'GRANT ALL ON SCHEMA public TO calagopus;'"
  cala_ok "PostgreSQL database 'panel' ready"
}

cala_drop_panel_database() {
  local dir="$1" pg_port psql_bin pg_isready_bin
  pg_port="$(cala_state_value "$dir" DB_PORT)"
  pg_port="${pg_port:-5432}"
  pg_isready_bin="$(cala_pg_bin pg_isready 2>/dev/null || true)"
  psql_bin="$(cala_pg_bin psql 2>/dev/null || true)"
  if [[ -z "$pg_isready_bin" || -z "$psql_bin" ]] || ! (cd / && runuser -u postgres -- "$pg_isready_bin" -p "$pg_port" >/dev/null 2>&1); then
    cala_warn "PostgreSQL is not running on port $pg_port; could not drop database 'panel' or role 'calagopus'"
    return 0
  fi
  cala_run "Dropping PostgreSQL database 'panel'" bash -c \
    "cd / && runuser -u postgres -- '$psql_bin' -p '$pg_port' -v ON_ERROR_STOP=1 -c 'DROP DATABASE IF EXISTS panel WITH (FORCE);'"
  cala_run "Dropping PostgreSQL role 'calagopus'" bash -c \
    "cd / && runuser -u postgres -- '$psql_bin' -p '$pg_port' -v ON_ERROR_STOP=1 -c 'DROP ROLE IF EXISTS calagopus;'"
  cala_ok "Dropped PostgreSQL database 'panel' and role 'calagopus'"
}

cala_service_logs_to_log() {
  local service="$1"
  cala_log "systemctl status / journalctl for $service:"
  systemctl status --no-pager "$service" >>"${CALA_LOG_FILE:-/dev/null}" 2>&1 || true
  journalctl -u "$service" --no-pager -n 80 >>"${CALA_LOG_FILE:-/dev/null}" 2>&1 || true
}
