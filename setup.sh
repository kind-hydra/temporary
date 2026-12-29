#!/data/data/com.termux/files/usr/bin/bash
# setup_nextcloud.sh — uses a pre-downloaded ~/archive.zip, no network needed

set -e

# ── EDIT THESE ─────────────────────────────────────────────
DB_NAME="nextcloud"
DB_USER="ncuser"
DB_PASSWORD="CHANGE_ME_STRONG_DB_PASSWORD"
ADMIN_USER="admin"
ADMIN_PASSWORD="CHANGE_ME_STRONG_ADMIN_PASSWORD"
# ───────────────────────────────────────────────────────────

ZIP_FILE="$HOME/archive.zip"
HTDOCS_DIR="$PREFIX/share/apache2/default-site/htdocs"
NEXTCLOUD_DIR="$HTDOCS_DIR/nextcloud"
DATA_DIR="$HOME/nextcloud-data"
MYSQL_DIR="$PREFIX/var/lib/mysql"

fail() {
    echo "❌ ERROR: $1" >&2
    exit 1
}

echo "[0/5] Checking $ZIP_FILE..."
[ -f "$ZIP_FILE" ] || fail "Missing $ZIP_FILE. Download Nextcloud to ~/archive.zip first."
echo "  Found $(du -h "$ZIP_FILE" | cut -f1) archive."

echo "[1/5] Initializing MariaDB data directory (if needed)..."
if [ ! -d "$MYSQL_DIR/mysql" ]; then
    mariadb-install-db --datadir="$MYSQL_DIR" || fail "mariadb-install-db failed"
    echo "  MariaDB initialized."
else
    echo "  MariaDB already initialized, skipping."
fi

echo "[2/5] Starting MariaDB and creating the Nextcloud database..."
pgrep mariadbd >/dev/null || mariadbd-safe &
sleep 5

mariadb -u root <<EOF || fail "Database/user creation failed"
CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\`;
CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASSWORD}';
GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'localhost';
FLUSH PRIVILEGES;
EOF

echo "[3/5] Extracting Nextcloud from $ZIP_FILE..."

# Clean up any partial/broken extraction from a previous failed run
if [ -d "$NEXTCLOUD_DIR" ] && [ ! -f "$NEXTCLOUD_DIR/occ" ]; then
    echo "  Partial extraction detected — removing stale directory..."
    rm -rf "$NEXTCLOUD_DIR"
fi

if [ ! -f "$NEXTCLOUD_DIR/occ" ]; then
    echo "  Validating archive..."
    unzip -t "$ZIP_FILE" >/dev/null || fail "Archive is corrupt or not a valid zip."

    echo "  Extracting..."
    mkdir -p "$HTDOCS_DIR"
    unzip -o "$ZIP_FILE" -d "$HTDOCS_DIR" || fail "Extraction failed."

    [ -f "$NEXTCLOUD_DIR/occ" ] || fail "Extraction finished but occ is missing. Check the archive contents (should contain a top-level 'nextcloud/' folder)."
    echo "  Nextcloud extracted successfully."
else
    echo "  Nextcloud already present, skipping extraction."
fi

mkdir -p "$DATA_DIR"
chmod 750 "$DATA_DIR"

echo "[4/5] Installing Nextcloud via occ..."
if ! php "$NEXTCLOUD_DIR/occ" status >/dev/null 2>&1; then
    php "$NEXTCLOUD_DIR/occ" maintenance:install \
        --database "mysql" \
        --database-name "$DB_NAME" \
        --database-user "$DB_USER" \
        --database-pass "$DB_PASSWORD" \
        --data-dir "$DATA_DIR" \
        --admin-user "$ADMIN_USER" \
        --admin-pass "$ADMIN_PASSWORD" || fail "occ maintenance:install failed"
    echo "  Nextcloud installed via occ."
else
    echo "  Nextcloud already installed, skipping occ install."
fi

echo "[5/5] Configuring Apache and trusted domains..."

APACHE_CONF="$PREFIX/etc/apache2/httpd.conf"
sed -i 's/^Listen 8080/Listen 0.0.0.0:8080/' "$APACHE_CONF" 2>/dev/null || true

LAN_IP=$(ifconfig wlan0 2>/dev/null | awk '/inet / {print $2}' | head -n1)
if [ -n "$LAN_IP" ]; then
    php "$NEXTCLOUD_DIR/occ" config:system:set trusted_domains 0 --value="$LAN_IP" >/dev/null
    php "$NEXTCLOUD_DIR/occ" config:system:set trusted_domains 1 --value="localhost" >/dev/null
    echo "  Trusted domain added: $LAN_IP"
else
    echo "  WARNING: Could not detect LAN IP. Add it to trusted_domains manually."
fi

chmod -R u+rwX "$NEXTCLOUD_DIR"

echo ""
echo "✅ Setup complete."
if [ -n "$LAN_IP" ]; then
    echo "   Visit: http://${LAN_IP}:8080/nextcloud"
else
    echo "   Visit: http://<your-phone-LAN-IP>:8080/nextcloud"
fi
