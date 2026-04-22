#!/bin/bash
set -eo pipefail

GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m' # No Color

# Mock variables
MOCK_KUBEADM_OUTPUT=""
MOCK_KUBEADM_EXIT_CODE=0
MOCK_CURL_OUTPUT="HTTP_CODE:200"
MOCK_CURL_EXIT_CODE=0
MOCK_KUBECTL_OUTPUT=""
MOCK_CRICTL_OUTPUT=""

# --- MOCK FUNCTIONS ---
kubeadm() {
    echo "$MOCK_KUBEADM_OUTPUT"
    return $MOCK_KUBEADM_EXIT_CODE
}

curl() {
    echo "$MOCK_CURL_OUTPUT"
    return $MOCK_CURL_EXIT_CODE
}

kubectl() {
    echo "$MOCK_KUBECTL_OUTPUT"
    return 0
}

crictl() {
    echo "$MOCK_CRICTL_OUTPUT"
    return 0
}

chown() { return 0; }
cp() { return 0; }
hostname() { echo "test-host"; }

# Source the target script
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../k8s-cert-renew.sh"

# Override LOG_FILE to avoid permission denied on /var/log
LOG_FILE="/tmp/test_k8s_cert_renewal.log"

# Helper to run tests safely
run_test() {
    local test_name=$1
    echo -n "Running $test_name... "
    
    # Run test in subshell to trap errors and prevent `set -e` from killing the main test runner
    if ( $test_name >/dev/null 2>&1 ); then
        echo -e "${GREEN}[PASS]${NC}"
    else
        echo -e "${RED}[FAIL]${NC}"
        # Run again without redirect to show the actual error output
        $test_name
        exit 1
    fi
}

# --- TESTS ---

test_expiration_under_60_days() {
    # The user's regex looks for <60d or <[0-5][0-9]d etc.
    MOCK_KUBEADM_OUTPUT="CERTIFICATE   EXPIRES   RESIDUAL TIME
admin.conf    Mar 12, 2026   <50d"
    
    # Temporarily disable set -e because check_expiration might return 1 which kills the subshell early
    set +e
    check_expiration
    local ret=$?
    set -e
    
    if [ $ret -ne 0 ]; then
        echo "Expected check_expiration to return 0, got $ret"
        return 1
    fi
}

test_expiration_over_60_days() {
    MOCK_KUBEADM_OUTPUT="CERTIFICATE   EXPIRES   RESIDUAL TIME
admin.conf    Mar 12, 2026   300d"
    
    set +e
    check_expiration
    local ret=$?
    set -e
    
    if [ $ret -ne 1 ]; then
        echo "Expected check_expiration to return 1, got $ret"
        return 1
    fi
}

test_telegram_retry_logic() {
    # Subshells (response=$(curl ...)) cannot mutate parent variables
    # We use a temporary file to keep count
    echo "0" > /tmp/curl_count
    
    # Overwrite curl just for this test
    curl() {
        local count=$(cat /tmp/curl_count)
        count=$((count + 1))
        echo "$count" > /tmp/curl_count
        
        if [ $count -lt 3 ]; then
            echo "HTTP_CODE:500"
            return 0
        else
            echo "HTTP_CODE:200"
            return 0
        fi
    }
    
    # Mock sleep to make test fast
    sleep() { return 0; }
    
    # Setup test env variables required by send_notification
    TELEGRAM_BOT_TOKEN="mock_token"
    TELEGRAM_CHAT_ID="mock_chat_id"
    
    send_notification "INFO" "Test Message"
    
    local final_count=$(cat /tmp/curl_count)
    if [ "$final_count" -ne 3 ]; then
        echo "Expected curl to be called 3 times due to retries, but was called $final_count times"
        return 1
    fi
}

test_force_renewal_flag() {
    # Mock heavy functions to prevent actual execution and loops
    renew_certificates() { return 0; }
    update_kubeconfig() { return 0; }
    restart_and_verify_control_plane() { return 0; }
    send_notification() { return 0; }
    
    # check_expiration returns 1 (no renewal needed)
    check_expiration() { return 1; }
    
    # In a subshell to catch exit 0 from main
    set +e
    (
        main --force >/dev/null 2>&1
    )
    local ret=$?
    set -e
    
    # main ends with exit 0 on success
    if [ $ret -ne 0 ]; then
        echo "Expected main --force to exit with 0, got $ret"
        return 1
    fi
}

# --- RUNNER ---
echo "Starting k8s-cert-renew.sh test suite..."
run_test test_expiration_under_60_days
run_test test_expiration_over_60_days
run_test test_telegram_retry_logic
run_test test_force_renewal_flag
echo -e "${GREEN}All tests passed!${NC}"
