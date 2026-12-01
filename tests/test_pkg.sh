# shellcheck shell=bash
# shellcheck disable=SC2030,SC2031 # values are set inside $(...) on purpose
# Package manager method selection, .env and pg_hba.conf edits, install discovery and data paths.

method_choice() {
  local mode="$1" status=0
  shift
  (
    unset CALA_METHOD CALA_HEAVY CALA_EXTENSIONS
    CALA_INTERACTIVE=0
    local assignment
    for assignment in "$@"; do
      printf -v "${assignment%%=*}" '%s' "${assignment#*=}"
    done
    cala_method_questions "$mode" >"$WORK/method.out" 2>"$WORK/method.err"
    printf '%s' "$CALA_METHOD"
  ) || status=$?
  if ((status != 0)); then
    printf '%s exit %s' "$(cat "$WORK/method.err")" "$status"
  fi
}

test_pkg_names_binaries_and_pgdg_url() {
  assert_eq "$(cala_panel_package_name aio)" calagopus-panel-aio
  assert_eq "$(cala_panel_package_name panel)" calagopus-panel
  assert_eq "$(cala_panel_package_name wings)" calagopus-wings
  assert_fails cala_panel_package_name unknown

  assert_eq "$(cala_panel_binary_path aio)" /usr/local/bin/calagopus-panel-aio
  assert_eq "$(cala_panel_binary_path panel)" /usr/local/bin/calagopus-panel
  assert_eq "$(cala_panel_binary_path wings)" /usr/local/bin/calagopus-wings
  assert_fails cala_panel_binary_path unknown

  assert_eq "$(cala_pgdg_rpm_url 9.6 x86_64)" "https://download.postgresql.org/pub/repos/yum/reporpms/EL-9-x86_64/pgdg-redhat-repo-latest.noarch.rpm"
  assert_eq "$(cala_pgdg_rpm_url 10.0 aarch64)" "https://download.postgresql.org/pub/repos/yum/reporpms/EL-10-aarch64/pgdg-redhat-repo-latest.noarch.rpm"
  assert_fails cala_pgdg_rpm_url invalid x86_64
}

test_method_defaults_and_validation() {
  assert_eq "$(method_choice aio)" docker
  assert_eq "$(method_choice panel)" docker
  assert_eq "$(method_choice wings)" docker
  assert_eq "$(method_choice aio CALA_METHOD=docker)" docker
  assert_eq "$(method_choice aio CALA_METHOD=package)" package
  assert_eq "$(method_choice panel CALA_METHOD=package CALA_HEAVY=no CALA_EXTENSIONS=none)" package
  assert_eq "$(method_choice wings CALA_METHOD=package)" package

  local out
  out="$(method_choice aio CALA_METHOD=snap)"
  assert_contains "$out" "CALA_METHOD: 'snap' is not one of: docker package"
  assert_contains "$out" "exit 1"
}

test_method_conflicts_and_inference() {
  local out
  # Unset CALA_METHOD with CALA_HEAVY=yes or CALA_EXTENSIONS infers docker.
  assert_eq "$(method_choice aio CALA_HEAVY=yes)" docker
  assert_contains "$(cat "$WORK/method.out")" "Install method: Docker"
  assert_eq "$(method_choice aio CALA_EXTENSIONS=mint)" docker
  assert_contains "$(cat "$WORK/method.out")" "Install method: Docker"

  # Explicit CALA_METHOD=package with CALA_HEAVY=yes or CALA_EXTENSIONS fails.
  out="$(method_choice aio CALA_METHOD=package CALA_HEAVY=yes)"
  assert_contains "$out" "CALA_METHOD=package conflicts"
  assert_contains "$out" "--method docker"
  assert_contains "$out" "exit 1"

  out="$(method_choice panel CALA_METHOD=package CALA_EXTENSIONS=mint)"
  assert_contains "$out" "CALA_METHOD=package conflicts"
  assert_contains "$out" "--method docker"
  assert_contains "$out" "exit 1"

  # Invalid CALA_HEAVY is caught.
  out="$(method_choice aio CALA_HEAVY=maybe)"
  assert_contains "$out" "CALA_HEAVY: 'maybe' is not yes or no"
  assert_contains "$out" "exit 1"
}

