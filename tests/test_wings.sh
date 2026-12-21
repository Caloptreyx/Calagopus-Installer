# shellcheck shell=bash
# shellcheck disable=SC2030,SC2031 # values are set inside $(...) on purpose
# Wings TLS certificate modes: validators, compose edits, Caddy scoping, Certbot hook, custom & self-signed certs,
# question logic, firewall ports and summaries.

make_test_cert() {
  local dir="$1" cn="$2" san="$3" key_type="${4:-ec}"
  mkdir -p "$dir"
  if [[ "$key_type" == rsa ]]; then
    openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=$cn" \
      -addext "subjectAltName=$san" \
      -keyout "$dir/privkey.pem" -out "$dir/fullchain.pem" 2>/dev/null
  else
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 1 -subj "/CN=$cn" \
      -addext "subjectAltName=$san" \
      -keyout "$dir/privkey.pem" -out "$dir/fullchain.pem" 2>/dev/null
  fi
}

test_wings_cert_validators() {
  assert_ok cala_valid_email_or_empty ""
  assert_ok cala_valid_email_or_empty admin@example.com
  assert_fails cala_valid_email_or_empty not-an-email

  local ec="$WORK/ec" rsa="$WORK/rsa" enc="$WORK/enc.key" bad="$WORK/bad.pem"
  make_test_cert "$ec" node1.example.com "DNS:node1.example.com" ec
  make_test_cert "$rsa" node2.example.com "DNS:node2.example.com" rsa
  openssl genpkey -algorithm RSA -aes256 -pass pass:secret -out "$enc" 2>/dev/null
  printf 'not a cert\n' >"$bad"

  assert_ok cala_valid_cert_file "$ec/fullchain.pem"
  assert_ok cala_valid_key_file "$ec/privkey.pem"
  assert_ok cala_valid_cert_file "$rsa/fullchain.pem"
  assert_ok cala_valid_key_file "$rsa/privkey.pem"
  assert_ok cala_cert_matches_key "$ec/fullchain.pem" "$ec/privkey.pem"
  assert_ok cala_cert_matches_key "$rsa/fullchain.pem" "$rsa/privkey.pem"

  assert_fails cala_cert_matches_key "$ec/fullchain.pem" "$rsa/privkey.pem"
  assert_fails cala_valid_cert_file "$bad"
  assert_fails cala_valid_cert_file "$ec/privkey.pem"
  assert_fails cala_valid_cert_file "relative/fullchain.pem"
  assert_fails cala_valid_key_file "$bad"
  assert_fails cala_valid_key_file "$enc"
  assert_fails cala_valid_key_file "$ec/fullchain.pem"

  assert_eq "$(cala_cert_first_domain "$ec/fullchain.pem")" node1.example.com
  local wild="$WORK/wild"
  make_test_cert "$wild" "*.example.com" "DNS:*.example.com" ec
  assert_eq "$(cala_cert_first_domain "$wild/fullchain.pem")" ""
}

test_wings_compose_ssl_and_proxy() {
  local file="$WORK/wings.ssl.yml"
  cp "$FIXTURES/wings.compose.local.yml" "$file"
  assert_ok cala_wings_compose_set_ssl "$file" /etc/ssl/certs/wings/fullchain.pem /etc/ssl/certs/wings/privkey.pem
  assert_file_contains "$file" "^      CALAGOPUS_API_SSL_ENABLED: 'true'\$"
  assert_file_contains "$file" "^      CALAGOPUS_API_SSL_CERT: '/etc/ssl/certs/wings/fullchain\\.pem'\$"
  assert_file_contains "$file" "^      CALAGOPUS_API_SSL_KEY: '/etc/ssl/certs/wings/privkey\\.pem'\$"

  # Updating an existing key replaces it in place rather than duplicating it.
  assert_ok cala_wings_compose_set_env "$file" CALAGOPUS_API_SSL_ENABLED false
  assert_eq "$(grep -c 'CALAGOPUS_API_SSL_ENABLED:' "$file")" 1
  assert_file_contains "$file" "^      CALAGOPUS_API_SSL_ENABLED: 'false'\$"

  local proxy="$WORK/wings.proxy.yml"
  cp "$FIXTURES/wings.compose.local.yml" "$proxy"
  assert_ok cala_wings_compose_bind_loopback "$proxy"
  assert_file_contains "$proxy" '^      - 127\.0\.0\.1:8080:8080$'
  assert_file_contains "$proxy" '^      - 2022:2022$'
  assert_ok cala_wings_compose_set_trusted_proxies "$proxy" 172.20.0.1
  assert_file_contains "$proxy" '^      CALAGOPUS_API_TRUSTED_PROXIES: '\''\["172\.20\.0\.1"\]'\''$'
}

