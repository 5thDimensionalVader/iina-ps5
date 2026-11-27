#!/bin/zsh
# Receive the PS5's RTMP push on this Mac. It runs until it gets a stop signal or IINA quits.
# Usage: start-server.sh --config FILE --run-dir DIR [--ip ADDR] [--dns on|off]
#        [--upstream LIST] [--hosts LIST] [--port N]
#        [--record on|off] [--record-dir DIR] [--raw-dir DIR] [--ffmpeg FILE]
# Lines that start with PS5_ are read by the plugin.
set -eu

zmodload zsh/system

# IINA starts this script without its own PATH, so zsh falls back to a short default that
# lacks Homebrew and the system sbin folders (route, ipconfig). Set every folder we need.
export PATH="/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/local/sbin:/usr/bin:/bin:/usr/sbin:/sbin:${PATH:-}"

fail() {
  print -r -- "PS5_ERROR $1"
  exit 1
}

# Succeeds when the process exists and is not a zombie that waits for its parent.
is_alive() {
  local state
  state=$(ps -p "$1" -o stat= 2>/dev/null) || return 1
  state=${state// /}
  [[ -n $state && $state != Z* ]]
}

# Print the pids of this user's processes with the given name and a needle in the command line.
pids_matching() {
  local name=$1 needle=$2 pid
  for pid in ${(f)"$(pgrep -u "$(id -u)" -x "$name" 2>/dev/null)"}; do
    [[ -n $pid ]] || continue
    if [[ $(ps -p "$pid" -o command= 2>/dev/null) == *"$needle"* ]]; then
      print -r -- "$pid"
    fi
  done
  return 0
}

# Stop processes by pid. The first argument is how long to wait for TERM, in tenths of a
# second. Send TERM first. macOS can ignore TERM for a process that dropped root privileges,
# as dnsmasq does, so send KILL to each process that is still alive after the wait.
stop_pids() {
  local ticks=$1
  shift
  (( $# > 0 )) || return 0
  kill -TERM "$@" 2>/dev/null || true
  local _ pid
  local -a alive
  for _ in {1..$ticks}; do
    alive=()
    for pid in "$@"; do
      if is_alive "$pid"; then alive+=("$pid"); fi
    done
    (( ${#alive} > 0 )) || return 0
    sleep 0.1
  done
  kill -KILL "${alive[@]}" 2>/dev/null || true
  sleep 0.1
  return 0
}

# Stop the dnsmasq of the DNS service. Other dnsmasq processes of this user stay alone, because
# the match uses the pid file path in the command line of the process. Remove the request file
# first, so launchd does not start dnsmasq again. dnsmasq runs as this user after it drops root,
# so this user can stop it. The pid file is in a folder that only root can change, so keep it.
stop_our_dnsmasq() {
  local needle="--pid-file=$dnsmasq_pid_file" file_pid
  local -a pids
  rm -f "$dns_request"
  pids=(${(f)"$(pids_matching dnsmasq "$needle")"})
  if [[ -r $dnsmasq_pid_file ]]; then
    file_pid=$(<"$dnsmasq_pid_file")
    if [[ $file_pid =~ '^[0-9]+$' && $(ps -p "$file_pid" -o command= 2>/dev/null) == *"$needle"* ]]; then
      pids+=("$file_pid")
    fi
  fi
  pids=(${(u)pids})
  stop_pids 10 "${pids[@]}"
}

is_ipv4() {
  [[ $1 =~ '^([0-9]{1,3}\.){3}[0-9]{1,3}$' ]]
}

config=
run_dir=
ip=
dns=on
upstream=1.1.1.1,8.8.8.8
hosts=contribute.live-video.net,global-contribute.live-video.net,live.twitch.tv
port=1935
record=off
record_dir=
raw_dir=
ffmpeg_arg=

while (( $# > 0 )); do
  (( $# >= 2 )) || fail "Missing a value for $1."
  case $1 in
    --config) config=$2 ;;
    --run-dir) run_dir=$2 ;;
    --ip) ip=$2 ;;
    --dns) dns=$2 ;;
    --upstream) upstream=$2 ;;
    --hosts) hosts=$2 ;;
    --port) port=$2 ;;
    --record) record=$2 ;;
    --record-dir) record_dir=$2 ;;
    --raw-dir) raw_dir=$2 ;;
    --ffmpeg) ffmpeg_arg=$2 ;;
    *) fail "Unknown argument $1." ;;
  esac
  shift 2
