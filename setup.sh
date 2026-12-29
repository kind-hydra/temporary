#!/data/data/com.termux/files/usr/bin/bash
# setup_nextcloud.sh — run this ONCE

set -e

# ── EDIT THESE ─────────────────────────────────────────────
DB_NAME="nextcloud"
DB_USER="ncuser"
DB_PASSWORD="CHANGE_ME_STRONG_DB_PASSWORD"
ADMIN_USER="admin"
ADMIN_PASSWORD="CHANGE_ME_STRONG_ADMIN_PASSWORD"
# ───────────────────────────────────────────────────────────

NEXTCLOUD_DIR="$PREFIX/share/apache2/default-site/htdocs/nextcloud"
DATA_DIR="$HOME/nextcloud-data"
MYSQL_DIR="$PREFIX/var/lib/mysql"

echo "[1/5] Initializing MariaDB data directory (if needed)..."
if [ ! -d "$MYSQL_DIR/mysql" ]; then
    mariadb-install-db --datadir="$MYSQL_DIR" >/dev/null
    echo "  MariaDB initialized."
else
    echo "  MariaDB already initialized, skipping."
fi

echo "[2/5] Starting MariaDB temporarily to create the Nextcloud database..."
pgrep mariadbd >/dev/null || mariadbd-safe &
sleep 5

mysql -u root <<EOF
CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\`;
CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASSWORD}';
GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'localhost';
FLUSH PRIVILEGES;
EOF

echo "[3/5] Downloading and extracting Nextcloud..."
mkdir -p "$NEXTCLOUD_DIR"
if [ ! -f "$NEXTCLOUD_DIR/occ" ]; then
    wget -q https://download.nextcloud.com/server/releases/latest.zip -O /tmp/nextcloud.zip
    unzip -q /tmp/nextcloud.zip -d "$PREFIX/share/apache2/default-site/htdocs/"
    rm -f /tmp/nextcloud.zip
    echo "  Nextcloud extracted to $NEXTCLOUD_DIR"
else
    echo "  Nextcloud already present, skipping download."
fi

mkdir -p "$DATA_DIR"
chmod 750 "$DATA_DIR"

echo "[4/5] Installing Nextcloud via occ (CLI)..."
php "$NEXTCLOUD_DIR/occ" maintenance:install \
    --database "mysql" \
    --database-name "$DB_NAME" \
    --database-user "$DB_USER" \
    --database-pass "$DB_PASSWORD" \
    --data-dir "$DATA_DIR" \
    --admin-user "$ADMIN_USER" \
    --admin-pass "$ADMIN_PASSWORD" >/dev/null

echo "[5/5] Configuring Apache to listen on the LAN and setting trusted domains..."

# Make Apache listen on all interfaces, port 8080
APACHE_CONF="$PREFIX/etc/apache2/httpd.conf"
sed -i 's/^Listen 8080/Listen 0.0.0.0:8080/' "$APACHE_CONF" 2>/dev/null || true

# Detect the phone's LAN IP and add it to trusted_domains
LAN_IP=$(ifconfig wlan0 2>/dev/null | awk '/inet / {print $2}' | head -n1)
if [ -n "$LAN_IP" ]; then
    php "$NEXTCLOUD_DIR/occ" config:system:set trusted_domains 0 --value="$LAN_IP" >/dev/null
    php "$NEXTCLOUD_DIR/occ" config:system:set trusted_domains 1 --value="localhost" >/dev/null
    echo "  Trusted domain added: $LAN_IP"
else
    echo "  WARNING: Could not detect LAN IP. Add it to trusted_domains manually."
fi

# Ensure the web server can read the Nextcloud files
chmod -R u+rwX "$NEXTCLOUD_DIR"

echo ""
echo "✅ Setup complete."
echo "   Start the server with the startup script, then visit:"
if [ -n "$LAN_IP" ]; then
    echo "   http://${LAN_IP}:8080/nextcloud"
else
    echo "   http://<your-phone-LAN-IP>:8080/nextcloud"
fi
