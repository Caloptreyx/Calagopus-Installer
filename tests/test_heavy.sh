# shellcheck shell=bash
# shellcheck disable=SC2030,SC2031 # values are set inside $(...) on purpose
# The standard/heavy image choice: CALA_HEAVY, its conflict with CALA_EXTENSIONS, the switch after picks, and
# what the summaries say.

# heavy_choice [VAR=value...]: runs cala_heavy_questions non-interactively; prints CALA_HEAVY and the compose
# file an All-in-One install would download, or the error and "exit N".
heavy_choice() {
  local status=0
  (
    unset CALA_HEAVY CALA_EXTENSIONS
    CALA_INTERACTIVE=0
    local assignment
    for assignment in "$@"; do
      printf -v "${assignment%%=*}" '%s' "${assignment#*=}"
    done
    cala_heavy_questions >/dev/null 2>"$WORK/heavy.err"
    printf '%s %s' "$CALA_HEAVY" "$(cala_panel_compose_name aio "$CALA_HEAVY")"
  ) || status=$?
  if ((status != 0)); then
    printf '%s exit %s' "$(cat "$WORK/heavy.err")" "$status"
  fi
}

test_heavy_default_is_standard() {
  assert_eq "$(heavy_choice)" "no compose.aio.yml"
  assert_eq "$(heavy_choice CALA_EXTENSIONS=none)" "no compose.aio.yml"
  assert_eq "$(heavy_choice CALA_EXTENSIONS=)" "no compose.aio.yml"
}

test_heavy_explicit_values() {
  assert_eq "$(heavy_choice CALA_HEAVY=yes)" "yes compose.heavy.aio.yml"
  assert_eq "$(heavy_choice CALA_HEAVY=Y)" "yes compose.heavy.aio.yml"
  assert_eq "$(heavy_choice CALA_HEAVY=no)" "no compose.aio.yml"
  assert_eq "$(heavy_choice CALA_HEAVY=yes CALA_EXTENSIONS=none)" "yes compose.heavy.aio.yml"
  local out
  out="$(heavy_choice CALA_HEAVY=maybe)"
  assert_contains "$out" "CALA_HEAVY: 'maybe' is not yes or no"
  assert_contains "$out" "exit 1"
}

test_heavy_implied_by_extensions() {
  assert_eq "$(heavy_choice CALA_EXTENSIONS=updater)" "yes compose.heavy.aio.yml"
  assert_eq "$(heavy_choice CALA_EXTENSIONS=updater CALA_HEAVY=yes)" "yes compose.heavy.aio.yml"
  local out
  out="$(heavy_choice CALA_EXTENSIONS=nosuchthing)"
  assert_contains "$out" "CALA_EXTENSIONS: unknown extension"
  assert_contains "$out" "exit 1"
}

test_heavy_no_conflicts_with_extensions() {
  local out
  out="$(heavy_choice CALA_HEAVY=no CALA_EXTENSIONS=updater)"
  assert_contains "$out" "CALA_HEAVY=no conflicts with CALA_EXTENSIONS=updater"
  assert_contains "$out" "exit 1"
  out="$(heavy_choice CALA_HEAVY=off CALA_EXTENSIONS=all)"
  assert_contains "$out" "conflicts"
  assert_contains "$out" "exit 1"
}

test_heavy_switch_after_picks() {
  local out
  out="$(
    CALA_HEAVY=no
    CALA_EXTENSION_PICKS=(updater)
    cala_heavy_for_picks 2>"$WORK/switch.err"
    printf '%s|%s' "$CALA_HEAVY" "$(cat "$WORK/switch.err")"
  )"
  assert_contains "$out" "yes|"
  assert_contains "$out" "switches from the standard to the heavy image"
  out="$(
    CALA_HEAVY=no
    CALA_EXTENSION_PICKS=()
    cala_heavy_for_picks 2>&1
    printf '|%s' "$CALA_HEAVY"
  )"
  assert_eq "$out" "|no"
}

summary_vars() {
  CALA_PANEL_DIR=/opt/calagopus-panel CALA_APP_URL=http://203.0.113.5:8000 CALA_PUBLIC_IP=203.0.113.5
  CALA_TIMEZONE=UTC CALA_CREATE_ADMIN=yes CALA_ADMIN_USERNAME=admin CALA_ADMIN_EMAIL=a@example.com
  CALA_FIREWALL=no CALA_DOMAIN="" CALA_LOG_FILE=/dev/null
}

test_heavy_summaries() {
  local out
  out="$(
    summary_vars
    CALA_EXTENSION_PICKS=()
    cala_panel_summary aio yes
    cala_panel_final_summary aio yes
  )"
  assert_contains "$out" "All-in-One (panel + Wings), heavy image (extensions)"
  assert_contains "$out" "Extensions:    none yet (add them later with the Extensions action)"
  assert_contains "$out" "(choose Extensions)"
  out="$(
    summary_vars
    CALA_EXTENSION_PICKS=()
    cala_panel_summary panel no
    cala_panel_final_summary panel no
  )"
  assert_contains "$out" "Panel only, standard image"
  assert_contains "$out" "Extensions:    none"
  [[ "$out" != *"choose Extensions"* ]] || fail "a standard install points at the Extensions action"
}