test_wings_caddy_scoped_removal() {
  local file="$WORK/Caddyfile.both" CALA_CADDY_MARKER="# Managed by Calagopus-Installer"
  {
    printf 'other.example.com {\n    reverse_proxy 127.0.0.1:3000\n}\n\n'
    cala_caddy_site panel.example.com
    printf '\n'
    cala_caddy_wings_site node1.example.com
  } >"$file"

  assert_file_contains "$file" '^node1\.example\.com \{$'
  assert_file_contains "$file" 'reverse_proxy 127\.0\.0\.1:8080'
  # Wings site must not set request_body max_size (would cut off server transfers).
  cala_caddy_wings_site node1.example.com >"$WORK/wings.caddy"
  assert_file_lacks "$WORK/wings.caddy" 'request_body|encode'

  # Removing only Wings leaves Panel and other sites intact.
  cala_caddyfile_without_ours "$file" "Calagopus Wings" >"$WORK/Caddyfile.no_wings"
  assert_file_lacks "$WORK/Caddyfile.no_wings" 'node1\.example\.com|127\.0\.0\.1:8080'
  assert_file_contains "$WORK/Caddyfile.no_wings" 'panel\.example\.com'
  assert_file_contains "$WORK/Caddyfile.no_wings" '127\.0\.0\.1:8000'
  assert_file_contains "$WORK/Caddyfile.no_wings" '127\.0\.0\.1:3000'

  # Removing only Panel leaves Wings and other sites intact.
  cala_caddyfile_without_ours "$file" "Calagopus panel" >"$WORK/Caddyfile.no_panel"
  assert_file_lacks "$WORK/Caddyfile.no_panel" 'panel\.example\.com|127\.0\.0\.1:8000'
  assert_file_contains "$WORK/Caddyfile.no_panel" 'node1\.example\.com'
  assert_file_contains "$WORK/Caddyfile.no_panel" '127\.0\.0\.1:8080'
  assert_file_contains "$WORK/Caddyfile.no_panel" '127\.0\.0\.1:3000'
}

test_wings_certbot_hook_and_file_install() {
  local archive="$WORK/le/archive/node1.example.com" live="$WORK/le/live/node1.example.com" dest="$WORK/wings-certs" hook="$WORK/wings-certs.sh"
  make_test_cert "$archive" node1.example.com "DNS:node1.example.com" ec
  mkdir -p "$live"
  ln -s "$archive/fullchain.pem" "$live/fullchain.pem"
  ln -s "$archive/privkey.pem" "$live/privkey.pem"

  cala_wings_certbot_hook_script node1.example.com "$WORK/le/live" "$dest" >"$hook"
  chmod 755 "$hook"
  assert_ok bash -n "$hook"
  assert_ok "$hook"
  assert_ok cala_valid_cert_file "$dest/fullchain.pem"
  assert_ok cala_valid_key_file "$dest/privkey.pem"
  assert_ok cala_cert_matches_key "$dest/fullchain.pem" "$dest/privkey.pem"
  assert_eq "$(stat -c %a "$dest/fullchain.pem")" 644
  assert_eq "$(stat -c %a "$dest/privkey.pem")" 600
  [[ ! -L "$dest/fullchain.pem" && ! -L "$dest/privkey.pem" ]] || fail "hook left symlinks instead of dereferenced copies"

  # Custom file install: copying into a fresh dir and re-installing in-place must both work.
  local custom_dest="$WORK/custom-certs"
  assert_ok cala_wings_install_cert_files "$archive/fullchain.pem" "$archive/privkey.pem" "$custom_dest"
  assert_eq "$(stat -c %a "$custom_dest/fullchain.pem")" 644
  assert_eq "$(stat -c %a "$custom_dest/privkey.pem")" 600
  assert_ok cala_wings_install_cert_files "$custom_dest/fullchain.pem" "$custom_dest/privkey.pem" "$custom_dest"
  assert_ok cala_cert_matches_key "$custom_dest/fullchain.pem" "$custom_dest/privkey.pem"
}

