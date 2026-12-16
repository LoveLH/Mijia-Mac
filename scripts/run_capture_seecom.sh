#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CA_CERT="${HOME}/.config/homepulse/capture_certs/homepulse_capture_ca.crt"
NET_SVC="Wi-Fi"
ORIG_HOST="127.0.0.1"
ORIG_PORT="7897"
PROXY_CHANGED=0
CA_ADDED=0

cleanup() {
    if [[ "${PROXY_CHANGED}" == "1" ]]; then
        networksetup -setsecurewebproxy "${NET_SVC}" "${ORIG_HOST}" "${ORIG_PORT}" 2>/dev/null || true
        networksetup -setwebproxy "${NET_SVC}" "${ORIG_HOST}" "${ORIG_PORT}" 2>/dev/null || true
        networksetup -setsocksfirewallproxy "${NET_SVC}" "${ORIG_HOST}" "${ORIG_PORT}" 2>/dev/null || true
        networksetup -setsocksfirewallproxystate "${NET_SVC}" on 2>/dev/null || true
        echo "[CLEANUP] Restored ${NET_SVC} HTTP/HTTPS/SOCKS proxy -> ${ORIG_HOST}:${ORIG_PORT}"
    fi
    if [[ "${CA_ADDED}" == "1" ]]; then
        security delete-certificate -c "HomePulse Local Capture CA" "${HOME}/Library/Keychains/login.keychain-db" 2>/dev/null || true
        echo "[CLEANUP] Removed temporary HomePulse Local Capture CA from login keychain"
    fi
    rm -rf "${HOME}/.config/homepulse/capture_certs" 2>/dev/null || true
}
trap cleanup EXIT

python3 "${SCRIPT_DIR}/capture_seecom_token.py" --init-cert-only

echo "[1/3] Requesting macOS user approval to temporarily trust HomePulse Local Capture CA..."
security add-trusted-cert -r trustRoot -k "${HOME}/Library/Keychains/login.keychain-db" "${CA_CERT}"
CA_ADDED=1

echo "[2/3] Temporarily routing ${NET_SVC} HTTP/HTTPS -> 127.0.0.1:8899 (pausing SOCKS5, tunneling other domains to ${ORIG_HOST}:${ORIG_PORT})..."
networksetup -setsocksfirewallproxystate "${NET_SVC}" off
networksetup -setsecurewebproxy "${NET_SVC}" 127.0.0.1 8899
networksetup -setwebproxy "${NET_SVC}" 127.0.0.1 8899
PROXY_CHANGED=1

echo "[3/3] READY_FOR_WECHAT_REFRESH — waiting up to 120s for uapp.seecom.com.cn request..."
CAPTURE_TIMEOUT_SEC=120 python3 "${SCRIPT_DIR}/capture_seecom_token.py"
