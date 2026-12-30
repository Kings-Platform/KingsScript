#!/bin/bash
# `kings wifi status|on|off|join|run`: the Mac's Wi-Fi from the command line. `run` turns it on,
# runs a command on the wanted network and puts the Wi-Fi back as it was.

. "$KINGS_CORE/print.sh"
. "$KINGS_CORE/secrets.sh"

WAIT="${KINGS_WIFI_WAIT:-30}"

usage() {
  print_error "Usage: kings wifi status|on|off|join <ssid>|run <ssid> --host <ip> -- <command...>"
  exit 1
}

# The interface name of the Wi-Fi port (en0 on most Macs).
find_device() {
  DEVICE="$(networksetup -listallhardwareports | awk '/Hardware Port: Wi-Fi/ { getline; print $2 }')"
  [ -n "$DEVICE" ] || { print_error "No Wi-Fi port found"; exit 1; }
}

is_on() {
  networksetup -getairportpower "$DEVICE" | grep -q 'On$'
}

set_power() {
  networksetup -setairportpower "$DEVICE" "$1"
}

address() {
  ipconfig getifaddr "$DEVICE" 2> /dev/null
}

# Retries the given check once a second until it passes or the wait is over.
wait_until() {
  local seconds=0
  until "$@"; do
    seconds=$((seconds + 1))
    [ "$seconds" -ge "$WAIT" ] && return 1
    sleep 1
  done
}

# Reached through the Wi-Fi itself, so a cable on another network doesn't count.
reaches() {
  ping -b "$DEVICE" -c 1 -t 1 "$1" > /dev/null 2>&1
}

# Password from the Keychain (WIFI_<SSID>_PASSWORD) when set; macOS may know it already.
join_network() {
  local name password output
  name="WIFI_$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]' | tr -c 'A-Z0-9' '_')_PASSWORD"
  if password="$(secret_get "$name")"; then
    output="$(networksetup -setairportnetwork "$DEVICE" "$1" "$password" 2>&1)"
  else
    output="$(networksetup -setairportnetwork "$DEVICE" "$1" 2>&1)"
  fi
  # networksetup exits 0 even when it fails, and says why on stdout.
  [ -z "$output" ] || { print_error "Could not join $1: $output (password: kings secret set $name)"; return 1; }
}

print_status() {
  if is_on; then
    printf 'power\ton\naddress\t%s\n' "$(address)"
  else
    printf 'power\toff\n'
  fi
}

# Wi-Fi on, the wanted host reachable (joining the network only if it isn't), command, restore.
run_on_network() {
  local ssid="$1" host="" status
  shift
  [ "$1" = "--host" ] && [ -n "$2" ] || usage
  host="$2"
  shift 2
  [ "$1" = "--" ] && [ $# -gt 1 ] || usage
  shift

  if ! is_on; then
    # Restored on any exit, including a failure or an interrupted run.
    trap 'set_power off; print_info "Wi-Fi turned off again"' EXIT
    trap 'exit 1' INT TERM
    set_power on
    print_info "Wi-Fi turned on"
  fi
  # Gives macOS time to reconnect on its own before choosing a network for it.
  if ! WAIT=15 wait_until reaches "$host"; then
    join_network "$ssid" || exit 1
    wait_until reaches "$host" || { print_error "$host not reachable on $ssid"; exit 1; }
  fi

  "$@"
  status=$?
  exit "$status"
}

action="$1"
[ $# -gt 0 ] && shift
find_device

case "$action" in
  status) print_status ;;
  on) set_power on && print_success "Wi-Fi on" ;;
  off) set_power off && print_success "Wi-Fi off" ;;
  join) [ -n "$1" ] || usage; join_network "$1" && print_success "Joined $1" ;;
  run) [ -n "$1" ] || usage; run_on_network "$@" ;;
  *) usage ;;
esac