test_wings_selfsigned_generation() {
  local dest1="$WORK/ss-domain" dest2="$WORK/ss-ip" dest3="$WORK/ss-local"
  assert_ok cala_wings_generate_selfsigned_cert node1.example.com 203.0.113.10 "$dest1"
  assert_ok cala_valid_cert_file "$dest1/fullchain.pem"
  assert_ok cala_valid_key_file "$dest1/privkey.pem"
  assert_ok cala_cert_matches_key "$dest1/fullchain.pem" "$dest1/privkey.pem"
  assert_eq "$(stat -c %a "$dest1/fullchain.pem")" 644
  assert_eq "$(stat -c %a "$dest1/privkey.pem")" 600
  assert_eq "$(cala_cert_first_domain "$dest1/fullchain.pem")" node1.example.com
  assert_contains "$(openssl x509 -in "$dest1/fullchain.pem" -noout -ext subjectAltName)" "IP Address:203.0.113.10"

  assert_ok cala_wings_generate_selfsigned_cert "" 203.0.113.10 "$dest2"
  assert_ok cala_cert_matches_key "$dest2/fullchain.pem" "$dest2/privkey.pem"
  assert_contains "$(openssl x509 -in "$dest2/fullchain.pem" -noout -ext subjectAltName)" "IP Address:203.0.113.10"

  assert_ok cala_wings_generate_selfsigned_cert "" "" "$dest3"
  assert_ok cala_cert_matches_key "$dest3/fullchain.pem" "$dest3/privkey.pem"
  assert_contains "$(openssl x509 -in "$dest3/fullchain.pem" -noout -ext subjectAltName)" "DNS:localhost"
}

# wings_cert_choice [DNS_RC=0|1] [VAR=value...]: runs cala_wings_cert_questions non-interactively with mocked DNS.
wings_cert_choice() {
  local dns_rc="$1" status=0
  shift
  (
    unset CALA_WINGS_CERT CALA_WINGS_DOMAIN CALA_WINGS_CERT_EMAIL CALA_WINGS_CERT_FILE CALA_WINGS_KEY_FILE CALA_IGNORE_DNS
    CALA_INTERACTIVE=0
    CALA_PUBLIC_IP=203.0.113.10
    # shellcheck disable=SC2329 # overrides the sourced helpers in this subshell
    cala_detect_public_ip() { :; }
    # shellcheck disable=SC2329
    cala_check_dns() { return "$dns_rc"; }
    local assignment
    for assignment in "$@"; do
      printf -v "${assignment%%=*}" '%s' "${assignment#*=}"
    done
    cala_wings_cert_questions >/dev/null 2>"$WORK/wcert.err"
    printf '%s|%s|%s|%s|%s' "$CALA_WINGS_CERT" "$CALA_WINGS_DOMAIN" "$CALA_WINGS_CERT_EMAIL" "$CALA_WINGS_CERT_FILE" "$CALA_WINGS_KEY_FILE"
  ) || status=$?
  if ((status != 0)); then
    printf '%s exit %s' "$(cat "$WORK/wcert.err")" "$status"
  fi
}

test_wings_cert_questions_modes_and_conflicts() {
  assert_eq "$(wings_cert_choice 0)" "none||||"
  assert_eq "$(wings_cert_choice 0 CALA_WINGS_CERT=none)" "none||||"
  assert_eq "$(wings_cert_choice 0 CALA_WINGS_CERT=letsencrypt CALA_WINGS_DOMAIN=Node1.Example.COM CALA_WINGS_CERT_EMAIL=ops@example.com)" \
    "letsencrypt|node1.example.com|ops@example.com||"
  assert_eq "$(wings_cert_choice 0 CALA_WINGS_CERT=letsencrypt CALA_WINGS_DOMAIN=node1.example.com)" \
    "letsencrypt|node1.example.com|||"
  assert_eq "$(wings_cert_choice 0 CALA_WINGS_CERT=caddy CALA_WINGS_DOMAIN=node1.example.com)" \
    "caddy|node1.example.com|||"
  assert_eq "$(wings_cert_choice 0 CALA_WINGS_CERT=selfsigned)" "selfsigned||||"
  assert_eq "$(wings_cert_choice 0 CALA_WINGS_CERT=selfsigned CALA_WINGS_DOMAIN=Node.Local.Example)" \
    "selfsigned|node.local.example|||"

  # DNS failure stops unless CALA_IGNORE_DNS=yes.
  local out
  out="$(wings_cert_choice 1 CALA_WINGS_CERT=letsencrypt CALA_WINGS_DOMAIN=node1.example.com)"
  assert_contains "$out" "fix the DNS records"
  assert_contains "$out" "exit 1"
  assert_eq "$(wings_cert_choice 1 CALA_WINGS_CERT=letsencrypt CALA_WINGS_DOMAIN=node1.example.com CALA_IGNORE_DNS=yes)" \
    "letsencrypt|node1.example.com|||"

  # Custom cert inference and mismatch rejection.
  local c1="$WORK/q-c1" c2="$WORK/q-c2"
  make_test_cert "$c1" node1.example.com "DNS:node1.example.com" ec
  make_test_cert "$c2" node2.example.com "DNS:node2.example.com" ec
  assert_eq "$(wings_cert_choice 0 "CALA_WINGS_CERT_FILE=$c1/fullchain.pem" "CALA_WINGS_KEY_FILE=$c1/privkey.pem")" \
    "custom|node1.example.com||$c1/fullchain.pem|$c1/privkey.pem"
  out="$(wings_cert_choice 0 CALA_WINGS_CERT=custom "CALA_WINGS_CERT_FILE=$c1/fullchain.pem" "CALA_WINGS_KEY_FILE=$c2/privkey.pem")"
  assert_contains "$out" "do not match"
  assert_contains "$out" "exit 1"

  # Ambiguous or conflicting settings fail cleanly.
  out="$(wings_cert_choice 0 CALA_WINGS_DOMAIN=node1.example.com)"
  assert_contains "$out" "without CALA_WINGS_CERT"
  out="$(wings_cert_choice 0 CALA_WINGS_CERT=none CALA_WINGS_DOMAIN=node1.example.com)"
  assert_contains "$out" "conflicts"
  out="$(wings_cert_choice 0 CALA_WINGS_CERT=none "CALA_WINGS_CERT_FILE=$c1/fullchain.pem")"
  assert_contains "$out" "conflicts"
  out="$(wings_cert_choice 0 CALA_WINGS_CERT=letsencrypt "CALA_WINGS_CERT_FILE=$c1/fullchain.pem")"
  assert_contains "$out" "conflicts"
  out="$(wings_cert_choice 0 CALA_WINGS_CERT=bogus)"
  assert_contains "$out" "is not one of: none letsencrypt caddy custom selfsigned"
}

