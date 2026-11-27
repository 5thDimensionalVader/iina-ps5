#!/bin/zsh
# One-time setup for the PS5 receiver. It is safe to run again. Run it while the receiver is stopped.
# Installs mediamtx and dnsmasq with Homebrew, installs the DNS service (a LaunchDaemon that
# starts dnsmasq on port 53), and opens the macOS firewall for both programs.
# Usage: setup.sh --run-dir DIR
# Lines that start with PS5_ are read by the plugin.
set -eu

# IINA starts this script without its own PATH, so zsh falls back to a short default that
# lacks Homebrew and the system sbin folders (route, ipconfig). Set every folder we need.
export PATH="/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/local/sbin:/usr/bin:/bin:/usr/sbin:/sbin:${PATH:-}"
export HOMEBREW_NO_ENV_HINTS=1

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
request_file=$run_dir/dns-request
user=$(id -un)
user_id=$(id -u)
[[ $user =~ '^[A-Za-z0-9._-]+$' ]] || fail "The user name is not valid for the DNS service."

brew=
for candidate in /opt/homebrew/bin/brew /usr/local/bin/brew; do
  if [[ -x $candidate ]]; then
    brew=$candidate
    break
  fi
done
[[ -n $brew ]] || fail "Homebrew is not installed. Install it from https://brew.sh and run PS5 setup again."

prefix=$("$brew" --prefix)

for formula in mediamtx dnsmasq; do
  if ! "$brew" list --formula "$formula" >/dev/null 2>&1; then
    print -r -- "PS5_SETUP installing $formula"
    "$brew" install "$formula" >&2 || fail "Homebrew could not install $formula."
  fi
done

# Resolve the links, so the copy gets the real file.
mediamtx_bin=${prefix}/bin/mediamtx
dnsmasq_bin=${prefix}/sbin/dnsmasq
[[ -x $mediamtx_bin ]] || fail "mediamtx is missing after the install."
[[ -x $dnsmasq_bin ]] || fail "dnsmasq is missing after the install."
mediamtx_bin=${mediamtx_bin:A}
dnsmasq_bin=${dnsmasq_bin:A}

# The DNS service lives in a folder that only root can change. launchd runs the wrapper there as
# root. The wrapper reads the request file of the plugin, checks it, and starts the dnsmasq copy.
dns_label=com.ps5.iina-plugin.dns
dns_dir="/Library/Application Support/com.ps5.iina-plugin"
dns_plist=/Library/LaunchDaemons/$dns_label.plist
dns_wrapper=$dns_dir/bin/ps5-dns
dnsmasq_copy=$dns_dir/bin/dnsmasq
is_safe_path "$request_file" || fail "The request file path is not valid."

tmp=$(mktemp -d) || fail "Setup could not make a temporary folder."
trap 'rm -rf "$tmp"' EXIT

# The wrapper starts with the values of this setup. The rest is fixed text.
{
  print -r -- '#!/bin/zsh -f'
  print -r -- "user=${(q)user}"
  print -r -- "user_id=${(q)user_id}"
  print -r -- "request=${(q)request_file}"
  print -r -- "dir=${(q)dns_dir}"
  cat <<'WRAPPER'
# Start dnsmasq for the PS5 receiver. launchd runs this as root while the request file exists.
# The request file is not trusted, so check every value before dnsmasq gets it.
set -eu
zmodload zsh/stat

fail() {
  print -ru2 -- "ps5-dns: $1"
  exit 1
}

is_ipv4() {
  [[ $1 =~ '^([0-9]{1,3}\.){3}[0-9]{1,3}$' ]]
}

[[ -f $request && ! -L $request ]] || fail "The request file is missing or is not a regular file."
typeset -a owner size
zstat -A owner +uid -- "$request" && zstat -A size +size -- "$request" ||
  fail "The request file cannot be read."
(( owner[1] == user_id )) || fail "The request file has the wrong owner."
(( size[1] <= 4096 )) || fail "The request file is too large."

ip=
hosts=
upstream=
while IFS= read -r line || [[ -n $line ]]; do
  case $line in
    ip=*) ip=${line#ip=} ;;
    hosts=*) hosts=${line#hosts=} ;;
    upstream=*) upstream=${line#upstream=} ;;
    '') ;;
    *) fail "The request file has an unknown line." ;;
  esac
done <"$request"

