#!/bin/sh
# Privileged helper for the Battery Limit Noctalia plugin.
#
# Started once per panel open through pkexec. It writes `battery-limit status`
# to a session status file, then waits for request files containing a validated
# value (off or 1-100), runs `battery-limit <value>`, refreshes the status, and
# writes a response. A quit file or five minutes of inactivity ends the session
# so no root process stays behind after the panel closes.

PATH=/run/current-system/sw/bin:/run/wrappers/bin:/usr/bin:/bin
export PATH
umask 077

if [ "$#" -lt 2 ]; then
  exit 2
fi

dir=$1
session=$2
battery_limit=${3:-/run/current-system/sw/bin/battery-limit}

case "$session" in
  ""|*[!A-Za-z0-9_-]*)
    exit 2
    ;;
esac

if [ ! -d "$dir" ]; then
  exit 2
fi

base="$dir/session-$session"
request="$base.request"
quit="$base.quit"
status_file="$base.status"
response_file="$base.response"
error_file="$base.error"

write_file() {
  dest=$1
  content=$2
  tmp=$(mktemp "$dir/.tmp.XXXXXX") || return 1
  if ! printf '%s\n' "$content" >"$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  if ! chmod 0644 "$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  mv -f "$tmp" "$dest" || {
    rm -f "$tmp"
    return 1
  }
}

write_response() {
  kind=$1
  out=$2
  tmp=$(mktemp "$dir/.tmp.XXXXXX") || return 1
  {
    printf '%s\n' "$kind"
    if [ -n "$out" ]; then
      printf '%s\n' "$out"
    fi
  } >"$tmp" || {
    rm -f "$tmp"
    return 1
  }
  chmod 0644 "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  mv -f "$tmp" "$response_file" || {
    rm -f "$tmp"
    return 1
  }
}

write_status() {
  status_out=$("$battery_limit" status 2>&1)
  write_file "$status_file" "$status_out"
}

trap 'rm -f "$request"' EXIT HUP INT TERM

if [ -e "$quit" ] || [ -L "$quit" ]; then
  exit 0
fi

if [ ! -x "$battery_limit" ]; then
  write_file "$error_file" "The battery-limit command is not available."
  exit 127
fi

rm -f "$status_file" "$response_file" "$error_file"

write_status

# Poll at 0.2 s. 1500 ticks (~5 minutes) without a request ends the session.
idle=0
max_idle=1500

while [ "$idle" -lt "$max_idle" ]; do
  if [ -e "$quit" ] || [ -L "$quit" ]; then
    exit 0
  fi

  if [ -f "$request" ] && [ ! -L "$request" ]; then
    value=""
    IFS= read -r value <"$request" || true
    rm -f "$request"
    idle=0

    case "$value" in
      off)
        ;;
      0)
        value=off
        ;;
      [1-9]|[1-9][0-9]|100)
        ;;
      *)
        write_response error "Invalid value. Enter a whole number from 0 to 100, or off."
        idle=$((idle + 1))
        sleep 0.2
        continue
        ;;
    esac

    out=$("$battery_limit" "$value" 2>&1)
    rc=$?
    write_status
    if [ "$rc" -eq 0 ]; then
      write_response ok "$out"
    else
      if [ -z "$out" ]; then
        out="battery-limit failed with exit status $rc."
      fi
      write_response error "$out"
    fi
  fi

  idle=$((idle + 1))
  sleep 0.2
done

write_file "$error_file" "The privileged session expired after 5 minutes of inactivity. Reopen the panel and authenticate again."
exit 0
