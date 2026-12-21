# shellcheck shell=bash
# Wings node in Docker, paired with an existing panel. Follows https://calagopus.com/docs/wings/installation/docker,
# https://calagopus.com/docs/wings/next-steps/configure-node, /docs/wings/next-steps/ssl and /reverse-proxy.

cala_wings_cert_questions() {
  cala_step "Wings TLS certificate"

  local preset_cert_files=0
  if [[ -n "${CALA_WINGS_CERT_FILE:-}" || -n "${CALA_WINGS_KEY_FILE:-}" ]]; then
    preset_cert_files=1
  fi

  if ! cala_is_set CALA_WINGS_CERT; then
    if ((preset_cert_files == 1)); then
      CALA_WINGS_CERT=custom
      cala_info "Certificate: using custom files from CALA_WINGS_CERT_FILE / CALA_WINGS_KEY_FILE."
    elif [[ -n "${CALA_WINGS_DOMAIN:-}" ]] && ((CALA_INTERACTIVE == 0)); then
      cala_die "CALA_WINGS_DOMAIN is set without CALA_WINGS_CERT: set CALA_WINGS_CERT=letsencrypt, caddy or selfsigned"
    fi
  fi

  cala_info "When the panel uses HTTPS, browsers need HTTPS to Wings too (unless the node uses Wings Proxy Mode)."
  cala_choose CALA_WINGS_CERT "How should Wings serve HTTPS?" none \
    "none|None: plain HTTP on port 8080 (Wings Proxy Mode, LAN, or set up SSL later)" \
    "letsencrypt|Let's Encrypt (Certbot): built-in Wings SSL on port 8080 (needs a domain and port 80)" \
    "caddy|Caddy reverse proxy: automatic HTTPS on port 443 (needs a domain and ports 80 and 443)" \
    "custom|Existing certificate: built-in Wings SSL on port 8080 from your own cert and key files" \
    "selfsigned|Self-signed certificate: built-in Wings SSL on port 8080 (generated locally, untrusted by browsers)"

  case "$CALA_WINGS_CERT" in
    none)
      [[ -z "${CALA_WINGS_DOMAIN:-}" ]] ||
        cala_die "CALA_WINGS_CERT=none conflicts with CALA_WINGS_DOMAIN=$CALA_WINGS_DOMAIN"
      ((preset_cert_files == 0)) ||
        cala_die "CALA_WINGS_CERT=none conflicts with CALA_WINGS_CERT_FILE/CALA_WINGS_KEY_FILE"
      CALA_WINGS_DOMAIN=""
      CALA_WINGS_CERT_EMAIL=""
      CALA_WINGS_CERT_FILE=""
      CALA_WINGS_KEY_FILE=""
      ;;
    letsencrypt | caddy)
      ((preset_cert_files == 0)) ||
        cala_die "CALA_WINGS_CERT=$CALA_WINGS_CERT conflicts with CALA_WINGS_CERT_FILE/CALA_WINGS_KEY_FILE"
      cala_ask CALA_WINGS_DOMAIN "Domain for Wings" "" cala_valid_domain "a domain like node1.example.com"
      CALA_WINGS_DOMAIN="${CALA_WINGS_DOMAIN,,}"
      if [[ "$CALA_WINGS_CERT" == letsencrypt ]]; then
        cala_ask CALA_WINGS_CERT_EMAIL "Email for Let's Encrypt (optional, empty for none)" "" cala_valid_email_or_empty "an email address, or empty"
      else
        CALA_WINGS_CERT_EMAIL=""
      fi
      CALA_WINGS_CERT_FILE=""
      CALA_WINGS_KEY_FILE=""
      if [[ -z "$CALA_PUBLIC_IP" ]]; then
        unset CALA_PUBLIC_IP
        cala_ask CALA_PUBLIC_IP "Public IPv4 address of this server" "" cala_valid_ipv4 "an IPv4 address"
      fi
      cala_valid_ipv4 "$CALA_PUBLIC_IP" || cala_die "CALA_PUBLIC_IP: '$CALA_PUBLIC_IP' is not an IPv4 address"
      cala_info "Public IPv4: $CALA_PUBLIC_IP"
      local ipv6
      ipv6="$(cala_detect_public_ip 6)"
      if ! cala_check_dns "$CALA_WINGS_DOMAIN" "$CALA_PUBLIC_IP" "$ipv6"; then
        cala_info "A certificate can only be issued once $CALA_WINGS_DOMAIN points at this server."
        cala_ask_yes_no CALA_IGNORE_DNS "Continue anyway?" n
        [[ "$CALA_IGNORE_DNS" == yes ]] || cala_die "fix the DNS records (see above), wait for them to update, then run the installer again"
      fi
      ;;
    custom)
      while true; do
        cala_ask CALA_WINGS_CERT_FILE "Path to the certificate / fullchain PEM file" "" cala_valid_cert_file "an absolute path to a readable PEM certificate"
        cala_ask CALA_WINGS_KEY_FILE "Path to the private key PEM file" "" cala_valid_key_file "an absolute path to a readable, unencrypted PEM private key"
        if cala_cert_matches_key "$CALA_WINGS_CERT_FILE" "$CALA_WINGS_KEY_FILE"; then
          break
        fi
        if ((CALA_INTERACTIVE == 0 || preset_cert_files == 1)); then
          cala_die "CALA_WINGS_CERT_FILE ($CALA_WINGS_CERT_FILE) and CALA_WINGS_KEY_FILE ($CALA_WINGS_KEY_FILE) do not match"
        fi
        cala_warn "that certificate and private key do not match, try again"
        unset CALA_WINGS_CERT_FILE CALA_WINGS_KEY_FILE
      done
      if cala_is_set CALA_WINGS_DOMAIN; then
        cala_valid_domain_or_empty "$CALA_WINGS_DOMAIN" ||
          cala_die "CALA_WINGS_DOMAIN: '$CALA_WINGS_DOMAIN' is not a domain like node1.example.com, or empty"
        CALA_WINGS_DOMAIN="${CALA_WINGS_DOMAIN,,}"
      else
        CALA_WINGS_DOMAIN="$(cala_cert_first_domain "$CALA_WINGS_CERT_FILE")"
      fi
      CALA_WINGS_CERT_EMAIL=""
      ;;
    selfsigned)
      ((preset_cert_files == 0)) ||
        cala_die "CALA_WINGS_CERT=selfsigned conflicts with CALA_WINGS_CERT_FILE/CALA_WINGS_KEY_FILE"
      cala_warn "Browsers and the Panel do not trust self-signed certificates by default; use this only for testing or private setups where you trust the certificate yourself."
      cala_ask CALA_WINGS_DOMAIN "Domain for the self-signed certificate (empty to use the server IP)" "" cala_valid_domain_or_empty "a domain like node1.example.com, or empty"
      CALA_WINGS_DOMAIN="${CALA_WINGS_DOMAIN,,}"
      CALA_WINGS_CERT_EMAIL=""
      CALA_WINGS_CERT_FILE=""
      CALA_WINGS_KEY_FILE=""
      ;;
  esac
}