test_env_file_edits() {
  local file="$WORK/env.example"
  cp "$FIXTURES/env.example" "$file"

  assert_ok cala_env_set_key "$file" 0123456789abcdef0123456789abcdef
  assert_file_contains "$file" '^APP_ENCRYPTION_KEY="0123456789abcdef0123456789abcdef"$'
  assert_file_lacks "$file" CHANGEME
  # Second call fails because CHANGEME is already replaced.
  assert_fails cala_env_set_key "$file" ffffffffffffffffffffffffffffffff

  assert_ok cala_env_set_database_url "$file" "postgresql://calagopus:Ab12Cd34Ef56Gh78Ij90Kl12Mn34Op56@localhost:5432/panel"
  assert_file_contains "$file" '^DATABASE_URL="postgresql://calagopus:Ab12Cd34Ef56Gh78Ij90Kl12Mn34Op56@localhost:5432/panel"$'
  assert_eq "$(grep -c '^DATABASE_URL=' "$file")" 1

  assert_ok cala_env_set "$file" BIND 127.0.0.1
  assert_file_contains "$file" '^BIND=127\.0\.0\.1$'
  assert_ok cala_env_set "$file" BIND 0.0.0.0
  assert_file_contains "$file" '^BIND=0\.0\.0\.0$'
  assert_eq "$(grep -c '^BIND=' "$file")" 1

  assert_ok cala_env_set "$file" APP_TRUSTED_PROXIES 127.0.0.1,::1
  assert_file_contains "$file" '^APP_TRUSTED_PROXIES=127\.0\.0\.1,::1$'
  assert_ok cala_env_set "$file" APP_TRUSTED_PROXIES 127.0.0.1
  assert_eq "$(grep -c '^APP_TRUSTED_PROXIES=' "$file")" 1
}

test_pg_hba_ensure_calagopus() {
  local file="$WORK/pg_hba.conf"
  cat >"$file" <<'EOF'
# TYPE  DATABASE        USER            ADDRESS                 METHOD
local   all             all                                     peer
host    all             all             127.0.0.1/32            ident
host    all             all             ::1/128                 ident
EOF
  assert_ok cala_pg_hba_ensure_calagopus "$file"
  assert_file_contains "$file" '^host[[:space:]]+panel[[:space:]]+calagopus[[:space:]]+127\.0\.0\.1/32[[:space:]]+scram-sha-256$'
  assert_file_contains "$file" '^host[[:space:]]+panel[[:space:]]+calagopus[[:space:]]+::1/128[[:space:]]+scram-sha-256$'

  # Rules must appear BEFORE the catch-all ident lines.
  local cala_line ident_line
  cala_line="$(grep -n 'panel.*calagopus.*127\.0\.0\.1/32' "$file" | cut -d: -f1)"
  ident_line="$(grep -n 'all.*127\.0\.0\.1/32.*ident' "$file" | cut -d: -f1)"
  ((cala_line < ident_line)) || fail "calagopus rule ($cala_line) was not placed before ident rule ($ident_line)"

  # Idempotent: calling again adds no duplicate lines.
  local before after
  before="$(cat "$file")"
  assert_ok cala_pg_hba_ensure_calagopus "$file"
  after="$(cat "$file")"
  assert_eq "$after" "$before" "pg_hba.conf changed on second run"

  # Works even if there are no existing host lines.
  printf 'local all all peer\n' >"$file"
  assert_ok cala_pg_hba_ensure_calagopus "$file"
  assert_file_contains "$file" 'panel.*calagopus.*127\.0\.0\.1/32.*scram-sha-256'
  assert_file_contains "$file" 'panel.*calagopus.*::1/128.*scram-sha-256'
}

