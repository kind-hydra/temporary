#!/data/data/com.termux/files/usr/bin/sh
# start_nextcloud.sh — auto-start on boot, re-syncs trusted_domains with current IP

PREFIX=/data/data/com.termux/files/usr
NEXTCLOUD_DIR="$PREFIX/share/apache2/default-site/htdocs/nextcloud"
LOG="$HOME/nextcloud-boot.log"

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"; }

detect_lan_ip() {
    local ip
    ip=$(ip -4 route get 1.1.1.1 2>/dev/null | grep -oE 'src [0-9.]+' | awk '{print $2}' | head -n1)
    if [ -z "$ip" ]; then
        ip=$(ip -4 addr show 2>/dev/null | awk '/inet / && $NF != "lo" {print $2; exit}' | cut -d/ -f1)
    fi
    echo "$ip"
}

log "--- boot start ---"

# Keep the device awake so Android doesn't kill the server
termux-wake-lock

# Start MariaDB if it's not already running
if ! pgrep mariadbd >/dev/null 2>&1; then
    log "starting mariadbd"
    mariadbd-safe &
    sleep 5
fi

# Start Apache if it's not already running
if ! pgrep httpd >/dev/null 2>&1; then
    log "starting apache"
    apachectl start
    sleep 2
fi

# Wait for Wi-Fi / an IP to appear (up to ~60 s)
LAN_IP=""
i=0
while [ $i -lt 12 ]; do
    LAN_IP=$(detect_lan_ip)
    [ -n "$LAN_IP" ] && break
    log "no IP yet (attempt $((i+1))/12), waiting 5s"
    sleep 5
    i=$((i+1))
done

if [ -z "$LAN_IP" ]; then
    log "ERROR: no LAN IP after 60s; trusted_domains not updated"
    log "--- boot end (no IP) ---"
    exit 0
fi

log "detected LAN IP: $LAN_IP"

# Patch Nextcloud's trusted_domains if occ is present
if [ -f "$NEXTCLOUD_DIR/occ" ]; then
    php "$NEXTCLOUD_DIR/occ" config:system:set trusted_domains 0 --value="$LAN_IP" >> "$LOG" 2>&1
    php "$NEXTCLOUD_DIR/occ" config:system:set trusted_domains 1 --value="localhost" >> "$LOG" 2>&1
    log "trusted_domains updated to [$LAN_IP, localhost]"
    log "Nextcloud reachable at: http://${LAN_IP}:8080/nextcloud"
else
    log "occ not found at $NEXTCLOUD_DIR/occ — has setup been run?"
fi

log "--- boot end ---"