done

[[ -f $config ]] || fail "The mediamtx config file is missing."
[[ -n $run_dir ]] || fail "The run directory is missing."
[[ $dns == on || $dns == off ]] || fail "The --dns value must be on or off."
[[ $port =~ '^[0-9]{1,5}$' ]] || fail "The port is not valid."
[[ -z $ip ]] || is_ipv4 "$ip" || fail "The Mac IP address is not valid."
for server in ${(s:,:)upstream}; do
  is_ipv4 "$server" || fail "An upstream DNS server is not valid."
done
[[ $record == on || $record == off ]] || fail "The --record value must be on or off."
for host in ${(s:,:)hosts}; do
  [[ $host =~ '^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*$' ]] ||
    fail "A Twitch host name is not valid."
done

# A path is valid when it is absolute, has no control character, and has no .. segment.
is_safe_path() {
  [[ $1 == /* && $1 != *[[:cntrl:]]* && /$1/ != */../* ]]
}

if [[ $record == on ]]; then
  [[ $record_dir == '~/'* ]] && record_dir=$HOME/${record_dir#'~/'}
  is_safe_path "$record_dir" || fail "The recording folder is not valid."
  is_safe_path "$raw_dir" || fail "The raw recording folder is not valid."
  if [[ -n $ffmpeg_arg ]]; then
    is_safe_path "$ffmpeg_arg" || fail "The ffmpeg path is not valid."
  fi
fi

# Setup installs the DNS service. It is a LaunchDaemon that runs dnsmasq on port 53 as root.
# launchd starts it while the request file exists, and the plugin makes or removes that file.
dns_dir="/Library/Application Support/com.ps5.iina-plugin"
dns_plist=/Library/LaunchDaemons/com.ps5.iina-plugin.dns.plist
dns_wrapper=$dns_dir/bin/ps5-dns
dnsmasq=
dnsmasq_pid_file=$dns_dir/run/dnsmasq.pid
dns_request=$run_dir/dns-request

command -v mediamtx >/dev/null || fail "mediamtx is not installed. Run PS5 setup first."
if [[ $dns == on ]]; then
  dnsmasq=$dns_dir/bin/dnsmasq
  [[ -f $dns_plist && -f $dns_wrapper && -x $dnsmasq ]] ||
    fail "The PS5 DNS service is not installed. Run PS5 Setup again."
  (( ${#${(s:,:)hosts}} > 0 )) || fail "No Twitch host name is set."
fi

mkdir -p "$run_dir"
pid_file=$run_dir/server.pid

# Stop a server from an earlier start, so two servers never compete for the ports.
if [[ -f $pid_file ]]; then
  old_pid=$(<"$pid_file")
  if [[ $old_pid =~ '^[0-9]+$' && $old_pid != $$ ]] && kill -0 "$old_pid" 2>/dev/null &&
    [[ $(ps -p "$old_pid" -o command= 2>/dev/null) == *start-server.sh* ]]; then
    kill -TERM "$old_pid" 2>/dev/null || true
    for _ in {1..50}; do
      kill -0 "$old_pid" 2>/dev/null || break
      sleep 0.1
    done
  fi
fi

# Stop leftovers of a crashed server, so an orphan never keeps port 53 or the RTMP port.
stop_pids 50 ${(f)"$(pids_matching mediamtx "$config")"}
stop_our_dnsmasq
print -r -- $$ >"$pid_file"

record_ready=0
raw_real=
ffmpeg=
filter_pid_file=$run_dir/filter.pid
pending=()
startup_pid=

# Find a working ffmpeg: the chosen path first, then the usual Homebrew places.
find_ffmpeg() {
  local candidate
  for candidate in "$ffmpeg_arg" /opt/homebrew/opt/ffmpeg-full/bin/ffmpeg /opt/homebrew/bin/ffmpeg /usr/local/bin/ffmpeg; do
    if [[ -n $candidate && -f $candidate && -x $candidate ]]; then
      print -r -- "$candidate"
      return 0
    fi
  done
  return 1
}

# Save one raw segment as an MP4 file in the recording folder. Several workers can run at
# once, so the first step claims the file with an atomic rename. No message here may hold the
# raw path, because the path contains the stream key.
finalize_segment() {
  setopt local_options no_err_exit
  local raw=$1 resolved claimed failed name day clock out part n rc
  (( record_ready )) || return 0
  [[ -f $raw && ! -L $raw ]] || return 0
  resolved=${raw:A}
  [[ $resolved == "$raw_real"/* ]] || return 0
  [[ $resolved == *.mp4 && $resolved != *.processing.mp4 && $resolved != *.failed.mp4 ]] || return 0

  claimed=${resolved%.mp4}.processing.mp4
  failed=${resolved%.mp4}.failed.mp4
  mv -n "$resolved" "$claimed" 2>/dev/null || return 0

  name=${resolved:t}
  if [[ $name =~ '^([0-9]{4}-[0-9]{2}-[0-9]{2})_([0-9]{2}-[0-9]{2}-[0-9]{2})' ]]; then
    day=$match[1]
    clock=$match[2]
  else
    day=$(date '+%Y-%m-%d')
    clock=$(date '+%H-%M-%S')
  fi
  out="$record_dir/PS5 $day $clock.mp4"
  n=2
  while [[ -e $out || -e $out.part ]]; do
    out="$record_dir/PS5 $day $clock ($n).mp4"
    (( n++ ))
  done
  part=$out.part

  "$ffmpeg" -hide_banner -loglevel error -nostdin -y -i "$claimed" -c copy -movflags +faststart -f mp4 "$part" >/dev/null 2>&1
  rc=$?
  if (( rc == 0 )) && mv "$part" "$out" 2>/dev/null; then
    rm -f "$claimed"
    find "$raw_real" -mindepth 1 -type d -empty -delete 2>/dev/null
    print -r -- "PS5_RECORDED $out"
  else
    mv "$claimed" "$failed" 2>/dev/null
    rm -f "$part"
    print -r -- "$(date '+%Y-%m-%d %H:%M:%S') ffmpeg could not save a recording (status $rc)." >>"$run_dir/recording.log"
    print -r -- "PS5_WARN A PS5 recording could not be saved. The raw file is kept in the plugin data folder."
  fi
  return 0
}

# Fill $pending with the raw segments that no worker has claimed. Call it before mediamtx
# starts, so a segment that mediamtx still writes never joins the list.
collect_pending() {
  pending=()
  local file
  for file in "$raw_real"/**/*.mp4(.N); do
    case $file in
      *.processing.mp4 | *.failed.mp4) ;;
      *) pending+=("$file") ;;
    esac
  done
}

