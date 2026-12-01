# shellcheck shell=bash
# Uninstall: stop and remove containers or native services/packages; optionally delete all data after a second, typed confirmation.

# Prints the paths that hold data for an install: cala_data_paths KIND DIR [METHOD=docker]
cala_data_paths() {
  local kind="$1" dir="$2" method="${3:-docker}"
  printf '%s\n' "$dir"
  case "$kind" in
    aio) printf '%s\n' /etc/calagopus-wings /var/lib/calagopus-wings /var/log/calagopus-wings ;;
    wings)
      printf '%s\n' /var/lib/calagopus-wings
      if [[ "$method" == package ]]; then
        printf '%s\n' /var/log/calagopus-wings
      fi
      ;;
  esac
}

cala_uninstall_one_package() {
  local kind="$1" dir="$2" remove_data="$3" domain pkg service unit
  cala_step "Uninstalling $kind (package) in $dir"
  domain="$(cala_state_value "$dir" DOMAIN)"
  pkg="$(cala_state_value "$dir" PACKAGE)"
  [[ -n "$pkg" ]] || pkg="$(cala_panel_package_name "$kind")"

  if [[ "$kind" == wings ]]; then
    service="$CALA_WINGS_SERVICE"
  else
    service="$CALA_PANEL_SERVICE"
  fi
  unit="$CALA_SYSTEMD_DIR/$service.service"

  if systemctl list-unit-files "$service.service" >/dev/null 2>&1 || [[ -f "$unit" ]]; then
    cala_run "Stopping and disabling $service" bash -c "systemctl disable --now '$service.service' || true"
  fi
  if [[ -f "$unit" ]]; then
    rm -f "$unit"
    cala_run "Reloading systemd" systemctl daemon-reload
    cala_ok "Removed $unit"
  fi
  cala_pkg_remove "$pkg"
  if [[ "$kind" == wings && -L /usr/local/bin/wings && "$(readlink /usr/local/bin/wings)" == /usr/local/bin/calagopus-wings ]]; then
    rm -f /usr/local/bin/wings
    cala_ok "Removed /usr/local/bin/wings symlink"
  fi
  if [[ -n "$domain" ]]; then
    cala_remove_caddy_site
  fi
  if [[ "$remove_data" == yes ]]; then
    if [[ "$kind" != wings ]]; then
      cala_drop_panel_database "$dir"
    fi
    local path
    while IFS= read -r path; do
      [[ -n "$path" && "$path" != / && -e "$path" ]] || continue
      rm -rf --one-file-system "$path"
      cala_ok "Deleted $path"
    done < <(cala_data_paths "$kind" "$dir" package)
    cala_unregister "$dir"
  else
    if [[ "$kind" == wings ]]; then
      cala_ok "Service and package removed. Data kept in $dir and /var/lib/calagopus-wings"
    else
      cala_ok "Service and package removed. Data kept in $dir and PostgreSQL database 'panel'$([[ "$kind" == aio ]] && printf ' (and /var/lib/calagopus-wings)')"
    fi
  fi
  if [[ "$kind" != panel ]]; then
    cala_info "Game server containers that Wings created are not removed; list them with: docker ps -a"
  fi
}

cala_uninstall_one() {
  local kind="$1" dir="$2" remove_data="$3" domain method
  method="$(cala_install_method "$dir")"
  if [[ "$method" == package ]]; then
    cala_uninstall_one_package "$kind" "$dir" "$remove_data"
    return 0
  fi
  cala_step "Uninstalling $kind in $dir"
  domain="$(cala_state_value "$dir" DOMAIN)"
  if [[ "$remove_data" == yes ]]; then
    cala_run "Stopping and removing the containers and their images" cala_compose "$dir" down --remove-orphans --rmi all
  else
    cala_run "Stopping and removing the containers" cala_compose "$dir" down --remove-orphans
  fi
  if [[ -n "$domain" ]]; then
    cala_remove_caddy_site
  fi
  if [[ "$remove_data" == yes ]]; then
    local path
    while IFS= read -r path; do
      [[ -n "$path" && "$path" != / && -e "$path" ]] || continue
      rm -rf --one-file-system "$path"
      cala_ok "Deleted $path"
    done < <(cala_data_paths "$kind" "$dir" docker)
    cala_unregister "$dir"
  else
    cala_ok "Containers removed. Data kept in $dir$([[ "$kind" != panel ]] && printf ' and /var/lib/calagopus-wings')"
    cala_info "To start it again: cd $dir && sudo docker compose up -d"
  fi
  if [[ "$kind" != panel ]]; then
    cala_info "Game server containers that Wings created are not removed; list them with: docker ps -a"
  fi
}

cala_uninstall() {
  cala_step "Uninstall"
  cala_pick_installs uninstall
  local target kind dir method has_pkg=no

  for target in "${CALA_TARGETS[@]}"; do
    [[ "$(cala_install_method "${target#* }")" == package ]] && has_pkg=yes
  done

  cala_warn "This stops and removes Calagopus for: ${CALA_TARGETS[*]}"
  cala_ask_yes_no CALA_UNINSTALL_CONFIRM "Uninstall?" n
  [[ "$CALA_UNINSTALL_CONFIRM" == yes ]] || cala_die "cancelled, nothing was changed (without prompts, set CALA_UNINSTALL_CONFIRM=yes)"

  cala_info "Data: the database, panel files, configuration with the encryption key, Wings' configuration and"
  cala_info "every game server's files. Without it, a reinstall starts from scratch."
  cala_ask_yes_no CALA_REMOVE_DATA "Also DELETE all data? This cannot be undone." n
  if [[ "$CALA_REMOVE_DATA" == yes ]]; then
    cala_warn "These paths will be deleted permanently:"
    for target in "${CALA_TARGETS[@]}"; do
      kind="${target%% *}"
      dir="${target#* }"
      method="$(cala_install_method "$dir")"
      cala_data_paths "$kind" "$dir" "$method" | sed 's/^/      /' >&2
      if [[ "$method" == package && "$kind" != wings ]]; then
        printf '      PostgreSQL database '\''panel'\'' and role '\''calagopus'\''\n' >&2
      fi
    done
    cala_ask CALA_REMOVE_DATA_CONFIRM "Type DELETE to confirm" "" cala_is_delete "the word DELETE"
  fi

  if cala_truthy "${CALA_DRY_RUN:-no}"; then
    cala_ok "Dry run: would uninstall ${CALA_TARGETS[*]} (delete data: $CALA_REMOVE_DATA)"
    return 0
  fi
  for target in "${CALA_TARGETS[@]}"; do
    cala_uninstall_one "${target%% *}" "${target#* }" "$CALA_REMOVE_DATA"
  done
  cala_step "Done"
  if [[ "$has_pkg" == yes ]]; then
    cala_info "PostgreSQL, Valkey/Redis, Docker, Caddy's package and firewall rules were left in place."
  else
    cala_info "Docker, Caddy's package and firewall rules were left in place."
  fi
}

cala_is_delete() {
  [[ "$1" == DELETE ]]
}
