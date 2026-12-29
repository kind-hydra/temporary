#!/data/data/com.termux/files/usr/bin/bash
# setup_nextcloud.sh — re-runnable; resilient download with fallbacks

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
ZIP_FILE="/tmp/nextcloud.zip"
HTDOCS_DIR="$PREFIX/share/apache2/default-site/htdocs"

# Download sources in order of preference
LATEST_URL="https://download.nextcloud.com/server/releases/latest.zip"
UPDATER_API="https://updates.nextcloud.com/updater_server/latest"

fail() {
    echo "❌ ERROR: $1" >&2
    exit 1
}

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

echo "[3/5] Downloading and extracting Nextcloud..."

# ── Clean up any partial/broken extraction from a previous failed run ──
if [ -d "$NEXTCLOUD_DIR" ] && [ ! -f "$NEXTCLOUD_DIR/occ" ]; then
    echo "  Partial extraction detected — removing stale directory..."
    rm -rf "$NEXTCLOUD_DIR"
fi

if [ ! -f "$NEXTCLOUD_DIR/occ" ]; then
    rm -f "$ZIP_FILE"  # remove any stale zip

    download_ok=0

    # ── Attempt 1: official latest.zip ──────────────────────
    echo "  Attempt 1: downloading latest.zip from download.nextcloud.com..."
    if wget --timeout=0 --tries=2 -O "$ZIP_FILE" "$LATEST_URL"; then
        download_ok=1
    else
        echo "  Attempt 1 failed (404 or connection error)."
    fi

    # ── Attempt 2: resolve the current version via the updater API ──
    if [ "$download_ok" -eq 0 ]; then
        echo "  Attempt 2: querying Nextcloud updater API for the current version..."
        # The updater API returns JSON; extract the version and construct the URL.
        version=$(curl -fsSL "$UPDATER_API" 2>/dev/null | grep -o '"version":"[^"]*"' | cut -d'"' -f4 || true)
        if [ -n "$version" ]; then
            echo "  Updater API reports version: $version"
            versioned_url="https://download.nextcloud.com/server/releases/nextcloud-${version}.zip"
            echo "  Trying versioned URL: $versioned_url"
            if wget --timeout=0 --tries=2 -O "$ZIP_FILE" "$versioned_url"; then
                download_ok=1
            else
                echo "  Attempt 2 failed."
            fi
        else
            echo "  Updater API did not return a version; skipping."
        fi
    fi

    # ── Attempt 3: GitHub Releases as a final fallback ──────
    if [ "$download_ok" -eq 0 ]; then
        echo "  Attempt 3: falling back to GitHub Releases..."
        # Fetch the latest release tag from the GitHub API
        gh_tag=$(curl -fsSL "https://api.github.com/repos/nextcloud/server/releases/latest" \
            | grep -o '"tag_name": *"[^"]*"' | cut -d'"' -f4 || true)
        if [ -n "$gh_tag" ]; then
            echo "  GitHub latest tag: $gh_tag"
            gh_url="https://github.com/nextcloud/server/releases/download/${gh_tag}/nextcloud-${gh_tag}.zip"
            echo "  Trying GitHub URL: $gh_url"
            if wget --timeout=0 --tries=2 -O "$ZIP_FILE" "$gh_url"; then
                download_ok=1
            else
                echo "  Attempt 3 failed."
            fi
        else
            echo "  Could not determine GitHub latest tag."
        fi
    fi

    # ── Validate the downloaded archive ──────────────────────
    if [ "$download_ok" -ne 1 ]; then
        fail "All download sources failed. Check your network and try again later."
    fi

    echo "  Validating downloaded archive..."
    if ! unzip -t "$ZIP_FILE" >/dev/null 2>&1; then
        rm -f "$ZIP_FILE"
        fail "Downloaded archive is corrupt. Re-run the script to retry."
    fi

    echo "  Extracting Nextcloud..."
    mkdir -p "$HTDOCS_DIR"
    if ! unzip -o "$ZIP_FILE" -d "$HTDOCS_DIR"; then
        rm -f "$ZIP_FILE"
        fail "Extraction failed. Re-run the script to retry."
    fi
    rm -f "$ZIP_FILE"

    if [ ! -f "$NEXTCLOUD_DIR/occ" ]; then
        fail "Extraction completed but occ is missing. Something went wrong."
    fi
    echo "  Nextcloud extracted successfully."
else
    echo "  Nextcloud already present, skipping download."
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
