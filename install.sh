#!/bin/bash
# install.sh - Kubernetes Certificate Renewal Installer

set -euo pipefail

# Default values
COMPANY=""
CLUSTER="kubernetes"
TELEGRAM_BOT_TOKEN=""
TELEGRAM_CHAT_ID=""
INSTALL_DIR="/usr/local/bin"
SYSTEMD_DIR="/etc/systemd/system"
FORCE_RUN=false

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

usage() {
    echo "Usage: $0 -c <COMPANY> [-t <BOT_TOKEN> -i <CHAT_ID>] [-k <CLUSTER_NAME>] [-f]"
    echo ""
    echo "Options:"
    echo "  -c   Company Name (Required)"
    echo "  -t   Telegram Bot Token (Optional)"
    echo "  -i   Telegram Chat ID (Optional)"
    echo "  -k   Cluster Name (Default: kubernetes)"
    echo "  -f   Force renewal immediately (Ignore expiration)"
    echo "  -h   Show this help"
    exit 1
}

log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

# Check root
if [ "$EUID" -ne 0 ]; then
    log_warn "Please run as root"
    exit 1
fi

# Parse args
while getopts "c:t:i:k:fh" opt; do
    case ${opt} in
        c) COMPANY=$OPTARG ;;
        t) TELEGRAM_BOT_TOKEN=$OPTARG ;;
        i) TELEGRAM_CHAT_ID=$OPTARG ;;
        k) CLUSTER=$OPTARG ;;
        f) FORCE_RUN=true ;;
        h) usage ;;
        *) usage ;;
    esac
done

if [ -z "$COMPANY" ]; then
    log_error "Company name (-c) is required"
    usage
fi

log_info "Installing Certificate Renewer for $COMPANY ($CLUSTER)..."

# Determine script directory
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"

# 1. Prepare Script
log_info "Configuring renewal script..."
sed -e "s|{{COMPANY_NAME}}|$COMPANY|g" \
    -e "s|{{CLUSTER_NAME}}|$CLUSTER|g" \
    -e "s|{{TELEGRAM_BOT_TOKEN}}|$TELEGRAM_BOT_TOKEN|g" \
    -e "s|{{TELEGRAM_CHAT_ID}}|$TELEGRAM_CHAT_ID|g" \
    "$SCRIPT_DIR/k8s-cert-renew.sh" > "$INSTALL_DIR/k8s-cert-renew.sh"

chmod +x "$INSTALL_DIR/k8s-cert-renew.sh"
log_info "Script installed to $INSTALL_DIR/k8s-cert-renew.sh"

# 2. Install Systemd Units
log_info "Installing Systemd units..."
cp "$SCRIPT_DIR/k8s-cert-renew.service" "$SYSTEMD_DIR/"
cp "$SCRIPT_DIR/k8s-cert-renew.timer" "$SYSTEMD_DIR/"

# 3. Enable Timer
log_info "Enabling Systemd Timer..."
systemctl daemon-reload
systemctl enable k8s-cert-renew.timer
systemctl start k8s-cert-renew.timer

# 4. Send Success Notification (Telegram)
if [ -n "$TELEGRAM_BOT_TOKEN" ] && [ -n "$TELEGRAM_CHAT_ID" ]; then
    log_info "Sending installation success notification to Telegram..."
    TEXT="✅ <b>Certificate Renewer Installed</b>
🏢 Company: $COMPANY
🖥️ Cluster: $CLUSTER
🚀 Setup Complete!"
    
    response=$(curl -sS -w "\nHTTP_CODE:%{http_code}" -X POST "https://api.telegram.org/bot$TELEGRAM_BOT_TOKEN/sendMessage" \
        -d "chat_id=$TELEGRAM_CHAT_ID" \
        --data-urlencode "text=$TEXT" \
        -d "parse_mode=HTML" 2>&1) || true
        
    http_code=$(echo "$response" | grep "HTTP_CODE" | cut -d: -f2 || echo "000")
    
    if [ "$http_code" == "200" ]; then
        log_info "✅ Telegram notification sent successfully!"
    else
        log_warn "Failed to send Telegram notification!"
        log_warn "Telegram API Response: $response"
    fi
fi

log_info "✅ Installation Complete!"
log_info "The certificate renewal check will run monthly."

# 5. Check for FORCE execution
if [ "$FORCE_RUN" = true ]; then
    log_warn "⚠️  -f flag provided. Running FORCED renewal immediately..."
    "$INSTALL_DIR/k8s-cert-renew.sh" --force
else
    log_info "You can manually verify it works by running:"
    echo "  sudo $INSTALL_DIR/k8s-cert-renew.sh"
fi

log_info "Check timer status with:"
echo "  systemctl status k8s-cert-renew.timer"
