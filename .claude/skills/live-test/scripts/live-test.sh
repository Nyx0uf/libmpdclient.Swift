#!/bin/bash
# Run LiveServerTests against throwaway MPD servers, then stop them and delete their files.
# Usage: live-test.sh [--simulator DEVICE] [--lan] [--filter TESTS]
#   --simulator DEVICE  also run the whole test suite in that iOS Simulator (for example "iPhone 17").
#   --lan               also start a password-protected server on the LAN address, advertised over Bonjour,
#                       for the Bonjour and password tests.
#   --filter TESTS      the swift test filter (default: LiveServerTests).
# The servers use a null audio output, a temporary music folder with one silent song, port 6612 (6613 for --lan),
# a 3-second idle timeout and a Unix socket at .build/mpd-test.sock.
set -u
root="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "$0")/../../../.." && pwd)}"
MPD="${MPD:-$HOME/tools/bin/mpd}"
filter=LiveServerTests
simulator=
lan=NO
while [[ $# -gt 0 ]]; do
	case "$1" in
		--simulator) simulator=${2:?--simulator needs a device name}; shift 2 ;;
		--lan) lan=YES; shift ;;
		--filter) filter=${2:?--filter needs a value}; shift 2 ;;
		*) echo "usage: live-test.sh [--simulator DEVICE] [--lan] [--filter TESTS]" >&2; exit 2 ;;
	esac
done
[[ -x "$MPD" ]] || { echo "mpd not found at $MPD (set MPD to its path)" >&2; exit 1; }
cd "$root" || exit 1

work=$(mktemp -d "${TMPDIR:-/tmp}/mpd-live.XXXXXX")
socket="$root/.build/mpd-test.sock"
port=6612
lan_port=6613
pids=()
cleanup() {
	# Bash 3.2 treats an empty array as unset, so expand it only when a server was started.
	for pid in ${pids[@]+"${pids[@]}"}; do
		kill "$pid" 2>/dev/null
	done
	wait 2>/dev/null
	/bin/rm -rf "$work" "$socket"
}
trap cleanup EXIT
# Exit on a signal, which runs the cleanup, instead of carrying on without servers.
trap 'exit 130' INT
trap 'exit 143' TERM

# Sends one command to a server and prints the reply.
ask() {
	printf '%s\nclose\n' "$2" | nc -w 2 "$1" "$3" 2>/dev/null
}

# Waits until a server greets on host and port.
wait_for() {
	for _ in $(seq 1 50); do
		ask "$1" ping "$2" | grep -q '^OK MPD' && return 0
		sleep 0.1
	done
	echo "mpd did not start on $1:$2; log:" >&2
	cat "$work"/*.log >&2
	exit 1
}

mkdir -p "$work/music/album" "$work/playlists" "$work/cache" "$root/.build"
/bin/rm -f "$socket"
python3 -I -c '
import sys, wave
with wave.open(sys.argv[1], "wb") as song:
	song.setnchannels(2)
	song.setsampwidth(2)
	song.setframerate(44100)
	song.writeframes(bytes(44100 * 4))
' "$work/music/album/tone.wav"

cat >"$work/mpd.conf" <<CONF
music_directory "$work/music"
playlist_directory "$work/playlists"
database {
	plugin "simple"
	path "$work/db"
	cache_directory "$work/cache"
}
state_file "$work/state"
bind_to_address "127.0.0.1"
bind_to_address "$socket"
port "$port"
connection_timeout "3"
audio_output {
	type "null"
	name "Null"
}
CONF
"$MPD" --no-daemon --stderr "$work/mpd.conf" >"$work/mpd.log" 2>&1 &
pids+=($!)
wait_for 127.0.0.1 "$port"

# Index the song and wait for the update to finish.
ask 127.0.0.1 update "$port" >/dev/null
for _ in $(seq 1 50); do
	ask 127.0.0.1 status "$port" | grep -q '^updating_db' || break
	sleep 0.1
done

export MPD_TEST_HOST=127.0.0.1 MPD_TEST_PORT=$port MPD_TEST_IDLE_TIMEOUT=3
export MPD_TEST_SOCKET="$socket" MPD_TEST_SONG_URI=album/tone.wav

if [[ $lan == YES ]]; then
	address=$(ipconfig getifaddr en0 || ipconfig getifaddr en1)
	[[ -n "$address" ]] || { echo "no LAN address on en0 or en1" >&2; exit 1; }
	password=$(python3 -I -c 'import secrets; print(secrets.token_hex(12))')
	mkdir -p "$work/lan/music" "$work/lan/playlists"
	# No default permissions: other machines on the network can connect but cannot run any command.
	cat >"$work/lan/mpd.conf" <<CONF
music_directory "$work/lan/music"
playlist_directory "$work/lan/playlists"
db_file "$work/lan/db"
bind_to_address "$address"
port "$lan_port"
password "$password@read,add,control,admin"
default_permissions ""
audio_output {
	type "null"
	name "Null"
}
CONF
	"$MPD" --no-daemon --stderr "$work/lan/mpd.conf" >"$work/mpd-lan.log" 2>&1 &
	pids+=($!)
	wait_for "$address" "$lan_port"
	service="mpdclient-live-$$"
	dns-sd -R "$service" _mpd._tcp local "$lan_port" >"$work/dns-sd.log" 2>&1 &
	pids+=($!)
	sleep 2
	export MPD_TEST_SERVICE="$service" MPD_TEST_SERVICE_PASSWORD="$password"
fi

set -o pipefail
status=0
echo "== swift test --filter $filter"
swift test --filter "$filter" 2>&1 | grep -E '✘|passed|failed|skipped|issue|error:' | head -60
[[ ${PIPESTATUS[0]} -ne 0 ]] && status=1

if [[ -n "$simulator" ]]; then
	echo "== xcodebuild test on $simulator"
	env $(env | grep '^MPD_TEST_' | sed 's/^/TEST_RUNNER_/') \
		xcodebuild test -scheme libmpdclient.Swift -destination "platform=iOS Simulator,name=$simulator" \
		-derivedDataPath "$work/DerivedData" 2>&1 |
		grep -E '✘|✔ Test run|Test run with|issue|TEST (SUCCEEDED|FAILED)|(error|warning): ' | grep -v appintentsmetadataprocessor | head -60
	[[ ${PIPESTATUS[0]} -ne 0 ]] && status=1
fi
exit $status