cala_wings_questions() {
  cala_step "Wings node settings"
  cala_ask CALA_WINGS_DIR "Install directory" /opt/calagopus-wings cala_valid_install_dir "an absolute directory path"
  if [[ -f "$CALA_WINGS_DIR/compose.yml" ]]; then
    if ((CALA_INTERACTIVE == 1)); then
      local CALA_RUN_UPDATE
      cala_ask_yes_no CALA_RUN_UPDATE "Wings is already installed in $CALA_WINGS_DIR. Update it instead?" y
      if [[ "$CALA_RUN_UPDATE" == yes ]]; then
        cala_update
        exit 0
      fi
    fi
    cala_die "Wings is already installed in $CALA_WINGS_DIR. Use the Update action, or Uninstall first."
  fi
  cala_ask CALA_TIMEZONE "Time zone for the container" "$(cala_detect_timezone)" cala_valid_timezone "a time zone like Europe/Berlin or UTC"

  [[ -n "${CALA_PUBLIC_IP:-}" ]] || CALA_PUBLIC_IP="$(cala_detect_public_ip 4)"
  [[ -n "$CALA_PUBLIC_IP" ]] || CALA_PUBLIC_IP="$(cala_detect_local_ipv4)"

  cala_wings_cert_questions

  cala_info ""
  cala_info "Pairing: by default Wings starts without a configuration and prints a pairing code; you then"
  cala_info "use Admin -> Nodes -> Create -> Pair a Waiting Node in the panel."
  cala_info "Or enroll it now: create the node in the panel, open its Configuration tab, click"
  cala_info "Generate Enrollment Command, and paste the Panel URL and code here (valid for 30 minutes)."
  cala_ask CALA_WINGS_PANEL_URL "Panel URL for enrollment (empty to pair later)" "" cala_valid_url_or_empty "a URL like https://panel.example.com"
  if [[ -n "$CALA_WINGS_PANEL_URL" ]]; then
    cala_ask CALA_WINGS_ENROLL_CODE "Enrollment code" "" cala_valid_enroll_code "the code from the enrollment command"
  else
    CALA_WINGS_ENROLL_CODE=""
  fi

  cala_firewall_questions wings
}

