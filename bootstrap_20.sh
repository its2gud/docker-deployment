#!/usr/bin/env bash
# ==============================================================================
# Homelab Bootstrap  ·  WSL Ubuntu + Docker Desktop on Windows 11 Pro
# ==============================================================================
# Services  : Portainer · Homepage · Uptime Kuma · Dozzle · Watchtower
#             Caddy (optional) · Vaultwarden (optional)
#             AdGuard Home (optional) · Netdata (optional) · Whoami (demo)
#
# Deployment: ALL stacks deployed directly via  docker compose up -d
#             Portainer auto-detects them (com.docker.compose labels)
#
# Caddy ON  : lucaslorentz/caddy-docker-proxy — domain routing (*.DOMAIN_SUFFIX)
#             BasicAuth on every service via container labels
#             Uses the Docker socket directly (no moby v28 WSL2 issues)
# Caddy OFF : direct IP:port access · each service provides its own auth
#
# USAGE     : chmod +x bootstrap.sh && ./bootstrap.sh
#
# SKIP PROMPTS:
#   export BASE_DIR="$HOME/docker"
#   export DOMAIN_SUFFIX="home.lab"
#   export DEPLOY_CADDY="true"
#   export BASICAUTH_USER="admin"
#   export BASICAUTH_PASS="..."          # >= 8 chars (Caddy mode only)
#   export PORTAINER_ADMIN_USER="admin"
#   export PORTAINER_ADMIN_PASS="..."   # >= 12 chars
#   export WATCHTOWER_TOKEN="..."       # >= 8 chars
#   export DEPLOY_VAULTWARDEN="true"
#   export VAULTWARDEN_ADMIN_TOKEN="..." # >= 12 chars
#   export DEPLOY_ADGUARD="true"
#   export DEPLOY_NETDATA="true"
#   export WATCHTOWER_ENABLE_LABELS_ON_CORE="true"
# ==============================================================================
set -euo pipefail
set +H

# ══════════════════════════════════════════════════════════════════════════════
# SECTION 1 — HELPERS
# ══════════════════════════════════════════════════════════════════════════════
say()      { printf "\n\033[1;32m==>\033[0m %s\n" "$*"; }
warn()     { printf "\n\033[1;33m[WARN]\033[0m %s\n" "$*" >&2; }
die()      { printf "\n\033[1;31m[ERROR]\033[0m %s\n" "$*" >&2; exit 1; }
ok()       { printf "  \033[0;32m✓\033[0m %s\n" "$*"; }
fail()     { printf "  \033[0;31m✗\033[0m %s\n" "$*"; }
need_cmd() { command -v "$1" >/dev/null 2>&1; }

prompt_value() {
  local var="$1" label="$2" default="${3:-}"
  if [[ -n "${!var:-}" ]]; then
    printf "  %-36s already set via environment.\n" "$var"; return
  fi
  local hint=""; [[ -n "$default" ]] && hint=" [${default}]"
  printf "  %s%s: " "$label" "$hint"
  local val; read -r val
  [[ -z "$val" && -n "$default" ]] && val="$default"
  [[ -z "$val" ]] && die "$var cannot be empty."
  printf -v "$var" '%s' "$val"
}

prompt_yesno() {
  local var="$1" label="$2" default="${3:-yes}"
  if [[ -n "${!var:-}" ]]; then
    printf "  %-36s already set via environment.\n" "$var"; return
  fi
  printf "  %s [yes/no, default: %s]: " "$label" "$default"
  local val; read -r val
  [[ -z "$val" ]] && val="$default"
  val="${val,,}"
  [[ "$val" == "y" || "$val" == "yes" ]] && val="true" || val="false"
  printf -v "$var" '%s' "$val"
}

prompt_secret() {
  local var="$1" label="$2"
  if [[ -n "${!var:-}" ]]; then
    printf "  %-36s already set via environment.\n" "$var"; return
  fi
  local val val2
  while true; do
    printf "  %s (hidden): " "$label"
    read -rs val; echo
    [[ -z "$val" ]] && { echo "  Cannot be empty — try again."; continue; }
    printf "  Confirm %s: " "$label"
    read -rs val2; echo
    [[ "$val" != "$val2" ]] && { echo "  Values do not match — try again."; continue; }
    break
  done
  printf -v "$var" '%s' "$val"
}

# ══════════════════════════════════════════════════════════════════════════════
# SECTION 2 — INTERACTIVE CONFIG
# ══════════════════════════════════════════════════════════════════════════════
cat <<'BANNER'

  ╔══════════════════════════════════════════════════════════╗
  ║   Homelab Bootstrap  ·  WSL + Docker Desktop             ║
  ║   Full wipe + reinstall of all managed services          ║
  ║   Press Enter to accept any [default]                    ║
  ╚══════════════════════════════════════════════════════════╝

BANNER

: "${BASE_DIR:=}"
: "${DOMAIN_SUFFIX:=}"
: "${DEPLOY_CADDY:=}"
: "${BASICAUTH_USER:=}"
: "${BASICAUTH_PASS:=}"
: "${PORTAINER_ADMIN_USER:=}"
: "${PORTAINER_ADMIN_PASS:=}"
: "${WATCHTOWER_TOKEN:=}"
: "${VAULTWARDEN_ADMIN_TOKEN:=}"
: "${WATCHTOWER_ENABLE_LABELS_ON_CORE:=}"
: "${DEPLOY_VAULTWARDEN:=}"
: "${DEPLOY_ADGUARD:=}"
: "${DEPLOY_NETDATA:=}"

prompt_value  BASE_DIR             "Data directory"                    "$HOME/docker"
prompt_value  DOMAIN_SUFFIX        "Local domain suffix"               "home.lab"

echo ""
echo "  Routing:"
prompt_yesno  DEPLOY_CADDY         "Deploy Caddy reverse proxy (domain-based routing + BasicAuth)?" "yes"

if [[ "${DEPLOY_CADDY}" == "true" ]]; then
  prompt_value  BASICAUTH_USER     "BasicAuth username"                "admin"
  prompt_secret BASICAUTH_PASS     "BasicAuth password (>=8 chars)"
fi

echo ""
echo "  Core credentials:"
prompt_value  PORTAINER_ADMIN_USER "Portainer admin username"          "admin"
prompt_secret PORTAINER_ADMIN_PASS "Portainer admin password (>=12 chars)"
prompt_secret WATCHTOWER_TOKEN     "Watchtower API token (>=8 chars)"

echo ""
echo "  Optional services:"
prompt_yesno  DEPLOY_VAULTWARDEN   "Deploy Vaultwarden (password manager)?"   "yes"
prompt_yesno  DEPLOY_ADGUARD       "Deploy AdGuard Home (DNS ad-blocker)?"     "yes"
prompt_yesno  DEPLOY_NETDATA       "Deploy Netdata (real-time metrics)?"        "yes"

if [[ "${DEPLOY_VAULTWARDEN}" == "true" ]]; then
  prompt_secret VAULTWARDEN_ADMIN_TOKEN "Vaultwarden admin token (>=12 chars)"