finalize_pending() {
  local file
  for file in "${pending[@]}"; do
    finalize_segment "$file"
  done
}

if [[ $record == on ]]; then
  record_warning="PS5_WARN Recording is on, but the PS5 receiver cannot save recordings now. The raw files are kept and will be saved on the next start after you fix this."
  if ! mkdir -p "$raw_dir" 2>/dev/null || [[ ! -w $raw_dir ]]; then
    print -r -- "$record_warning The raw recording folder is not writable."
  elif ! mkdir -p "$record_dir" 2>/dev/null || [[ ! -d $record_dir || ! -w $record_dir ]]; then
    print -r -- "$record_warning The recording folder is not writable."
  elif ! ffmpeg=$(find_ffmpeg); then
    print -r -- "$record_warning ffmpeg is not installed. Install it with: brew install ffmpeg"
  else
    record_ready=1
    raw_real=${raw_dir:A}
    [[ -e $raw_real/.metadata_never_index ]] || : >"$raw_real/.metadata_never_index"
    # A claimed file from a crashed run goes back to the queue.
    for file in "$raw_real"/**/*.processing.mp4(.N); do
      mv -n "$file" "${file%.processing.mp4}.mp4" 2>/dev/null || true
    done
    collect_pending
  fi
fi

mediamtx_pid=
watchdog_pid=
cleanup() {
  set +e
  trap - EXIT INT TERM HUP
  [[ -z $watchdog_pid ]] || kill "$watchdog_pid" 2>/dev/null
  [[ -z $mediamtx_pid ]] || stop_pids 50 "$mediamtx_pid"
  if (( record_ready )); then
    # Save a broadcast that the stop cut short, and wait for the saves that are still running.
    collect_pending
    finalize_pending
    [[ -z $startup_pid ]] || wait "$startup_pid" 2>/dev/null
    wait_for_filter
  fi
  [[ $dns != on ]] || stop_our_dnsmasq
  [[ ! -f $pid_file || $(<"$pid_file") != $$ ]] || rm -f "$pid_file"
}
# zsh skips the EXIT trap when a signal ends it, so the signals call exit.
trap cleanup EXIT
trap 'exit 143' INT TERM HUP