test_find_installs_and_method_docker_and_package() {
  local CALA_REGISTRY="$WORK/pkg-registry"
  local CALA_PKG_PANEL_DIR="$WORK/etc-calagopus"
  local CALA_PKG_WINGS_DIR="$WORK/etc-calagopus-wings"
  local CALA_SYSTEMD_DIR="$WORK/systemd"
  local docker_dir="$WORK/docker-panel"
  local out

  mkdir -p "$docker_dir" "$CALA_PKG_PANEL_DIR" "$CALA_PKG_WINGS_DIR" "$CALA_SYSTEMD_DIR"
  cp "$FIXTURES/compose.yml" "$docker_dir/compose.yml"
  # Older Docker state file without METHOD= must default to docker.
  cala_write_state "$docker_dir" MODE=panel DOMAIN=old.example.com
  assert_eq "$(cala_install_method "$docker_dir")" docker

  # Package AIO registered via state file.
  cp "$FIXTURES/env.example" "$CALA_PKG_PANEL_DIR/.env"
  cala_write_state "$CALA_PKG_PANEL_DIR" METHOD=package MODE=aio PACKAGE=calagopus-panel-aio
  assert_eq "$(cala_install_method "$CALA_PKG_PANEL_DIR")" package

  # Native package wings discovered via systemd unit without state file.
  printf '[Service]\nExecStart=/usr/local/bin/calagopus-wings\n' >"$CALA_SYSTEMD_DIR/wings.service"
  assert_eq "$(cala_install_method "$CALA_PKG_WINGS_DIR")" package

  out="$(cala_find_installs)"
  assert_contains "$out" "panel $docker_dir"
  assert_contains "$out" "aio $CALA_PKG_PANEL_DIR"
  assert_contains "$out" "wings $CALA_PKG_WINGS_DIR"

  # Package data paths: package wings includes /var/log/calagopus-wings.
  assert_eq "$(cala_data_paths panel /etc/calagopus package)" /etc/calagopus
  assert_contains "$(cala_data_paths aio /etc/calagopus package)" /var/lib/calagopus-wings
  assert_eq "$(cala_data_paths wings /etc/calagopus-wings package)" "$(printf '/etc/calagopus-wings\n/var/lib/calagopus-wings\n/var/log/calagopus-wings')"

  # Firewall ports work for all modes.
  assert_eq "$(cala_firewall_tcp_ports panel panel.example.com 22)" "22 80 443"
  assert_eq "$(cala_firewall_tcp_ports aio "" 22)" "22 8000 2022"
  assert_eq "$(cala_firewall_tcp_ports wings "" 22)" "22 8080 2022"
}

test_package_panel_summaries_and_extensions_refused() {
  local out
  out="$(
    CALA_METHOD=package
    CALA_PANEL_DIR=/etc/calagopus CALA_APP_URL=http://203.0.113.5:8000 CALA_PUBLIC_IP=203.0.113.5
    CALA_CREATE_ADMIN=yes CALA_ADMIN_USERNAME=admin CALA_ADMIN_EMAIL=a@example.com
    CALA_FIREWALL=no CALA_DOMAIN="" CALA_LOG_FILE=/dev/null
    cala_panel_summary aio no
    cala_panel_final_summary aio no
  )"
  assert_contains "$out" "All-in-One (panel + Wings), package manager (calagopus-panel-aio)"
  assert_contains "$out" "journalctl -u calagopus-panel"
  assert_contains "$out" "Back up /etc/calagopus/.env now."
  [[ "$out" != *"Time zone:"* ]] || fail "package summary should not mention container Time zone"
  [[ "$out" != *"choose Extensions"* ]] || fail "package summary should not mention Extensions"

  # Extensions action refuses a package panel install.
  local CALA_REGISTRY="$WORK/ext-registry"
  local CALA_PKG_PANEL_DIR="$WORK/ext-etc-calagopus"
  local CALA_PKG_WINGS_DIR="$WORK/ext-etc-wings"
  local CALA_SYSTEMD_DIR="$WORK/ext-systemd"
  mkdir -p "$CALA_PKG_PANEL_DIR" "$CALA_SYSTEMD_DIR"
  cp "$FIXTURES/env.example" "$CALA_PKG_PANEL_DIR/.env"
  cala_write_state "$CALA_PKG_PANEL_DIR" METHOD=package MODE=panel PACKAGE=calagopus-panel
  out="$(cala_extensions_action 2>&1)" && fail "extensions action accepted a package panel"
  assert_contains "$out" "package manager"
  assert_contains "$out" "https://calagopus.com/docs/panel/installation/docker"
}
