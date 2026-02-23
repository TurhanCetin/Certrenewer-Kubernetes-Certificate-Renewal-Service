#!/bin/bash
# /usr/local/bin/k8s-cert-renew.sh

set -euo pipefail

# Configuration (Injected by Installer)
COMPANY="{{COMPANY_NAME}}"
CLUSTER="{{CLUSTER_NAME}}"
TELEGRAM_BOT_TOKEN="{{TELEGRAM_BOT_TOKEN}}"
TELEGRAM_CHAT_ID="{{TELEGRAM_CHAT_ID}}"
LOG_FILE="/var/log/k8s-cert-renewal.log"

log() {
    echo "[$(date +'%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG_FILE"
}

send_notification() {
    local status=$1
    local message=$2
    
    # Telegram notification if token and chat_id are configured
    if [ -n "$TELEGRAM_BOT_TOKEN" ] && [ -n "$TELEGRAM_CHAT_ID" ]; then
        local text="🏢 $COMPANY | 🖥️ $CLUSTER%0A$status: $message"
        
        # Log the attempt
        # log "Sending Telegram notification..." 
        
        # Capture response
        response=$(curl -s -w "\nHTTP_CODE:%{http_code}" -X POST "https://api.telegram.org/bot$TELEGRAM_BOT_TOKEN/sendMessage" \
            -d chat_id="$TELEGRAM_CHAT_ID" \
            -d text="$text" \
            -d parse_mode="HTML" 2>&1)
            
        # extract http code
        http_code=$(echo "$response" | grep "HTTP_CODE" | cut -d: -f2)
        
        if [ "$http_code" != "200" ]; then
            log "❌ Telegram Notification Verification Failed!"
            log "Response: $response"
        else
            log "✅ Notification sent."
        fi
    fi
}

check_expiration() {
    log "📋 Checking certificate expiration..."
    expiration=$(kubeadm certs check-expiration 2>&1)
    log "$expiration"
    
    # Check if any cert expires in <60 days
    if echo "$expiration" | grep -E "<60d|<[0-5][0-9]d|<[0-9]d" > /dev/null; then
        return 0 # Needs renewal
    else
        return 1 # No renewal needed
    fi
}

renew_certificates() {
    log "⚠️  Certificates expiring in <60 days, starting renewal..."
    
    if kubeadm certs renew all 2>&1 | tee -a "$LOG_FILE"; then
        log "✅ Certificates renewed successfully"
        return 0
    else
        log "❌ Certificate renewal FAILED!"
        return 1
    fi
}

restart_static_pods() {
    log "🔄 Restarting static pods..."
    # Touch manifest files to trigger kubelet restart of static pods
    # This is safer than restarting kubelet service directly as it minimizes downtime
    for file in /etc/kubernetes/manifests/*.yaml; do
        if [ -f "$file" ]; then
            touch "$file"
        fi
    done
    
    # Optional: Restart kubelet if preferred/needed
    # systemctl restart kubelet
    
    log "✅ Static pods restart triggered"
}

main() {
    FORCE_RENEW=false
    
    # Parse arguments
    for arg in "$@"; do
        if [ "$arg" == "--force" ]; then
            FORCE_RENEW=true
        fi
    done

    log "🔄 Starting certificate renewal check..."
    
    if [ "$FORCE_RENEW" = true ]; then
        log "⚠️  FORCE RENEWAL requested. Ignoring expiration date."
    fi
    
    if [ "$FORCE_RENEW" = true ] || check_expiration; then
        if renew_certificates; then
            restart_static_pods
            
            STATUS="✅ SUCCESS"
            if [ "$FORCE_RENEW" = true ]; then
                STATUS="✅ SUCCESS (FORCED)"
            fi
            
            send_notification "$STATUS" "Kubernetes certificates renewed successfully"
            exit 0
        else
            STATUS="🔴 FAILED"
            if [ "$FORCE_RENEW" = true ]; then
                STATUS="🔴 FAILED (FORCED)"
            fi
            
            send_notification "$STATUS" "Certificate renewal failed! Check logs at $(hostname):$LOG_FILE"
            exit 1
        fi
    else
        log "ℹ️  All certificates valid for >60 days, skipping renewal"
        # Send "Skipped" notification to confirm job is running
        send_notification "ℹ️ SKIPPED" "All certificates valid for >60 days"
        exit 0
    fi
}
main "$@"
