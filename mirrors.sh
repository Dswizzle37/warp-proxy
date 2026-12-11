#!/usr/bin/env bash
# Free throwaway mirrors via Cloudflare quick tunnels (*.trycloudflare.com).
#
#   ./mirrors.sh          start the proxy if needed + make 1 new link
#   ./mirrors.sh 5        make 5 new links
#   ./mirrors.sh list     show the links that are still running
#   ./mirrors.sh stop     stop all links and the proxy
#
# Needs: node, npm, cloudflared (Mac: brew install node cloudflared)
set -u
cd "$(dirname "$0")"

PORT="${PORT:-8080}"
STATE=".mirrors"
mkdir -p "$STATE"

# Links and the proxy are found from the running processes, not from saved state,
# so list/stop still work after a reboot of the script, a lost .mirrors folder, etc.

alive() { [ -n "${1:-}" ] && kill -0 "$1" 2>/dev/null; }
proxy_up() { curl -s -o /dev/null --max-time 2 "http://localhost:$PORT/"; }

# PIDs of quick tunnels pointing at our port.
tunnel_pids() { pgrep -f "cloudflared tunnel .*--url http://localhost:$PORT\$" || true; }

# Public URL of a tunnel, asked from cloudflared's local metrics server.
tunnel_url() {
  local addr host
  for addr in $(lsof -nP -a -p "$1" -iTCP -sTCP:LISTEN -Fn 2>/dev/null | sed -n 's/^n//p'); do
    host=$(curl -s --max-time 3 "http://$addr/quicktunnel" | grep -Eo '[a-z0-9-]+\.trycloudflare\.com')
    [ -n "$host" ] && { echo "https://$host"; return 0; }
  done
  return 1
}

# PID of the proxy listening on our port, but only if it's this project's server.
proxy_pid() {
  local pid
  for pid in $(lsof -nP -t -iTCP:"$PORT" -sTCP:LISTEN 2>/dev/null); do
    ps -o command= -p "$pid" | grep -q "node src/index.js" || continue
    [ "$(lsof -a -p "$pid" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p')" = "$PWD" ] && echo "$pid"
  done
}

start_proxy() {
  if proxy_up; then return 0; fi
  [ -d node_modules ] || { echo "Installing dependencies..."; npm install --silent || exit 1; }
  echo "Starting proxy on port $PORT..."
  PORT="$PORT" nohup node src/index.js > "$STATE/proxy.log" 2>&1 &
  # Keep the Mac awake while the proxy runs.
  if command -v caffeinate >/dev/null; then
    nohup caffeinate -i -w "$!" >/dev/null 2>&1 &
  fi
  for _ in $(seq 1 20); do proxy_up && return 0; sleep 0.5; done
  echo "Proxy didn't start. Log:"; tail -20 "$STATE/proxy.log"; exit 1
}

new_link() {
  local log="$STATE/tunnel-$(date +%s)-$RANDOM.log" pid url=""
  nohup cloudflared tunnel --no-autoupdate --url "http://localhost:$PORT" > "$log" 2>&1 &
  pid=$!
  for _ in $(seq 1 60); do
    url=$(grep -Eo 'https://[a-z0-9]+(-[a-z0-9]+)+\.trycloudflare\.com' "$log" | head -1)
    [ -n "$url" ] && break
    alive "$pid" || break
    sleep 0.5
  done
  if [ -z "$url" ]; then
    echo "Couldn't create a link. cloudflared said:"; tail -5 "$log"
    kill "$pid" 2>/dev/null
    return 1
  fi
  echo "$url"
}

list_links() {
  local pid url n=0
  for pid in $(tunnel_pids); do
    [ $n -eq 0 ] && echo "Running links:"
    url=$(tunnel_url "$pid") || url="(starting up, or address unknown) pid $pid"
    echo "  $url"
    n=$((n + 1))
  done
  [ $n -eq 0 ] && echo "No links running. Make one with: ./mirrors.sh"
  if [ -n "$(proxy_pid)" ]; then echo "Proxy: running on port $PORT"; else echo "Proxy: not running"; fi
}

stop_all() {
  local pids proxy
  pids=$(tunnel_pids)
  proxy=$(proxy_pid)
  [ -n "$pids" ] && kill $pids 2>/dev/null
  [ -n "$proxy" ] && kill "$proxy" 2>/dev/null
  rm -f "$STATE"/tunnel-*.log "$STATE"/tunnels "$STATE"/proxy.pid
  echo "Stopped $(echo "$pids" | grep -c .) link(s)$([ -n "$proxy" ] && echo " and the proxy")."
}

case "${1:-1}" in
  list) list_links ;;
  stop) stop_all ;;
  ''|*[!0-9]*) echo "Usage: ./mirrors.sh [count|list|stop]"; exit 1 ;;
  *)
    command -v cloudflared >/dev/null || { echo "cloudflared not found. Mac: brew install cloudflared"; exit 1; }
    start_proxy
    echo "New links (may take ~30s to start working):"
    for _ in $(seq 1 "$1"); do new_link | sed 's/^/  /'; done
    echo
    list_links
    echo
    echo "Links stay up while this Mac is on. Stop them with: ./mirrors.sh stop"
    ;;
esac
