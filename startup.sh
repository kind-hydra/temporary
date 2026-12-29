#!/data/data/com.termux/files/usr/bin/sh
# start_nextcloud.sh — placed in ~/.termux/boot/ for auto-start

# Prevent Android from sleeping the device
termux-wake-lock

# Start MariaDB if it's not already running
pgrep mariadbd >/dev/null || mariadbd-safe &

# Give MariaDB a moment to come up
sleep 5

# Start Apache if it's not already running
pgrep httpd >/dev/null || apachectl start

# Optional: wait briefly and log status
sleep 2
echo "Nextcloud boot startup complete: $(date)" >> "$HOME/nextcloud-boot.log"