is_ipv4 "$ip" || fail "The IP address is not valid."
host_list=(${(s:,:)hosts})
(( ${#host_list} > 0 )) || fail "The host list is empty."
for host in $host_list; do
  [[ $host =~ '^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*$' ]] ||
    fail "A host name is not valid."
done

args=(
  "$dir/bin/dnsmasq"
  --keep-in-foreground
  --user="$user"
  --conf-file=/dev/null
  --no-hosts
  --no-resolv
  --listen-address="$ip"
  --bind-interfaces
  --pid-file="$dir/run/dnsmasq.pid"
  --log-queries
  --log-facility="$dir/run/dnsmasq.log"
  --address="/${(j:/:)host_list}/$ip"
)
for server in ${(s:,:)upstream}; do
  is_ipv4 "$server" || fail "An upstream DNS server is not valid."
  args+=(--server="$server")
done
exec "${args[@]}"
WRAPPER
} >"$tmp/ps5-dns"

# Make text safe inside an XML value.
xml_escape() {
  local text=$1
  text=${text//&/&amp;}
  text=${text//</&lt;}
  text=${text//>/&gt;}
  print -r -- "$text"
}

# KeepAlive with PathState starts the job when the request file exists. It does not start the
# job again when the file is gone.
cat >"$tmp/$dns_label.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$dns_label</string>
  <key>ProgramArguments</key>
  <array>
    <string>/bin/zsh</string>
    <string>-f</string>
    <string>$(xml_escape "$dns_wrapper")</string>
  </array>
  <key>KeepAlive</key>
  <dict>
    <key>PathState</key>
    <dict>
      <key>$(xml_escape "$request_file")</key>
      <true/>
    </dict>
  </dict>
  <key>ThrottleInterval</key>
  <integer>2</integer>
  <key>StandardErrorPath</key>
  <string>$(xml_escape "$dns_dir")/run/launchd.log</string>
  <key>StandardOutPath</key>
  <string>$(xml_escape "$dns_dir")/run/launchd.log</string>
</dict>
</plist>
PLIST
plutil -lint "$tmp/$dns_label.plist" >/dev/null || fail "Setup could not make the DNS service file."

sha256() {
  shasum -a 256 <"$1" | awk '{print $1}'
}

# Shell text for the admin step. It stops the step when an installed file differs from the file
# that this script made, because the temporary folder belongs to this user.
verify_installed() {
  local dest=$1 line
  line="$2  $dest"
  print -r -- "printf '%s\n' ${(q)line} | shasum -a 256 -c - >/dev/null || { rm -f ${(q)dest}; exit 1; }"
}

# Everything that needs root runs in one step, so macOS asks for the password one time.
admin=(
  "set -e"
  # Unload an older copy of the service. Wait a moment, so the new one can load.
  "launchctl bootout system/$dns_label 2>/dev/null || true"
  "sleep 1"
  "install -d -o root -g wheel -m 755 ${(q)dns_dir} ${(q)dns_dir}/bin ${(q)dns_dir}/run"
  # ditto keeps the code signature of dnsmasq.
  "ditto ${(q)dnsmasq_bin} ${(q)dnsmasq_copy}"
  "chown root:wheel ${(q)dnsmasq_copy}"
  "chmod 755 ${(q)dnsmasq_copy}"
  "install -o root -g wheel -m 755 ${(q)tmp}/ps5-dns ${(q)dns_wrapper}"
  "$(verify_installed "$dns_wrapper" "$(sha256 "$tmp/ps5-dns")")"
  "install -o root -g wheel -m 644 ${(q)tmp}/$dns_label.plist ${(q)dns_plist}"
  "$(verify_installed "$dns_plist" "$(sha256 "$tmp/$dns_label.plist")")"
  "launchctl bootstrap system ${(q)dns_plist}"
)

firewall=/usr/libexec/ApplicationFirewall/socketfilterfw
if "$firewall" --getglobalstate 2>/dev/null | grep -q "disabled"; then
  print -r -- "PS5_SETUP firewall off"
else
  print -r -- "PS5_SETUP firewall rules"
  for binary in "$mediamtx_bin" "$dnsmasq_copy"; do
    admin+=("${(q)firewall} --add ${(q)binary}" "${(q)firewall} --unblockapp ${(q)binary}")
  done
fi

print -r -- "PS5_SETUP service"
run_as_admin "${(j:; :)admin}" || fail "The DNS service and the firewall rules were not installed. Allow the administrator prompt and run PS5 setup again."

iface=$(route -n get default 2>/dev/null | awk '/interface:/ {print $2}') || iface=
ip=
if [[ -n $iface ]]; then
  ip=$(ipconfig getifaddr "$iface" 2>/dev/null) || ip=
fi
if [[ -z $ip ]]; then
  print -r -- "PS5_WARN This Mac has no address on your network. Connect to Wi-Fi or Ethernet and turn off your VPN."
fi

print -r -- "PS5_SETUP ip=$ip"
cat <<MESSAGE
On the PS5, set Primary DNS to ${ip:-the IP address of this Mac} and Secondary DNS to 1.1.1.1.
After a "brew upgrade" of mediamtx, run PS5 setup again to renew its firewall rule.
dnsmasq runs from a copy. Run PS5 setup again after a "brew upgrade" of dnsmasq to use the new version.
MESSAGE
print -r -- "PS5_SETUP ok"