cala_wings_cert_summary_line() {
  case "$CALA_WINGS_CERT" in
    letsencrypt) printf "Let's Encrypt (Certbot) for %s on port 8080" "$CALA_WINGS_DOMAIN" ;;
    caddy) printf "Caddy reverse proxy for %s on port 443" "$CALA_WINGS_DOMAIN" ;;
    custom) printf "existing files (%s) on port 8080" "$CALA_WINGS_CERT_FILE" ;;
    selfsigned) printf "self-signed (%s) on port 8080" "${CALA_WINGS_DOMAIN:-${CALA_PUBLIC_IP:-localhost}}" ;;
    *) printf "none (plain HTTP on port 8080)" ;;
  esac
}

cala_wings_summary() {
  cala_step "Summary"
  cala_info "Install:     Wings node"
  cala_info "Directory:   $CALA_WINGS_DIR (config in $CALA_WINGS_DIR/config, game data in /var/lib/calagopus-wings)"
  cala_info "Certificate: $(cala_wings_cert_summary_line)"
  cala_info "Pairing:     $([[ -n "$CALA_WINGS_PANEL_URL" ]] && echo "enroll with $CALA_WINGS_PANEL_URL" || echo "pairing code, from the panel")"
  cala_info "Firewall:    $([[ "$CALA_FIREWALL" == yes ]] && echo "TCP $(cala_firewall_tcp_ports wings "" "$CALA_SSH_PORT" "$CALA_WINGS_CERT")${CALA_GAME_PORTS:+, games $CALA_GAME_PORTS}" || echo unchanged)"
}

cala_wings_final_summary() {
  local paired="$1" code_lines="${2:-}" host="${CALA_WINGS_DOMAIN:-${CALA_PUBLIC_IP:-<node-ip>}}"
  cala_step "Done"
  if [[ "$paired" == no ]]; then
    cat <<EOF
  Wings is waiting to be paired. Its pairing code is in its log:
$(printf '%s\n' "${code_lines:-    (not printed yet; run: cd $CALA_WINGS_DIR && sudo docker compose logs wings)}" | sed 's/^/    /')

  In the panel: Admin -> Nodes -> Create -> Pair a Waiting Node
EOF
    case "$CALA_WINGS_CERT" in
      caddy)
        cat <<EOF
    Node Address:  https://$CALA_WINGS_DOMAIN
    Pairing Code:  the code above (after five wrong tries Wings prints a new one)
