#!/bin/bash
# uninstall.sh - Remove Kubernetes Certificate Renewal Service

set -euo pipefail

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
NC='\033[0m' # No Color

log_info() { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn() { echo -e "${RED}[WARN]${NC} $1"; }

# Check root
if [ "$EUID" -ne 0 ]; then
    log_warn "Please run as root"
    exit 1
fi

log_info "Stopping and disabling services..."
systemctl stop k8s-cert-renew.timer || true
systemctl disable k8s-cert-renew.timer || true

log_info "Removing files..."
rm -f /etc/systemd/system/k8s-cert-renew.service
rm -f /etc/systemd/system/k8s-cert-renew.timer
rm -f /usr/local/bin/k8s-cert-renew.sh

log_info "Reloading systemd..."
systemctl daemon-reload

log_info "✅ Uninstallation Complete!"
