#!/bin/zsh
# Remove the PS5 DNS service that PS5 setup installed. It is safe to run again.
# It stops dnsmasq, unloads the LaunchDaemon, removes the firewall rule of the dnsmasq copy,
# and deletes the service files. The Homebrew packages and the mediamtx firewall rule stay.
# Usage: remove-dns.sh --run-dir DIR
# Lines that start with PS5_ are read by the plugin.
set -eu

export PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:${PATH:-}"

fail() {
  print -r -- "PS5_ERROR $1"
  exit 1
}

# Run a shell command with administrator permission. There is no terminal, so ask through macOS.
run_as_admin() {
  local command=$1
  command=${command//\\/\\\\}
  command=${command//\"/\\\"}
  osascript -e "do shell script \"$command\" with administrator privileges" >/dev/null 2>&1
}

# A path is valid when it is absolute, has no control character, and has no .. segment.
is_safe_path() {
  [[ $1 == /* && $1 != *[[:cntrl:]]* && /$1/ != */../* ]]
}

run_dir=
while (( $# > 0 )); do
  (( $# >= 2 )) || fail "Missing a value for $1."
  case $1 in
    --run-dir) run_dir=$2 ;;
    *) fail "Unknown argument $1." ;;
  esac
  shift 2
done

[[ -n $run_dir ]] || fail "The run directory is missing."
is_safe_path "$run_dir" || fail "The run directory is not valid."

dns_label=com.ps5.iina-plugin.dns
dns_dir="/Library/Application Support/com.ps5.iina-plugin"
dns_plist=/Library/LaunchDaemons/$dns_label.plist
dnsmasq_copy=$dns_dir/bin/dnsmasq
firewall=/usr/libexec/ApplicationFirewall/socketfilterfw

# Remove the request file first, so launchd does not start dnsmasq again.
rm -f "$run_dir/dns-request"

# dnsmasq runs as this user after it drops root. macOS can ignore TERM for it, so send KILL.
needle="--pid-file=$dns_dir/run/dnsmasq.pid"
for pid in ${(f)"$(pgrep -u "$(id -u)" -x dnsmasq 2>/dev/null || true)"}; do
  [[ -n $pid ]] || continue
  if [[ $(ps -p "$pid" -o command= 2>/dev/null) == *"$needle"* ]]; then
    kill -KILL "$pid" 2>/dev/null || true
  fi
done

print -r -- "PS5_SETUP service"
# The paths are fixed. The first two commands may fail when the service is already gone.
admin=(
  "launchctl bootout system/$dns_label 2>/dev/null || true"
  "${(q)firewall} --remove ${(q)dnsmasq_copy} >/dev/null 2>&1 || true"
  "rm -rf ${(q)dns_dir}"
  "rm -f ${(q)dns_plist}"
)
run_as_admin "${(j:; :)admin}" || fail "The DNS service was not removed. Allow the administrator prompt and run Remove PS5 DNS Service again."

print -r -- "PS5_SETUP ok"