EOF
        ;;
      letsencrypt | custom | selfsigned)
        cat <<EOF
    Node Address:  http://$host:8080   (setup mode listens on HTTP until paired)
    Pairing Code:  the code above (after five wrong tries Wings prints a new one)
  Once paired, Wings switches to HTTPS with the installed certificate: change the node URL
  under Admin -> Nodes -> (your node) -> General to https://$host:8080.
EOF
        ;;
      *)
        cat <<EOF
    Node Address:  http://$CALA_PUBLIC_IP:8080   (an address the panel can reach)
    Pairing Code:  the code above (after five wrong tries Wings prints a new one)
EOF
        ;;
    esac
  else
    printf '  Wings is enrolled and connected to %s.\n' "$CALA_WINGS_PANEL_URL"
    case "$CALA_WINGS_CERT" in
      caddy) printf '  Node URL: https://%s\n' "$CALA_WINGS_DOMAIN" ;;
      letsencrypt | custom | selfsigned) printf '  Node URL: https://%s:8080\n' "$host" ;;
    esac
  fi

  cat <<EOF

  Files:   $CALA_WINGS_DIR (compose.yml, config/config.yml), game data in /var/lib/calagopus-wings
  Logs:    cd $CALA_WINGS_DIR && sudo docker compose logs --tail 80 wings
  Update:  $CALA_ONE_LINER   (choose Update)

  Next steps:
EOF
  case "$CALA_WINGS_CERT" in
    caddy)
      cat <<EOF
    - Open 80, 443 (Caddy), 2022 (SFTP) and your game ports in the provider's firewall (8080 stays local).
    - Caddy manages and renews the HTTPS certificate for $CALA_WINGS_DOMAIN automatically ($CALA_CADDYFILE).
EOF
      ;;
    letsencrypt)
      cat <<EOF
    - Open 80 (Let's Encrypt renewals), 8080 (Wings HTTPS API), 2022 (SFTP) and your game ports in the provider's firewall.
    - Certbot renews automatically and $CALA_WINGS_CERTBOT_HOOK copies renewed files into $CALA_WINGS_CERT_DIR.
      Wings reloads them daily (or run: cd $CALA_WINGS_DIR && sudo docker compose restart wings).
EOF
      ;;
    custom)
      cat <<EOF
    - Open 8080 (Wings HTTPS API), 2022 (SFTP) and your game ports in the provider's firewall.
    - Certificate files were copied to $CALA_WINGS_CERT_DIR/{fullchain,privkey}.pem. Replace them when you renew
      (Wings reloads them daily, or run: cd $CALA_WINGS_DIR && sudo docker compose restart wings).
EOF
      ;;
    selfsigned)
      cat <<EOF
    - Open 8080 (Wings HTTPS API), 2022 (SFTP) and your game ports in the provider's firewall.
    - Self-signed certificate written to $CALA_WINGS_CERT_DIR/{fullchain,privkey}.pem (valid 365 days).
      Browsers and the Panel will not trust it until you trust fullchain.pem or replace it with a CA-signed certificate.
EOF
      ;;
    *)
      cat <<EOF
    - Open 8080 (Wings API) and 2022 (SFTP) and your game ports in the provider's firewall.
    - If the panel uses HTTPS, browsers need HTTPS to Wings too: give Wings a certificate
      (https://calagopus.com/docs/wings/next-steps/ssl) or use Wings Proxy Mode.
EOF
      ;;
  esac
  cat <<EOF
    - Add allocations: https://calagopus.com/docs/wings/next-steps/setting-up-allocations

  Log of this run: $CALA_LOG_FILE
EOF
}