test_wings_firewall_and_summaries() {
  assert_eq "$(cala_firewall_tcp_ports wings "" 22 none)" "22 8080 2022"
  assert_eq "$(cala_firewall_tcp_ports wings "" 22 letsencrypt)" "22 80 8080 2022"
  assert_eq "$(cala_firewall_tcp_ports wings "" 22 caddy)" "22 80 443 2022"
  assert_eq "$(cala_firewall_tcp_ports wings "" 22 custom)" "22 8080 2022"
  assert_eq "$(cala_firewall_tcp_ports wings "" 22 selfsigned)" "22 8080 2022"

  local out
  out="$(
    CALA_WINGS_DIR=/opt/calagopus-wings CALA_PUBLIC_IP=203.0.113.10 CALA_WINGS_PANEL_URL=""
    CALA_FIREWALL=yes CALA_SSH_PORT=22 CALA_GAME_PORTS=25565 CALA_LOG_FILE=/dev/null
    CALA_WINGS_CERT=letsencrypt CALA_WINGS_DOMAIN=node1.example.com
    cala_wings_summary
    cala_wings_final_summary no "pairing code: ABCD-1234"
  )"
  assert_contains "$out" "Let's Encrypt (Certbot) for node1.example.com on port 8080"
  assert_contains "$out" "TCP 22 80 8080 2022"
  assert_contains "$out" "https://node1.example.com:8080"
  assert_contains "$out" "$CALA_WINGS_CERTBOT_HOOK"

  out="$(
    CALA_WINGS_DIR=/opt/calagopus-wings CALA_PUBLIC_IP=203.0.113.10 CALA_WINGS_PANEL_URL=""
    CALA_FIREWALL=yes CALA_SSH_PORT=22 CALA_GAME_PORTS="" CALA_LOG_FILE=/dev/null
    CALA_WINGS_CERT=caddy CALA_WINGS_DOMAIN=node1.example.com
    cala_wings_summary
    cala_wings_final_summary no "pairing code: ABCD-1234"
  )"
  assert_contains "$out" "Caddy reverse proxy for node1.example.com on port 443"
  assert_contains "$out" "TCP 22 80 443 2022"
  assert_contains "$out" "Node Address:  https://node1.example.com"

  out="$(
    CALA_WINGS_DIR=/opt/calagopus-wings CALA_PUBLIC_IP=203.0.113.10 CALA_WINGS_PANEL_URL=https://panel.example.com
    CALA_FIREWALL=no CALA_LOG_FILE=/dev/null
    CALA_WINGS_CERT=selfsigned CALA_WINGS_DOMAIN=""
    cala_wings_summary
    cala_wings_final_summary yes
  )"
  assert_contains "$out" "self-signed (203.0.113.10) on port 8080"
  assert_contains "$out" "Node URL: https://203.0.113.10:8080"
  assert_contains "$out" "valid 365 days"
}