# mediamtx and its hook commands share one stdout. Keep the PS5_ lines for the plugin.
# Send the rest to a log file, because it can contain the stream key.
filter_mediamtx_output() {
  trap - EXIT INT TERM HUP
  # The key pattern uses the # operator, which needs extendedglob.
  setopt local_options extendedglob
  print -r -- "$sysparams[pid]" >"$filter_pid_file"
  local line
  local quoted_path=$'path \'*\'' quoted_path_redacted=$'path \'[path]\''
  local key_pattern=$'live_[^] /\'",]#'
  while IFS= read -r line; do
    case $line in
      'PS5_SEGMENT_DONE '*) finalize_segment "${line#PS5_SEGMENT_DONE }" & ;;
      PS5_*) print -r -- "$line" ;;
      # The path holds the stream key, and mediamtx names it in several forms. Redact the
      # `[path <name>]` prefix, the quoted `path '<name>'`, and any `live_...` key token.
      *)
        line=${(S)line//\[path *\]/[path]}
        line=${(S)line//${~quoted_path}/$quoted_path_redacted}
        print -r -- "${line//${~key_pattern}/live_[key]}" >>"$run_dir/mediamtx.log"
        ;;
    esac
  done
  wait
}

# Wait until the output filter ends, because it can still save a segment after mediamtx stops.
wait_for_filter() {
  local filter_pid _
  [[ -f $filter_pid_file ]] || return 0
  filter_pid=$(<"$filter_pid_file")
  [[ $filter_pid =~ '^[0-9]+$' ]] || return 0
  for _ in {1..36000}; do
    is_alive "$filter_pid" || break
    sleep 0.1
  done
  rm -f "$filter_pid_file"
}

rm -f "$filter_pid_file"
if (( record_ready && ${#pending} > 0 )); then
  (
    trap - EXIT INT TERM HUP
    finalize_pending
  ) &
  startup_pid=$!
fi

mediamtx "$config" > >(filter_mediamtx_output) 2>&1 &
mediamtx_pid=$!

# Stop when IINA quits, because nobody can stop this script then.
parent_pid=$PPID
main_pid=$$
(
  trap - EXIT INT TERM HUP
  while kill -0 "$parent_pid" 2>/dev/null; do
    sleep 2
  done
  kill -TERM "$main_pid" 2>/dev/null
) &
watchdog_pid=$!

# Wait until mediamtx accepts connections.
listening=0
for _ in {1..100}; do
  kill -0 "$mediamtx_pid" 2>/dev/null ||
    fail "mediamtx stopped at start. Another program can use port $port. Log: $run_dir/mediamtx.log"
  if nc -z 127.0.0.1 "$port" 2>/dev/null; then
    # Another program can own the port. Make sure mediamtx stays up and did not fail to bind.
    sleep 0.5
    kill -0 "$mediamtx_pid" 2>/dev/null ||
      fail "mediamtx stopped at start. Another program can use port $port. Log: $run_dir/mediamtx.log"
    listening=1
    break
  fi
  sleep 0.1
done
(( listening )) || fail "mediamtx did not open port $port."

if [[ -z $ip ]]; then
  iface=$(route -n get default 2>/dev/null | awk '/interface:/ {print $2}') || iface=
  [[ -z $iface ]] || ip=$(ipconfig getifaddr "$iface" 2>/dev/null) || ip=
fi

firewall=/usr/libexec/ApplicationFirewall/socketfilterfw
for binary in "$(command -v mediamtx)" ${dnsmasq:+"$dnsmasq"}; do
  if "$firewall" --getappblocked "${binary:A}" 2>/dev/null | grep -qi "blocked" &&
    ! "$firewall" --getappblocked "${binary:A}" 2>/dev/null | grep -qi "permitted"; then
    print -r -- "PS5_WARN firewall blocks ${binary:A:t}. Run PS5 setup again, for example after a Homebrew upgrade."
  fi
done

# Succeeds when dnsmasq of the DNS service answers on the Mac IP address. There are two tests,
# and one is enough. The first asks lsof if our dnsmasq listens on UDP port 53. lsof may not
# read a process that dropped root, so the second sends a real query for the first Twitch host
# and wants this Mac IP address in the answer. A failed test never stops the script.
dns_is_listening() {
  local pid answer
  for pid in ${(f)"$(pids_matching dnsmasq "--pid-file=$dnsmasq_pid_file")"}; do
    [[ -n $pid ]] || continue
    lsof -nP -a -p "$pid" -iUDP:53 >/dev/null 2>&1 && return 0
  done
  answer=$(/usr/bin/dig +short +time=1 +tries=1 @"$ip" "${${(s:,:)hosts}[1]}" A 2>/dev/null || true)
  [[ $'\n'$answer$'\n' == *$'\n'"$ip"$'\n'* ]]
}

if [[ $dns == on ]]; then
  [[ -n $ip ]] || fail "This Mac has no address on your network. Connect to Wi-Fi or Ethernet and turn off your VPN."
  # The request file starts the DNS service. It is made in one step, so launchd never sees half of it.
  request_tmp=$dns_request.tmp
  {
    print -r -- "ip=$ip"
    print -r -- "hosts=${(j:,:)${(s:,:)hosts}}"
    print -r -- "upstream=${(j:,:)${(s:,:)upstream}}"
  } >"$request_tmp"
  mv -f "$request_tmp" "$dns_request"
  # A query can take 1 s, so count the time and not the rounds. Wait up to 20 s.
  dns_ready=0
  dns_deadline=$(( SECONDS + 20 ))
  while (( SECONDS < dns_deadline )); do
    if dns_is_listening; then
      dns_ready=1
      break
    fi
    sleep 0.1
  done
  if (( ! dns_ready )); then
    rm -f "$dns_request"
    holder=$(lsof -nP -iUDP:53 -iTCP:53 -sTCP:LISTEN 2>/dev/null | awk 'NR > 1 {print $1}' | sort -u | paste -sd, -)
    if [[ -n $holder ]]; then
      fail "The DNS server did not start. $holder already uses port 53."
    fi
    fail "The DNS server did not start. See $dns_dir/run/launchd.log and $dns_dir/run/dnsmasq.log."
  fi
fi

print -r -- "PS5_SERVER listening ip=$ip port=$port"

rc=0
wait "$mediamtx_pid" || rc=$?
fail "mediamtx stopped (status $rc). Log: $run_dir/mediamtx.log"