fi

[[ -z "${WATCHTOWER_ENABLE_LABELS_ON_CORE:-}" ]] && WATCHTOWER_ENABLE_LABELS_ON_CORE="true"
[[ -z "${BASICAUTH_USER:-}"                   ]] && BASICAUTH_USER="admin"
[[ -z "${BASICAUTH_PASS:-}"                   ]] && BASICAUTH_PASS=""

PORTAINER_URL="http://127.0.0.1:9000"
JWT=""
CADDY_HASH_ESCAPED=""

# ══════════════════════════════════════════════════════════════════════════════
# SECTION 3 — SAFETY GUARDS
# ══════════════════════════════════════════════════════════════════════════════
_real_base="$(realpath -m "$BASE_DIR")"
_real_home="$(realpath "$HOME")"
[[ "$_real_base" == "$_real_home" || "$_real_base" == "/" || ${#_real_base} -lt 6 ]] && \
  die "BASE_DIR='$BASE_DIR' resolves to '${_real_base}' — too dangerous to wipe."

[[ "${DEPLOY_CADDY}" == "true" && ${#BASICAUTH_PASS} -lt 8 ]] && \
  die "BASICAUTH_PASS must be >= 8 characters."
[[ ${#PORTAINER_ADMIN_PASS} -lt 12 ]] && die "PORTAINER_ADMIN_PASS must be >= 12 characters."
[[ ${#WATCHTOWER_TOKEN}     -lt 8  ]] && die "WATCHTOWER_TOKEN must be >= 8 characters."
[[ "${DEPLOY_VAULTWARDEN}" == "true" && ${#VAULTWARDEN_ADMIN_TOKEN} -lt 12 ]] && \
  die "VAULTWARDEN_ADMIN_TOKEN must be >= 12 characters."

_cleanup() {
  local code=$?
  (( code != 0 )) && {
    warn "Script exited with code ${code}."
    warn "Investigate:  docker ps -a   |   docker logs <container>"
  }
}
trap _cleanup EXIT

# ══════════════════════════════════════════════════════════════════════════════
# SECTION 4 — NETWORK DETECTION
# ══════════════════════════════════════════════════════════════════════════════
say "Detecting network addresses..."

WSL_IP="$(hostname -I | awk '{print $1}')"
WIN_LAN_IP="${WIN_LAN_IP:-}"

if [[ -z "$WIN_LAN_IP" ]] && need_cmd powershell.exe; then
  WIN_LAN_IP="$(powershell.exe -NoProfile -Command \
    "Get-NetIPAddress -AddressFamily IPv4 \
     | Where-Object { \$_.IPAddress -notlike '169.*' \
                   -and \$_.IPAddress -ne '127.0.0.1' \
                   -and \$_.PrefixOrigin -eq 'Dhcp' } \
     | Sort-Object InterfaceIndex \
     | Select-Object -First 1 -ExpandProperty IPAddress" \
    2>/dev/null | tr -d '\r\n' || true)"
fi
if [[ -z "$WIN_LAN_IP" ]]; then
  WIN_LAN_IP="$(ip route | awk '/^default/ {print $3; exit}')"
  warn "Could not detect Windows LAN IP — using gateway ${WIN_LAN_IP} as fallback."
fi

printf "  WSL IP        : %s\n" "$WSL_IP"
printf "  Windows LAN IP: %s\n" "${WIN_LAN_IP:-unknown}"

# ══════════════════════════════════════════════════════════════════════════════
# SECTION 5 — PREREQUISITES
# ══════════════════════════════════════════════════════════════════════════════
say "Installing prerequisites..."
sudo apt-get update -y -qq
sudo apt-get install -y -qq jq ca-certificates apache2-utils

say "Verifying Docker..."
need_cmd docker || die "docker not found. Enable WSL integration in Docker Desktop."
docker info >/dev/null 2>&1 || die "Cannot reach Docker daemon. Is Docker Desktop running?"
docker compose version >/dev/null 2>&1 || die "docker compose plugin not found."
echo "  Engine  : $(docker version --format '{{.Server.Version}}' 2>/dev/null)"
echo "  Compose : $(docker compose version --short 2>/dev/null)"

# ══════════════════════════════════════════════════════════════════════════════
# SECTION 6 — FULL DOCKER WIPE
# ══════════════════════════════════════════════════════════════════════════════
MANAGED_CONTAINERS=(caddy traefik portainer homepage socket-proxy
  uptime-kuma dozzle watchtower whoami vaultwarden adguardhome netdata)
MANAGED_VOLUMES=(portainer_data caddy_data traefik_data kuma_data
  vaultwarden_data adguard_data netdata_data)

say "Stopping and removing managed containers..."
for c in "${MANAGED_CONTAINERS[@]}"; do
  if docker inspect "$c" >/dev/null 2>&1; then
    docker stop "$c" >/dev/null 2>&1 || true
    docker rm -f "$c" >/dev/null 2>&1 || true
    ok "Removed: $c"
  fi
done

say "Removing managed volumes..."
for v in "${MANAGED_VOLUMES[@]}"; do
  if docker volume inspect "$v" >/dev/null 2>&1; then
    docker volume rm "$v" >/dev/null 2>&1 || true
    ok "Removed volume: $v"
  fi
done

say "Pruning unused Docker resources..."
docker container prune -f >/dev/null 2>&1 || true
docker network prune   -f >/dev/null 2>&1 || true
docker image prune     -f >/dev/null 2>&1 || true
ok "Prune complete."

say "Resetting data directory: ${_real_base}"
sudo rm -rf "${_real_base}"
mkdir -p \
  "${_real_base}/stacks" \
  "${_real_base}/data/homepage" \
  "${_real_base}/data/adguard/work" \
  "${_real_base}/data/adguard/conf"

# ══════════════════════════════════════════════════════════════════════════════
# SECTION 7 — DOCKER NETWORK
# ══════════════════════════════════════════════════════════════════════════════
say "Ensuring Docker network 'proxy' exists..."
docker network inspect proxy >/dev/null 2>&1 \
  || { docker network create proxy >/dev/null; ok "Created network: proxy"; }

# ══════════════════════════════════════════════════════════════════════════════
# SECTION 8 — CADDY BASICAUTH HASH  (only when Caddy is enabled)
# ══════════════════════════════════════════════════════════════════════════════
if [[ "${DEPLOY_CADDY}" == "true" ]]; then
  say "Generating Caddy BasicAuth hash..."
  # Caddy accepts standard bcrypt hashes, the same format htpasswd -B produces.
  # htpasswd -nbB generates: user:$2y$05$... — we strip the "user:" prefix to
  # get just the hash. In Docker Compose label values every $ must be doubled
  # so Docker Compose passes a literal $ to the container instead of trying to
  # expand it as a variable.
  CADDY_HASH="$(htpasswd -nbB "${BASICAUTH_USER}" "${BASICAUTH_PASS}"     | cut -d: -f2)"     || die "Failed to generate BasicAuth hash. Is apache2-utils installed?"
  CADDY_HASH_ESCAPED="${CADDY_HASH//'$'/'$$'}"
  ok "Caddy BasicAuth hash generated (bcrypt via htpasswd)."
fi

# ══════════════════════════════════════════════════════════════════════════════
# SECTION 9 — HOMEPAGE CONFIG FILES
# ══════════════════════════════════════════════════════════════════════════════
say "Writing Homepage configuration..."

# Build a service URL — domain with Caddy, IP:port without
svc_url() {
  local svc="$1" port="$2"
  if [[ "${DEPLOY_CADDY}" == "true" ]]; then
    echo "https://${svc}.${DOMAIN_SUFFIX}"
  else
    echo "http://${WIN_LAN_IP}:${port}"
  fi
}

cat > "${_real_base}/data/homepage/docker.yaml" <<'EOF'
# Instance name "my-docker" must match homepage.instance on every container.
# Homepage reads Docker labels via this socket-proxy connection.
my-docker:
  host: socket-proxy
  port: 2375
EOF

cat > "${_real_base}/data/homepage/settings.yaml" <<'EOF'
title: Homelab
language: en
headerStyle: clean
useEqualHeights: true
theme: dark
color: slate

layout:
  Core:
    style: row
    columns: 3
  Management:
    style: row
    columns: 3
  Monitoring:
    style: row
    columns: 3
  Security:
    style: row
    columns: 3
  Apps:
    style: row
    columns: 3
EOF

cat > "${_real_base}/data/homepage/widgets.yaml" <<'EOF'
- resources:
    cpu: true
    memory: true
    disk: /
    expanded: true
    label: System
- datetime:
    text_size: md
    format:
      timeStyle: short
      dateStyle: medium
      hour12: true
EOF

cat > "${_real_base}/data/homepage/services.yaml" <<'EOF'
# All service cards are auto-discovered from Docker labels.
# Add these labels to any container to make it appear here:
#
#   homepage.instance=my-docker
#   homepage.group=Apps
#   homepage.name=My App
#   homepage.icon=docker
#   homepage.href=http://...
#   homepage.description=What it does
#   homepage.showStats=true
#   homepage.ping=http://...
EOF

ok "Homepage config written."

# ══════════════════════════════════════════════════════════════════════════════
# SECTION 10 — COMPOSE FILE HELPERS
# ══════════════════════════════════════════════════════════════════════════════

# Emit caddy-docker-proxy routing + BasicAuth labels for a service.
# caddy=<domain>                            → virtual host
# caddy.reverse_proxy={{upstreams <port>}}  → proxy to container IP:port
# caddy.tls=internal                        → use local self-signed certificates
# caddy.basic_auth=* → protect all paths
# caddy.basic_auth.<user>=<hash>            → bcrypt hash ($$-escaped for compose)
_caddy_labels() {
  local svc="$1" port="$2"
  cat <<EOF
      - "caddy=${svc}.${DOMAIN_SUFFIX}"
      - "caddy.reverse_proxy={{upstreams ${port}}}"
      - "caddy.tls=internal"
      - "caddy.basic_auth=*"
      - "caddy.basic_auth.${BASICAUTH_USER}=${CADDY_HASH_ESCAPED}"
EOF
}

# Emit Homepage auto-discovery labels
_hp_labels() {
  local group="$1" name="$2" icon="$3" href="$4" desc="$5"
  cat <<EOF
      - "homepage.instance=my-docker"
      - "homepage.group=${group}"
      - "homepage.name=${name}"
      - "homepage.icon=${icon}"
      - "homepage.href=${href}"
      - "homepage.description=${desc}"
      - "homepage.showStats=true"
      - "homepage.ping=${href}"
EOF
}

# Emit Watchtower opt-in label if enabled
_wt() {
  [[ "${WATCHTOWER_ENABLE_LABELS_ON_CORE}" == "true" ]] && \
    printf '      - "com.centurylinklabs.watchtower.enable=true"\n'
}

# ══════════════════════════════════════════════════════════════════════════════
# SECTION 11 — GENERATE COMPOSE FILES
# ══════════════════════════════════════════════════════════════════════════════
say "Generating compose files..."

# ── socket-proxy ──────────────────────────────────────────────────────────────
# Provides a read-only filtered Docker API to Homepage and Dozzle.
# Caddy uses the raw socket directly (no socket-proxy WSL2 issues with Caddy).
mkdir -p "${_real_base}/stacks/socket-proxy"
cat > "${_real_base}/stacks/socket-proxy/docker-compose.yml" <<'COMPEOF'
services:
  socket-proxy:
    image: tecnativa/docker-socket-proxy:latest
    container_name: socket-proxy
    restart: unless-stopped
    networks: [proxy]
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock:ro
    environment:
      POST: 0
      CONTAINERS: 1
      LABELS: 1
      SERVICES: 1
      TASKS: 1
      NETWORKS: 1
      VOLUMES: 1
      IMAGES: 1
      INFO: 1
      VERSION: 1
      PING: 1
      EVENTS: 1
networks:
  proxy:
    external: true
COMPEOF

# ── caddy ─────────────────────────────────────────────────────────────────────
if [[ "${DEPLOY_CADDY}" == "true" ]]; then
  mkdir -p "${_real_base}/stacks/caddy"
  cat > "${_real_base}/stacks/caddy/docker-compose.yml" <<EOF
services:
  caddy:
    # caddy-docker-proxy watches the Docker socket for containers with "caddy.*"
    # labels and dynamically builds a Caddyfile from them. No config files needed.
    # Uses Caddy's own Docker client — no moby v28 WSL2 socket issues.
    image: lucaslorentz/caddy-docker-proxy:ci-alpine
    container_name: caddy
    restart: unless-stopped
    networks: [proxy]
    ports:
      - "0.0.0.0:80:80"
      - "0.0.0.0:443:443"
      # Caddy admin API — bound to localhost only. Used by self-tests to verify
      # routes have been registered. Never expose to 0.0.0.0 on a LAN.
      - "127.0.0.1:2019:2019"
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
      - caddy_data:/data
    environment:
      # Tell caddy-docker-proxy which Docker network to use when resolving
      # container upstreams. Without this it may pick the wrong network.
      - CADDY_INGRESS_NETWORKS=proxy
    labels:
      # This label on the Caddy container itself activates caddy-docker-proxy.
      # It also configures the global Caddy options block.
      - "caddy_0.servers.trusted_proxies=static private_ranges"
$(_wt)
networks:
  proxy:
    external: true
volumes:
  caddy_data:
    name: caddy_data
EOF
fi

# ── portainer ─────────────────────────────────────────────────────────────────
mkdir -p "${_real_base}/stacks/portainer"
PORTAINER_HREF="$(svc_url portainer 9000)"
{
cat <<EOF
services:
  portainer:
    image: portainer/portainer-ce:latest
    container_name: portainer
    restart: unless-stopped
    networks: [proxy]
    ports:
      - "127.0.0.1:9000:9000"
EOF
[[ "${DEPLOY_CADDY}" != "true" ]] && echo '      - "0.0.0.0:9000:9000"'
cat <<EOF
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
      - portainer_data:/data
    labels:
EOF
[[ "${DEPLOY_CADDY}" == "true" ]] && _caddy_labels portainer 9000
_hp_labels Management Portainer portainer "${PORTAINER_HREF}" "Docker container management"
_wt
cat <<'EOF'
networks:
  proxy:
    external: true
volumes:
  portainer_data:
    name: portainer_data
EOF
} > "${_real_base}/stacks/portainer/docker-compose.yml"

# ── homepage ──────────────────────────────────────────────────────────────────
mkdir -p "${_real_base}/stacks/homepage"
HOMEPAGE_HREF="$(svc_url homepage 3000)"
{
cat <<EOF
services:
  homepage:
    image: ghcr.io/gethomepage/homepage:latest
    container_name: homepage
    restart: unless-stopped
    networks: [proxy]
EOF
[[ "${DEPLOY_CADDY}" != "true" ]] && echo '    ports:' && echo '      - "0.0.0.0:3000:3000"'
cat <<EOF
    volumes:
      - ${_real_base}/data/homepage:/app/config
    environment:
      - HOMEPAGE_ALLOWED_HOSTS=*
    labels:
EOF
[[ "${DEPLOY_CADDY}" == "true" ]] && _caddy_labels homepage 3000
_hp_labels Core Homepage homepage "${HOMEPAGE_HREF}" "Homelab dashboard"
_wt
cat <<'EOF'
networks:
  proxy:
    external: true
EOF
} > "${_real_base}/stacks/homepage/docker-compose.yml"

# ── uptime kuma ───────────────────────────────────────────────────────────────
mkdir -p "${_real_base}/stacks/kuma"
KUMA_HREF="$(svc_url kuma 3001)"
{
cat <<EOF
services:
  uptime-kuma:
    image: louislam/uptime-kuma:latest
    container_name: uptime-kuma
    restart: unless-stopped
    networks: [proxy]
EOF
[[ "${DEPLOY_CADDY}" != "true" ]] && echo '    ports:' && echo '      - "0.0.0.0:3001:3001"'
cat <<EOF
    volumes:
      - kuma_data:/app/data
    labels:
EOF
[[ "${DEPLOY_CADDY}" == "true" ]] && _caddy_labels kuma 3001
_hp_labels Monitoring "Uptime Kuma" uptime-kuma "${KUMA_HREF}" "Uptime monitoring"
_wt
cat <<'EOF'
networks:
  proxy:
    external: true
volumes:
  kuma_data:
    name: kuma_data
EOF
} > "${_real_base}/stacks/kuma/docker-compose.yml"

# ── dozzle ────────────────────────────────────────────────────────────────────
mkdir -p "${_real_base}/stacks/dozzle"
DOZZLE_HREF="$(svc_url dozzle 8080)"
{
cat <<EOF
services:
  dozzle:
    image: amir20/dozzle:latest
    container_name: dozzle
    restart: unless-stopped
    networks: [proxy]
EOF
[[ "${DEPLOY_CADDY}" != "true" ]] && echo '    ports:' && echo '      - "0.0.0.0:8080:8080"'
cat <<EOF
    environment:
      - DOZZLE_REMOTE_HOST=tcp://socket-proxy:2375
    labels:
EOF
[[ "${DEPLOY_CADDY}" == "true" ]] && _caddy_labels dozzle 8080
_hp_labels Monitoring Dozzle dozzle "${DOZZLE_HREF}" "Container log viewer"
_wt
cat <<'EOF'
networks:
  proxy:
    external: true
EOF
} > "${_real_base}/stacks/dozzle/docker-compose.yml"

# ── watchtower ────────────────────────────────────────────────────────────────
mkdir -p "${_real_base}/stacks/watchtower"
cat > "${_real_base}/stacks/watchtower/docker-compose.yml" <<EOF
services:
  watchtower:
    image: containrrr/watchtower:latest
    container_name: watchtower
    restart: unless-stopped
    networks: [proxy]
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
    command:
      - --http-api-metrics
      - --label-enable
    environment:
      - DOCKER_API_VERSION=1.44
      - WATCHTOWER_CLEANUP=true
      - WATCHTOWER_INCLUDE_STOPPED=true
      - WATCHTOWER_POLL_INTERVAL=86400
      - WATCHTOWER_HTTP_API_TOKEN=${WATCHTOWER_TOKEN}
      - WATCHTOWER_NO_STARTUP_MESSAGE=true
    labels:
      - "homepage.instance=my-docker"
      - "homepage.group=Management"
      - "homepage.name=Watchtower"
      - "homepage.icon=watchtower"
      - "homepage.description=Auto-updater (label opt-in)"
      - "homepage.showStats=true"
      - "homepage.widget.type=watchtower"
      - "homepage.widget.url=http://watchtower:8080"
      - "homepage.widget.key=${WATCHTOWER_TOKEN}"
networks:
  proxy:
    external: true
EOF

# ── vaultwarden ───────────────────────────────────────────────────────────────
if [[ "${DEPLOY_VAULTWARDEN}" == "true" ]]; then
  mkdir -p "${_real_base}/stacks/vaultwarden"
  VW_HREF="$(svc_url vaultwarden 8222)"
  {
  cat <<EOF
services:
  vaultwarden:
    image: vaultwarden/server:latest
    container_name: vaultwarden
    restart: unless-stopped
    networks: [proxy]
EOF
  [[ "${DEPLOY_CADDY}" != "true" ]] && echo '    ports:' && echo '      - "0.0.0.0:8222:80"'
  cat <<EOF
    volumes:
      - vaultwarden_data:/data
    environment:
      - DOMAIN=${VW_HREF}
      - ADMIN_TOKEN=${VAULTWARDEN_ADMIN_TOKEN}
      - SIGNUPS_ALLOWED=true
      - WEBSOCKET_ENABLED=true
    labels:
EOF
  # Vaultwarden has its own login — no BasicAuth wrapper needed (would break
  # the Bitwarden clients). Route via Caddy but without basicauth, and set to internal TLS.
  if [[ "${DEPLOY_CADDY}" == "true" ]]; then
    cat <<EOF
      - "caddy=vaultwarden.${DOMAIN_SUFFIX}"
      - "caddy.reverse_proxy={{upstreams 80}}"
      - "caddy.tls=internal"
EOF
  fi
  _hp_labels Security Vaultwarden vaultwarden "${VW_HREF}" "Self-hosted password manager"
  _wt
  cat <<'EOF'
networks:
  proxy:
    external: true
volumes:
  vaultwarden_data:
    name: vaultwarden_data
EOF
  } > "${_real_base}/stacks/vaultwarden/docker-compose.yml"
fi

# ── adguard home ──────────────────────────────────────────────────────────────
if [[ "${DEPLOY_ADGUARD}" == "true" ]]; then
  mkdir -p "${_real_base}/stacks/adguard"
  AG_HREF="$(svc_url adguard 3000)"
  {
  cat <<EOF
services:
  adguardhome:
    image: adguard/adguardhome:latest
    container_name: adguardhome
    restart: unless-stopped
    networks: [proxy]
    ports:
      - "0.0.0.0:53:53/tcp"
      - "0.0.0.0:53:53/udp"
EOF
  if [[ "${DEPLOY_CADDY}" != "true" ]]; then
    echo '      - "0.0.0.0:80:80"'
    echo '      - "0.0.0.0:3000:3000"'
  else
    echo '      - "127.0.0.1:3000:3000"'
  fi
  cat <<EOF
    volumes:
      - ${_real_base}/data/adguard/work:/opt/adguardhome/work
      - ${_real_base}/data/adguard/conf:/opt/adguardhome/conf
    labels:
EOF
  [[ "${DEPLOY_CADDY}" == "true" ]] && _caddy_labels adguard 80
  _hp_labels Security "AdGuard Home" adguard-home "${AG_HREF}" "DNS ad-blocking"
  _wt
  cat <<'EOF'
networks:
  proxy:
    external: true
EOF
  } > "${_real_base}/stacks/adguard/docker-compose.yml"
fi

# ── netdata ───────────────────────────────────────────────────────────────────
if [[ "${DEPLOY_NETDATA}" == "true" ]]; then
  mkdir -p "${_real_base}/stacks/netdata"
  ND_HREF="$(svc_url netdata 19999)"
  {
  cat <<EOF
services:
  netdata:
    image: netdata/netdata:latest
    container_name: netdata
    restart: unless-stopped
    networks: [proxy]
    pid: host
    cap_add: [SYS_PTRACE, SYS_ADMIN]
    security_opt: [apparmor:unconfined]
EOF
  [[ "${DEPLOY_CADDY}" != "true" ]] && echo '    ports:' && echo '      - "0.0.0.0:19999:19999"'
  cat <<EOF
    volumes:
      - netdata_data:/var/lib/netdata
      - /etc/passwd:/host/etc/passwd:ro
      - /etc/group:/host/etc/group:ro
      - /proc:/host/proc:ro
      - /sys:/host/sys:ro
      - /etc/os-release:/host/etc/os-release:ro
      - /var/run/docker.sock:/var/run/docker.sock:ro
    labels:
EOF
  [[ "${DEPLOY_CADDY}" == "true" ]] && _caddy_labels netdata 19999
  _hp_labels Monitoring Netdata netdata "${ND_HREF}" "Real-time system metrics"
  _wt
  cat <<'EOF'
networks:
  proxy:
    external: true
volumes:
  netdata_data:
    name: netdata_data
EOF
  } > "${_real_base}/stacks/netdata/docker-compose.yml"
fi

# ── whoami ────────────────────────────────────────────────────────────────────
mkdir -p "${_real_base}/stacks/whoami"
WHOAMI_HREF="$(svc_url whoami 8888)"
{
cat <<EOF
services:
  whoami:
    image: traefik/whoami:latest
    container_name: whoami
    restart: unless-stopped
    networks: [proxy]
EOF
[[ "${DEPLOY_CADDY}" != "true" ]] && echo '    ports:' && echo '      - "0.0.0.0:8888:80"'
cat <<EOF
    labels:
EOF
[[ "${DEPLOY_CADDY}" == "true" ]] && _caddy_labels whoami 80
_hp_labels Apps Whoami docker "${WHOAMI_HREF}" "Routing / debug"
_wt
cat <<'EOF'
networks:
  proxy:
    external: true
EOF
} > "${_real_base}/stacks/whoami/docker-compose.yml"

ok "All compose files written."

# ══════════════════════════════════════════════════════════════════════════════
# SECTION 12 — DEPLOY HELPERS
# ══════════════════════════════════════════════════════════════════════════════
compose_up() {
  local name="$1" file="$2"
  say "Deploying ${name}..."
  docker compose -p "$name" -f "$file" up -d --remove-orphans 2>&1 | sed 's/^/  /'
  ok "${name} deployed."
}

wait_for_container() {
  local name="$1" max="${2:-60}"
  for (( i=1; i<=max; i++ )); do
    local s
    s="$(docker inspect --format='{{.State.Status}}' "$name" 2>/dev/null || echo missing)"
    [[ "$s" == "running" ]] && { ok "${name} is running (${i}s)."; return 0; }
    sleep 1
  done
  warn "${name} did not reach 'running' within ${max}s — check: docker logs ${name}"
  return 0
}

# ══════════════════════════════════════════════════════════════════════════════
# SECTION 13 — FREE WINDOWS PORT 80  (Caddy mode only)
# ══════════════════════════════════════════════════════════════════════════════
if [[ "${DEPLOY_CADDY}" == "true" ]] && need_cmd powershell.exe; then
  say "Freeing Windows port 80 before Caddy binds it..."
  powershell.exe -NoProfile -Command "
    \$svc = Get-Service W3SVC -ErrorAction SilentlyContinue
    if (\$svc -and \$svc.Status -eq 'Running') {
      Stop-Service W3SVC -Force -ErrorAction SilentlyContinue
      Write-Host '  Stopped IIS (W3SVC)'
    }
    netsh http show urlacl | Select-String 'http://\+:80/' | ForEach-Object {
      \$url = (\$_ -replace '.*Reserved URL\s*:\s*', '').Trim()
      netsh http delete urlacl url=\$url 2>\$null | Out-Null
      Write-Host \"  Removed HTTP.sys reservation: \$url\"
    }
    netsh interface portproxy delete v4tov4 listenport=80 listenaddress=0.0.0.0 2>'\$null' | Out-Null
    \$busy = Get-NetTCPConnection -LocalPort 80 -State Listen -ErrorAction SilentlyContinue
    if (\$busy) {
      \$p = Get-Process -Id \$busy[0].OwningProcess -ErrorAction SilentlyContinue
      Write-Host \"  WARNING: port 80 still held by PID \$(\$busy[0].OwningProcess) (\$(\$p.Name))\"
    } else { Write-Host '  Port 80 is free.' }
  " 2>/dev/null || warn "Port-80 pre-flight may need Administrator."
fi

# ══════════════════════════════════════════════════════════════════════════════
# SECTION 14 — DEPLOY ALL STACKS
# ══════════════════════════════════════════════════════════════════════════════
compose_up socket-proxy "${_real_base}/stacks/socket-proxy/docker-compose.yml"
wait_for_container socket-proxy 30

compose_up portainer "${_real_base}/stacks/portainer/docker-compose.yml"
wait_for_container portainer 60

if [[ "${DEPLOY_CADDY}" == "true" ]]; then
  compose_up caddy "${_real_base}/stacks/caddy/docker-compose.yml"
  wait_for_container caddy 60
fi

compose_up homepage   "${_real_base}/stacks/homepage/docker-compose.yml"
compose_up kuma       "${_real_base}/stacks/kuma/docker-compose.yml"
compose_up dozzle     "${_real_base}/stacks/dozzle/docker-compose.yml"
compose_up watchtower "${_real_base}/stacks/watchtower/docker-compose.yml"
compose_up whoami     "${_real_base}/stacks/whoami/docker-compose.yml"
[[ "${DEPLOY_VAULTWARDEN}" == "true" ]] && compose_up vaultwarden "${_real_base}/stacks/vaultwarden/docker-compose.yml"
[[ "${DEPLOY_ADGUARD}"     == "true" ]] && compose_up adguard     "${_real_base}/stacks/adguard/docker-compose.yml"
[[ "${DEPLOY_NETDATA}"     == "true" ]] && compose_up netdata     "${_real_base}/stacks/netdata/docker-compose.yml"

# ══════════════════════════════════════════════════════════════════════════════
# SECTION 15 — PORTAINER ADMIN INIT
# ══════════════════════════════════════════════════════════════════════════════
say "Initialising Portainer admin account..."
for i in {1..120}; do
  curl -kfsS "${PORTAINER_URL}/api/status" >/dev/null 2>&1 && break
  sleep 1
done

check_code="$(curl -ksS -o /dev/null -w "%{http_code}" \
  "${PORTAINER_URL}/api/users/admin/check" 2>/dev/null || echo 000)"
echo "  Admin check: HTTP ${check_code}"

_portainer_login() {
  local json resp code jwt
  json="$(jq -n --arg u "$PORTAINER_ADMIN_USER" --arg p "$PORTAINER_ADMIN_PASS" '{Username:$u,Password:$p}')"
  resp="$(curl -ksS -w "\n%{http_code}" -X POST "${PORTAINER_URL}/api/auth" \
    -H "Content-Type: application/json" -d "$json" 2>/dev/null || true)"
  code="$(echo "$resp" | tail -n1)"
  jwt="$(echo "$resp" | sed '$d' | jq -r '.jwt // empty' 2>/dev/null || true)"
  [[ "$code" == "200" && -n "$jwt" ]] && { JWT="$jwt"; return 0; }
  return 1
}

if [[ "$check_code" == "404" ]]; then
  json="$(jq -n --arg u "$PORTAINER_ADMIN_USER" --arg p "$PORTAINER_ADMIN_PASS" '{Username:$u,Password:$p}')"
  curl -ksS -X POST "${PORTAINER_URL}/api/users/admin/init" \
    -H "Content-Type: application/json" -d "$json" >/dev/null 2>&1 || true
  ok "Portainer admin account created."
fi

if _portainer_login; then
  ok "Portainer login OK."
  ep_id="$(curl -ksS "${PORTAINER_URL}/api/endpoints" \
    -H "Authorization: Bearer ${JWT}" 2>/dev/null \
    | jq -r '.[0].Id // empty' 2>/dev/null || true)"
  if [[ -z "$ep_id" || "$ep_id" == "null" ]]; then
    cr="$(curl -ksS -w "\n%{http_code}" -X POST "${PORTAINER_URL}/api/endpoints" \
      -H "Authorization: Bearer ${JWT}" \
      -F "Name=local" -F "EndpointCreationType=1" 2>/dev/null || true)"
    cr_code="$(echo "$cr" | tail -n1)"
    [[ "$cr_code" == "200" || "$cr_code" == "201" ]] \
      && ok "Portainer Docker endpoint created." \
      || warn "Endpoint creation HTTP ${cr_code} — open Portainer UI to configure manually."
  else
    ok "Portainer Docker endpoint exists (ID: ${ep_id})."
  fi
else
  warn "Portainer login failed — open http://${WIN_LAN_IP}:9000 to set up manually."
fi

# ══════════════════════════════════════════════════════════════════════════════
# SECTION 16 — WAIT FOR ALL CONTAINERS
# ══════════════════════════════════════════════════════════════════════════════
say "Waiting for all containers (up to 5 min)..."
ALL_CONTAINERS=(portainer socket-proxy homepage uptime-kuma dozzle watchtower whoami)
[[ "${DEPLOY_CADDY}"       == "true" ]] && ALL_CONTAINERS+=(caddy)
[[ "${DEPLOY_VAULTWARDEN}" == "true" ]] && ALL_CONTAINERS+=(vaultwarden)
[[ "${DEPLOY_ADGUARD}"     == "true" ]] && ALL_CONTAINERS+=(adguardhome)
[[ "${DEPLOY_NETDATA}"     == "true" ]] && ALL_CONTAINERS+=(netdata)

MAX_WAIT=300; waited=0
while (( waited < MAX_WAIT )); do
  all_up=true
  for c in "${ALL_CONTAINERS[@]}"; do
    s="$(docker inspect --format='{{.State.Status}}' "$c" 2>/dev/null || echo missing)"
    [[ "$s" != "running" ]] && { all_up=false; break; }
  done
  $all_up && { ok "All containers running (${waited}s)."; break; }
  sleep 5; (( waited += 5 ))
done
if (( waited >= MAX_WAIT )); then
  warn "Some containers still not running after ${MAX_WAIT}s:"
  for c in "${ALL_CONTAINERS[@]}"; do
    s="$(docker inspect --format='{{.State.Status}}' "$c" 2>/dev/null || echo missing)"
    printf "    %-25s %s\n" "$c" "$s"
  done
fi

# ══════════════════════════════════════════════════════════════════════════════
# SECTION 17 — HOSTS + WINDOWS NETWORKING  (Caddy mode only)
# ══════════════════════════════════════════════════════════════════════════════
WINDOWS_HOSTS_UPDATED=false
PORTPROXY_UPDATED=false
FIREWALL_UPDATED=false
TASK_UPDATED=false
PS_MANUAL_SNIPPET=""

if [[ "${DEPLOY_CADDY}" == "true" ]]; then
  WEB_SERVICES=(portainer homepage kuma dozzle whoami)
  [[ "${DEPLOY_VAULTWARDEN}" == "true" ]] && WEB_SERVICES+=(vaultwarden)
  [[ "${DEPLOY_ADGUARD}"     == "true" ]] && WEB_SERVICES+=(adguard)
  [[ "${DEPLOY_NETDATA}"     == "true" ]] && WEB_SERVICES+=(netdata)

  say "Updating WSL /etc/hosts..."
  sudo sed -i "/\.${DOMAIN_SUFFIX}$/d" /etc/hosts
  for svc in "${WEB_SERVICES[@]}"; do
    echo "127.0.0.1  ${svc}.${DOMAIN_SUFFIX}" | sudo tee -a /etc/hosts >/dev/null
  done
  ok "WSL /etc/hosts updated."

  PS_MANUAL_SNIPPET="# Run in PowerShell AS ADMINISTRATOR:"$'\n'
  PS_MANUAL_SNIPPET+="\$h = 'C:\\Windows\\System32\\drivers\\etc\\hosts'"$'\n'
  for svc in "${WEB_SERVICES[@]}"; do
    PS_MANUAL_SNIPPET+="Add-Content \$h '${WIN_LAN_IP}  ${svc}.${DOMAIN_SUFFIX}'"$'\n'
  done

  say "Updating Windows hosts file (UAC prompt may appear)..."
  _update_win_hosts() {
    need_cmd powershell.exe || return 1
    local entries=""
    for svc in "${WEB_SERVICES[@]}"; do
      entries+="'${WIN_LAN_IP}  ${svc}.${DOMAIN_SUFFIX}',"
    done
    entries="${entries%,}"
    local domain="${DOMAIN_SUFFIX}"
    powershell.exe -NoProfile -Command "
      \$entries = @(${entries})
      \$h = 'C:\\Windows\\System32\\drivers\\etc\\hosts'
      \$tmp = [System.IO.Path]::GetTempFileName() + '.ps1'
      \$script = @\"
\\\$h = '\$h'
\\\$c = (Get-Content \\\$h -Raw) -replace '(?m)^[^\r\n]*\\\\.${domain}\r?\n?',''
\\\$c = \\\$c.TrimEnd() + \\\"\\\`r\\\`n\\\" + (\\\$entries -join \\\"\\\`r\\\`n\\\") + \\\"\\\`r\\\`n\\\"
Set-Content -Path \\\$h -Value \\\$c -Encoding ASCII
\"@
      \$script = \$script.Replace('\$h', \$h).Replace('\$entries', \"@(${entries})\")
      Set-Content \$tmp \$script -Encoding UTF8
      \$p = Start-Process powershell.exe \`
        -ArgumentList \"-NoProfile -ExecutionPolicy Bypass -File '\$tmp'\" \`
        -Verb RunAs -PassThru -WindowStyle Hidden -ErrorAction Stop
      \$p.WaitForExit(30000) | Out-Null
      Remove-Item \$tmp -Force -ErrorAction SilentlyContinue
      exit \$p.ExitCode
    " 2>/dev/null
  }
  _update_win_hosts 2>/dev/null && { ok "Windows hosts updated."; WINDOWS_HOSTS_UPDATED=true; } \
    || warn "Windows hosts update failed — apply the manual snippet from the summary."

  say "Configuring Windows portproxy + firewall..."
  if need_cmd powershell.exe; then
    powershell.exe -NoProfile -Command "
      netsh interface portproxy delete v4tov4 listenport=80 listenaddress=0.0.0.0 2>'\$null' | Out-Null
      netsh interface portproxy add v4tov4 listenport=80 listenaddress=0.0.0.0 connectport=80 connectaddress=${WSL_IP}
    " 2>/dev/null && PORTPROXY_UPDATED=true \
      || warn "portproxy setup failed — may need Administrator."

    powershell.exe -NoProfile -Command "
      if (-not (Get-NetFirewallRule -DisplayName 'Homelab-HTTP-80' -ErrorAction SilentlyContinue)) {
        New-NetFirewallRule -DisplayName 'Homelab-HTTP-80' -Direction Inbound \`
          -Protocol TCP -LocalPort 80 -Action Allow -Profile Any | Out-Null
      }
    " 2>/dev/null && FIREWALL_UPDATED=true \
      || warn "Firewall rule failed — may need Administrator."

    powershell.exe -NoProfile -Command "
      \$dir = \"\$env:APPDATA\\HomelabBootstrap\"
      if (-not (Test-Path \$dir)) { New-Item -ItemType Directory \$dir | Out-Null }
      @'
\$ip = (wsl.exe hostname -I).Trim().Split(' ')[0]
if (\$ip) {
  netsh interface portproxy delete v4tov4 listenport=80 listenaddress=0.0.0.0 2>\$null | Out-Null
  netsh interface portproxy add v4tov4 listenport=80 listenaddress=0.0.0.0 connectport=80 connectaddress=\$ip
}
'@ | Set-Content \"\$dir\\refresh-portproxy.ps1\" -Encoding UTF8
      Unregister-ScheduledTask -TaskName HomelabWSL2PortProxy -Confirm:\$false -ErrorAction SilentlyContinue
      \$a = New-ScheduledTaskAction -Execute 'powershell.exe' \`
        -Argument \"-NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File '\$dir\\refresh-portproxy.ps1'\"
      Register-ScheduledTask -TaskName HomelabWSL2PortProxy -Action \$a \`
        -Trigger (New-ScheduledTaskTrigger -AtLogOn) \`
        -Settings (New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 1)) \`
        -RunLevel Highest -Force | Out-Null
    " 2>/dev/null && TASK_UPDATED=true \
      || warn "Task Scheduler registration failed — may need Administrator."

    $PORTPROXY_UPDATED && ok "portproxy    : OK" || fail "portproxy    : MANUAL"
    $FIREWALL_UPDATED  && ok "Firewall     : OK" || fail "Firewall     : MANUAL"
    $TASK_UPDATED      && ok "Auto-refresh : OK" || fail "Auto-refresh : MANUAL"
  fi
fi

# ══════════════════════════════════════════════════════════════════════════════
# SECTION 18 — SELF-TESTS
# ══════════════════════════════════════════════════════════════════════════════
say "Running self-tests..."

if [[ "${DEPLOY_CADDY}" == "true" ]]; then
  # Stage 1: wait for Caddy admin API to show all expected hostnames in config.
  # We use 'docker exec' to query the API from inside the container, because 
  # Caddy binds to its internal localhost by default.
  say "Stage 1 — Waiting for Caddy to register all routes (up to 60s)..."
  rw=0; all_routed=false
  while (( rw < 60 )); do
    caddy_cfg="$(docker exec caddy curl -sS http://127.0.0.1:2019/config/ 2>/dev/null || true)"
    all_routed=true
    for svc in "${WEB_SERVICES[@]}"; do
      echo "$caddy_cfg" | grep -q "${svc}.${DOMAIN_SUFFIX}" || { all_routed=false; break; }
    done
    $all_routed && { ok "All routes registered in Caddy (${rw}s)."; break; }
    sleep 3; (( rw += 3 ))
  done
  if ! $all_routed; then
    warn "Not all routes appeared in Caddy config after 60s."
    warn "Caddy admin API response:"
    docker exec caddy curl -sS http://127.0.0.1:2019/config/ 2>/dev/null \
      | jq -r '.. | strings | select(test("\\.(home|lab|local)"))' 2>/dev/null \
      | sort -u | sed 's/^/    /' \
      || echo "    (Caddy admin API unreachable — check: docker logs caddy)"
  fi

  say "Stage 2 — End-to-end HTTP probe through Caddy..."
  test_fail=0
  for svc in "${WEB_SERVICES[@]}"; do
    # We use --resolve to force the domain to 127.0.0.1 so that TLS SNI 
    # still works correctly during the HTTPS handshake.
    code="$(curl -ksS -o /dev/null -w "%{http_code}" \
      -u "${BASICAUTH_USER}:${BASICAUTH_PASS}" \
      --resolve "${svc}.${DOMAIN_SUFFIX}:443:127.0.0.1" \
      --max-time 5 "https://${svc}.${DOMAIN_SUFFIX}/" 2>/dev/null)" || code="000"
      
    # Vaultwarden: no BasicAuth wrapper, 200/302 both valid
    if [[ "$code" == "200" || "$code" == "301" || "$code" == "302" ]]; then
      printf "  \033[0;32m✓ PASS\033[0m  %-40s HTTPS %s\n" "${svc}.${DOMAIN_SUFFIX}" "$code"
    else
      printf "  \033[0;31m✗ FAIL\033[0m  %-40s HTTPS %s\n" "${svc}.${DOMAIN_SUFFIX}" "$code"
      test_fail=1
    fi
  done
  [[ $test_fail -eq 0 ]] && say "All self-tests PASSED." \
    || warn "Some tests failed. Run: docker logs caddy"
else
  say "Probing services on direct ports..."
  declare -A DIRECT_PORTS=(
    [portainer]=9000 [homepage]=3000 [kuma]=3001 [dozzle]=8080
    [whoami]=8888 [vaultwarden]=8222 [adguard]=3000 [netdata]=19999
  )
  CHECK_SVCS=(portainer homepage kuma dozzle whoami)
  [[ "${DEPLOY_VAULTWARDEN}" == "true" ]] && CHECK_SVCS+=(vaultwarden)
  [[ "${DEPLOY_ADGUARD}"     == "true" ]] && CHECK_SVCS+=(adguard)
  [[ "${DEPLOY_NETDATA}"     == "true" ]] && CHECK_SVCS+=(netdata)

  for svc in "${CHECK_SVCS[@]}"; do
    port="${DIRECT_PORTS[$svc]}"
    code="$(curl -sS -o /dev/null -w "%{http_code}" \
      --max-time 5 "http://127.0.0.1:${port}/" 2>/dev/null)" || code="000"
    if [[ "$code" == "200" || "$code" == "301" || "$code" == "302" || "$code" == "303" ]]; then
      printf "  \033[0;32m✓\033[0m  %-20s  http://127.0.0.1:%-6s  HTTP %s\n" "$svc" "$port" "$code"
    else
      printf "  \033[0;31m✗\033[0m  %-20s  http://127.0.0.1:%-6s  HTTP %s\n" "$svc" "$port" "$code"
    fi
  done
fi

# ══════════════════════════════════════════════════════════════════════════════
# SECTION 19 — SUMMARY
# ══════════════════════════════════════════════════════════════════════════════
echo ""
echo "════════════════════════════════════════════════════════════════════════════"
echo "  Homelab Bootstrap Complete"
echo "════════════════════════════════════════════════════════════════════════════"
echo ""
printf "  Windows LAN IP   : %s\n"  "$WIN_LAN_IP"
printf "  WSL IP           : %s\n"  "$WSL_IP"
printf "  Domain suffix    : .%s\n" "$DOMAIN_SUFFIX"
printf "  Data directory   : %s\n"  "$_real_base"
printf "  Caddy enabled    : %s\n"  "$DEPLOY_CADDY"
echo ""

if [[ "${DEPLOY_CADDY}" == "true" ]]; then
  echo "  Service URLs (Caddy — BasicAuth required except Vaultwarden):"
  for svc in "${WEB_SERVICES[@]}"; do
    printf "    https://%s.%s\n" "$svc" "$DOMAIN_SUFFIX"
  done
  echo ""
  echo "  Windows hosts  : $( $WINDOWS_HOSTS_UPDATED && echo 'Updated automatically' || echo 'NEEDS MANUAL UPDATE' )"
  if ! $WINDOWS_HOSTS_UPDATED && [[ -n "$PS_MANUAL_SNIPPET" ]]; then
    echo ""
    echo "$PS_MANUAL_SNIPPET" | sed 's/^/  /'
  fi
  echo "  portproxy      : $( $PORTPROXY_UPDATED && echo OK || echo MANUAL )"
  echo "  Firewall rule  : $( $FIREWALL_UPDATED  && echo OK || echo MANUAL )"
  echo "  Auto-refresh   : $( $TASK_UPDATED      && echo OK || echo MANUAL )"
else
  echo "  Service URLs (direct — no Caddy):"
  printf "    Portainer    : http://%s:9000\n"   "$WIN_LAN_IP"
  printf "    Homepage     : http://%s:3000\n"   "$WIN_LAN_IP"
  printf "    Uptime Kuma  : http://%s:3001\n"   "$WIN_LAN_IP"
  printf "    Dozzle       : http://%s:8080\n"   "$WIN_LAN_IP"
  printf "    Whoami       : http://%s:8888\n"   "$WIN_LAN_IP"
  [[ "${DEPLOY_VAULTWARDEN}" == "true" ]] && printf "    Vaultwarden  : http://%s:8222\n" "$WIN_LAN_IP"
  [[ "${DEPLOY_ADGUARD}"     == "true" ]] && printf "    AdGuard      : http://%s:3000\n" "$WIN_LAN_IP"
  [[ "${DEPLOY_NETDATA}"     == "true" ]] && printf "    Netdata      : http://%s:19999\n" "$WIN_LAN_IP"
  echo ""
  echo "  Auth note: Portainer, Uptime Kuma, Vaultwarden, AdGuard have their own"
  echo "  login screens. Dozzle and Homepage are unauthenticated — consider"
  echo "  restricting access at your router if on a shared network."
fi

echo ""
echo "  First-run steps:"
echo "    Uptime Kuma  : $(svc_url kuma 3001)  → create admin account on first visit"
[[ "${DEPLOY_ADGUARD}"     == "true" ]] && \
  echo "    AdGuard      : http://${WIN_LAN_IP}:3000/install.html  → wizard, then set DNS to ${WIN_LAN_IP}"
[[ "${DEPLOY_VAULTWARDEN}" == "true" ]] && \
  echo "    Vaultwarden  : $(svc_url vaultwarden 8222)/admin  → admin panel"
echo ""
echo "  Portainer: open → Stacks to see all deployed stacks (auto-detected)."
echo ""
echo "  Watchtower: opt-in mode. Add to any container to auto-update it:"
echo "    com.centurylinklabs.watchtower.enable=true"
echo ""
echo "  To add a new container to Homepage, include these labels:"
echo "    homepage.instance=my-docker"
echo "    homepage.group=Apps"
echo "    homepage.name=My App"
echo "    homepage.icon=docker"
echo "    homepage.href=$(svc_url myapp 8080)"
echo "    homepage.description=..."
echo "    homepage.showStats=true"
echo "    homepage.ping=$(svc_url myapp 8080)"
echo ""
if [[ "${DEPLOY_CADDY}" == "true" ]]; then
  echo "  To add a new container to Caddy routing, include these labels:"
  echo "    caddy=myapp.${DOMAIN_SUFFIX}"
  echo "    caddy.reverse_proxy={{upstreams 8080}}"
  echo "    caddy.tls=internal"
  echo "    caddy.basic_auth=*"
  echo "    caddy.basic_auth.${BASICAUTH_USER}=<hash from: htpasswd -nbB user pass | cut -d: -f2>"
fi
echo ""
echo "════════════════════════════════════════════════════════════════════════════"