cala_install_wings() {
  cala_wings_questions
  cala_wings_summary

  cala_check_requirements "$CALA_WINGS_DIR" no
  cala_check_ports_free 8080 2022
  case "$CALA_WINGS_CERT" in
    letsencrypt) cala_check_ports_free 80 ;;
    caddy)
      if ! command -v caddy >/dev/null 2>&1; then
        cala_check_ports_free 80 443
      fi
      ;;
  esac
  cala_confirm_start

  if cala_truthy "${CALA_DRY_RUN:-no}"; then
    cala_ok "Dry run: stopping before Docker. Nothing was installed besides the prerequisites."
    return 0
  fi

  cala_step "Docker"
  cala_install_docker

  cala_step "Setting up $CALA_WINGS_DIR"
  local compose="$CALA_WINGS_DIR/compose.yml"
  mkdir -p "$CALA_WINGS_DIR/config" "$CALA_WINGS_DIR/logs" "$CALA_WINGS_CERT_DIR" /var/lib/calagopus-wings
  cala_run "Downloading Wings' compose.local.yml" curl -fsSL --retry 3 "$CALA_WINGS_COMPOSE_URL" -o "$compose"
  chmod 600 "$compose"
  cala_compose_set_timezone "$compose" "$CALA_TIMEZONE" || cala_fail "could not set the time zone in compose.yml"
  if [[ -n "$CALA_WINGS_PANEL_URL" ]]; then
    cala_wings_compose_set_enroll "$compose" "$CALA_WINGS_PANEL_URL" "$CALA_WINGS_ENROLL_CODE" ||
      cala_fail "could not add the enrollment variables to compose.yml (did upstream change the file?)"
  fi

  case "$CALA_WINGS_CERT" in
    letsencrypt)
      cala_step "TLS certificate (Let's Encrypt)"
      cala_install_certbot
      cala_certbot_issue "$CALA_WINGS_DOMAIN" "$CALA_WINGS_CERT_EMAIL"
      cala_wings_install_certbot_hook "$CALA_WINGS_DOMAIN"
      cala_wings_compose_set_ssl "$compose" "$CALA_WINGS_CERT_DIR/fullchain.pem" "$CALA_WINGS_CERT_DIR/privkey.pem" ||
        cala_fail "could not configure SSL in compose.yml"
      ;;
    custom)
      cala_step "TLS certificate (existing files)"
      cala_wings_install_cert_files "$CALA_WINGS_CERT_FILE" "$CALA_WINGS_KEY_FILE"
      cala_wings_compose_set_ssl "$compose" "$CALA_WINGS_CERT_DIR/fullchain.pem" "$CALA_WINGS_CERT_DIR/privkey.pem" ||
        cala_fail "could not configure SSL in compose.yml"
      cala_ok "Certificate installed in $CALA_WINGS_CERT_DIR"
      ;;
    selfsigned)
      cala_step "TLS certificate (self-signed)"
      cala_wings_generate_selfsigned_cert "$CALA_WINGS_DOMAIN" "$CALA_PUBLIC_IP" ||
        cala_fail "could not generate a self-signed certificate"
      cala_wings_compose_set_ssl "$compose" "$CALA_WINGS_CERT_DIR/fullchain.pem" "$CALA_WINGS_CERT_DIR/privkey.pem" ||
        cala_fail "could not configure SSL in compose.yml"
      cala_ok "Self-signed certificate generated in $CALA_WINGS_CERT_DIR (valid 365 days)"
      ;;
    caddy)
      cala_wings_compose_bind_loopback "$compose" ||
        cala_fail "could not bind port 8080 to 127.0.0.1 in compose.yml"
      ;;
  esac

  cala_write_state "$CALA_WINGS_DIR" MODE=wings "WINGS_CERT=$CALA_WINGS_CERT" \
    "WINGS_DOMAIN=${CALA_WINGS_DOMAIN:-}" "INSTALLER_VERSION=$CALA_INSTALLER_VERSION" \
    "INSTALLED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)"

  local wait_mode=http
  case "$CALA_WINGS_CERT" in
    letsencrypt | custom | selfsigned) wait_mode=either ;;
  esac

  cala_step "Starting Wings"
  cala_run "Pulling the Wings image" cala_compose "$CALA_WINGS_DIR" pull
  cala_run "Starting Wings" cala_compose "$CALA_WINGS_DIR" up -d
  cala_wait_wings_http 127.0.0.1:8080 180 "$wait_mode" || {
    cala_compose_logs_to_log "$CALA_WINGS_DIR"
    cala_fail "Wings did not answer on port 8080"
  }
  cala_ok "Wings answers on port 8080"

  local paired=no
  if [[ -n "$CALA_WINGS_PANEL_URL" ]]; then
    local waited=0
    while ((waited < 90)) && [[ ! -s "$CALA_WINGS_DIR/config/config.yml" ]]; do
      sleep 3
      waited=$((waited + 3))
    done
    if [[ -s "$CALA_WINGS_DIR/config/config.yml" ]]; then
      paired=yes
      cala_wings_compose_remove_enroll "$compose"
      if [[ "$CALA_WINGS_CERT" != caddy ]]; then
        cala_run "Removing the used enrollment code from compose.yml" cala_compose "$CALA_WINGS_DIR" up -d
      fi
      cala_ok "Enrolled with $CALA_WINGS_PANEL_URL"
    else
      cala_compose_logs_to_log "$CALA_WINGS_DIR"
      cala_warn "Enrollment did not finish (expired or used code, or the panel is unreachable). Wings now waits for pairing."
      cala_wings_compose_remove_enroll "$compose"
    fi
  fi

  if [[ "$CALA_WINGS_CERT" == caddy ]]; then
    cala_step "Configuring Caddy for $CALA_WINGS_DOMAIN"
    local container gateway
    container="$(cala_compose "$CALA_WINGS_DIR" ps -q wings)"
    gateway="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.Gateway}} {{end}}' "$container" | awk '{ print $1 }')"
    cala_valid_ipv4 "$gateway" || cala_fail "could not read the Docker network gateway of the wings container"
    cala_wings_compose_set_trusted_proxies "$compose" "$gateway" ||
      cala_fail "could not set CALAGOPUS_API_TRUSTED_PROXIES in compose.yml"
    cala_run "Restarting Wings to trust Caddy ($gateway)" cala_compose "$CALA_WINGS_DIR" up -d
    cala_wait_http http://127.0.0.1:8080 180 || {
      cala_compose_logs_to_log "$CALA_WINGS_DIR"
      cala_fail "Wings did not come back after setting CALAGOPUS_API_TRUSTED_PROXIES"
    }
    cala_install_caddy
    cala_configure_caddy "$CALA_WINGS_DOMAIN" wings
    if cala_wait_http "https://$CALA_WINGS_DOMAIN" 90; then
      cala_ok "https://$CALA_WINGS_DOMAIN answers"
    else
      cala_warn "https://$CALA_WINGS_DOMAIN does not answer yet. Check DNS and ports 80/443, and: journalctl -u caddy --no-pager -n 80"
    fi
  elif [[ "$paired" == yes && "$wait_mode" == either ]]; then
    if cala_wait_wings_http 127.0.0.1:8080 60 https; then
      cala_ok "Wings answers over HTTPS on port 8080"
    else
      cala_compose_logs_to_log "$CALA_WINGS_DIR"
      cala_fail "Wings did not answer over HTTPS on port 8080 after enrollment"
    fi
  fi

  if [[ "$CALA_FIREWALL" == yes ]]; then
    cala_step "Firewall"
    cala_configure_firewall "$(cala_firewall_tcp_ports wings "" "$CALA_SSH_PORT" "$CALA_WINGS_CERT")" "${CALA_GAME_PORTS:-}"
  fi

  local code_lines=""
  if [[ "$paired" == no ]]; then
    for _ in $(seq 1 20); do
      code_lines="$(cala_compose "$CALA_WINGS_DIR" logs --no-color wings 2>/dev/null | grep -i 'pair' | tail -n 3 || true)"
      [[ -n "$code_lines" ]] && break
      sleep 3
    done
  fi
  cala_wings_final_summary "$paired" "$code_lines"
}
