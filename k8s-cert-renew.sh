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
        local text="🏢 $COMPANY | 🖥️ $CLUSTER
$status: $message"
        
        local max_retries=3
        local attempt=1
        local success=false

        while [ $attempt -le $max_retries ]; do
            local curl_exit=0
            local response
            response=$(curl -s -w "\nHTTP_CODE:%{http_code}" -X POST "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
                -d chat_id="$TELEGRAM_CHAT_ID" \
                --data-urlencode "text=$text" \
                -d parse_mode="HTML" 2>&1) || curl_exit=$?
                
            if [ $curl_exit -eq 0 ]; then
                local http_code
                # We use || echo "000" in case grep randomly fails, protecting set -e
                http_code=$(echo "$response" | grep "HTTP_CODE" | cut -d: -f2 || echo "000")
                
                if [ "$http_code" == "200" ]; then
                    log "✅ Notification sent."
                    success=true
                    break
                else
                    log "⚠️ Telegram API returned HTTP $http_code (Attempt $attempt/$max_retries)"
                    log "Response: $response"
                fi
            else
                log "⚠️ Telegram connection failed with exit code $curl_exit (Attempt $attempt/$max_retries)"
            fi
            
            attempt=$((attempt + 1))
            [ $attempt -le $max_retries ] && sleep 5
        done

        if [ "$success" = false ]; then
            log "❌ Telegram Notification Verification Failed permanently after $max_retries attempts!"
        fi
    fi
}

check_expiration() {
    log "📋 Checking certificate expiration..."
    expiration=$(kubeadm certs check-expiration 2>&1)
    log "$expiration"
    
    # Check if any cert expires in <60 days
    if echo "$expiration" | grep -E "<60d|<[0-5][0-9]d|<[0-9]d" > /dev/null; then
        log "⚠️  Certificates expiring in <60 days found."
        return 0 # Needs renewal
    else
        log "✅ All certificates are valid for >60 days."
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

update_kubeconfig() {
    log "🔑 Updating kubeconfig with renewed certificates..."
    
    # 1. Update for root
    local root_kube="/root/.kube/config"
    if [ -f "$root_kube" ] || [ -d "/root/.kube" ]; then
        [ -f "$root_kube" ] && cp "$root_kube" "${root_kube}.bak"
        cp /etc/kubernetes/admin.conf "$root_kube"
        chown root:root "$root_kube"
        log "✅ Kubeconfig updated for root (/root/.kube/config)"
    fi

    # 2. Update for all normal users with a home directory
    for user_home in /home/*; do
        if [ -d "$user_home/.kube" ]; then
            local username
            username=$(basename "$user_home")
            local user_config="$user_home/.kube/config"
            
            [ -f "$user_config" ] && cp "$user_config" "${user_config}.bak"
            cp /etc/kubernetes/admin.conf "$user_config"
            
            # chown recursively for .kube to be safe, but specifically the config
            chown "$username:$username" "$user_config"
            log "✅ Kubeconfig updated for user $username ($user_config)"
        fi
    done
}

restart_and_verify_control_plane() {
    # All core components need a restart to pick up the new certificates.
    local -a COMPONENTS=("kube-apiserver" "kube-controller-manager" "kube-scheduler" "etcd")
    local MAX_WAIT=300  # seconds (30 retries × 10s)
    local INTERVAL=10

    log "🔄 Stopping Control Plane containers so kubelet reloads new certificates..."
    
    local containers
    containers=$(crictl ps 2>/dev/null | grep -E 'kube-apiserver|kube-controller-manager|kube-scheduler|etcd' | awk '{print $1}')

    if [ -n "$containers" ]; then
        echo "$containers" | xargs crictl stop 2>/dev/null || true
        log "✅ Control Plane containers stopped — kubelet will restart them automatically"
    else
        log "⚠️  No running Control Plane containers found via crictl — skipping stop"
    fi

    # Poll until all 4 control plane components are Running
    log "⏳ Waiting for Control Plane components to become healthy (max ${MAX_WAIT}s)..."
    local elapsed=0
    
    while [ $elapsed -lt $MAX_WAIT ]; do
        local healthy=0
        local pods_state
        
        # Use kubectl to verify actual pod health instead of crictl ps which can timeout under load.
        # If apiserver is not up yet, this will fail silently and keep retrying.
        pods_state=$(kubectl --kubeconfig=/etc/kubernetes/admin.conf get po -n kube-system 2>/dev/null || true)

        if [ -n "$pods_state" ]; then
            for component in "${COMPONENTS[@]}"; do
                if echo "$pods_state" | grep -q "${component}.*1/1.*Running"; then
                    healthy=$((healthy + 1))
                fi
            done
        fi

        if [ $healthy -eq ${#COMPONENTS[@]} ]; then
            log "✅ All Control Plane components are ready (${#COMPONENTS[@]}/${#COMPONENTS[@]})"
            return 0
        fi

        log "⏳ ${healthy}/${#COMPONENTS[@]} components ready — retrying in ${INTERVAL}s... (${elapsed}s elapsed)"
        sleep $INTERVAL
        elapsed=$((elapsed + INTERVAL))
    done

    log "❌ Control Plane did NOT become healthy within ${MAX_WAIT}s! Manual intervention required."
    return 1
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
            update_kubeconfig
            if ! restart_and_verify_control_plane; then
                send_notification "🔴 FAILED" "Certificates renewed but Control Plane did NOT recover! Check logs at $(hostname):$LOG_FILE"
                exit 1
            fi
                                                                                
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
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
