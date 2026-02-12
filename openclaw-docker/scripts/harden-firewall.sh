#!/usr/bin/env bash
# =============================================================================
# harden-firewall.sh -- DOCKER-USER iptables rules for OpenClaw on Pi 5
# =============================================================================
#
# Implements the "fail-closed ingress" pattern from the deep-research-report:
#   - Allow established/related connections (conntrack)
#   - Allow loopback traffic (for local-only published ports)
#   - Optionally allow traffic from a trusted admin CIDR
#   - Drop all NEW inbound from the external interface to published ports
#
# Docker note: packets traverse DOCKER-USER *after* DNAT, so matching the
# original destination requires conntrack extensions.  This script uses
# conntrack state matching as recommended by Docker documentation.
#
# Usage:
#   sudo bash scripts/harden-firewall.sh [--apply] [--remove] [--status]
#
# Environment / configuration:
#   FIREWALL_EXTERNAL_IFACE  - external network interface (default: eth0)
#   FIREWALL_ADMIN_CIDR      - optional trusted CIDR to allow (e.g., 192.168.50.0/24)
#
# =============================================================================

set -euo pipefail

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------
EXTERNAL_IFACE="${FIREWALL_EXTERNAL_IFACE:-eth0}"
ADMIN_CIDR="${FIREWALL_ADMIN_CIDR:-}"

# ---------------------------------------------------------------------------
# Colors for output
# ---------------------------------------------------------------------------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

log_info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*"; }

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
require_root() {
    if [[ $EUID -ne 0 ]]; then
        log_error "This script must be run as root (sudo)."
        exit 1
    fi
}

check_iptables() {
    if ! command -v iptables &>/dev/null; then
        log_error "iptables not found. Install it first:"
        log_error "  sudo apt-get install -y iptables"
        exit 1
    fi
}

# ---------------------------------------------------------------------------
# Show current DOCKER-USER rules
# ---------------------------------------------------------------------------
show_status() {
    log_info "Current DOCKER-USER chain rules:"
    echo "---"
    iptables -L DOCKER-USER -v -n --line-numbers 2>/dev/null || \
        log_warn "DOCKER-USER chain does not exist yet (Docker may not be running)."
    echo "---"
}

# ---------------------------------------------------------------------------
# Apply hardening rules
# ---------------------------------------------------------------------------
apply_rules() {
    log_info "Applying DOCKER-USER firewall hardening..."
    log_info "External interface: ${EXTERNAL_IFACE}"
    if [[ -n "$ADMIN_CIDR" ]]; then
        log_info "Admin CIDR allowlist: ${ADMIN_CIDR}"
    fi

    # 1) Ensure DOCKER-USER chain exists (Docker creates it, but safe to run)
    iptables -N DOCKER-USER 2>/dev/null || true

    # 2) Flush existing DOCKER-USER rules to apply a clean set
    #    (preserves Docker's own RETURN rule which is re-added below)
    iptables -F DOCKER-USER

    # 3) Allow established and related connections (critical for return traffic)
    iptables -A DOCKER-USER \
        -m conntrack --ctstate RELATED,ESTABLISHED \
        -j RETURN
    log_info "  [+] Allow RELATED,ESTABLISHED connections"

    # 4) Allow all loopback traffic (local-only published ports)
    iptables -A DOCKER-USER \
        -i lo \
        -j RETURN
    log_info "  [+] Allow loopback (lo) traffic"

    # 5) Optional: allow from a trusted admin CIDR
    if [[ -n "$ADMIN_CIDR" ]]; then
        iptables -A DOCKER-USER \
            -i "$EXTERNAL_IFACE" \
            -s "$ADMIN_CIDR" \
            -j RETURN
        log_info "  [+] Allow from admin CIDR: ${ADMIN_CIDR}"
    fi

    # 6) Drop all NEW inbound from the external interface to published ports
    iptables -A DOCKER-USER \
        -i "$EXTERNAL_IFACE" \
        -m conntrack --ctstate NEW \
        -j DROP
    log_info "  [+] DROP new inbound from ${EXTERNAL_IFACE}"

    # 7) Default RETURN for anything else (Docker expects this as the last rule)
    iptables -A DOCKER-USER -j RETURN
    log_info "  [+] Default RETURN (Docker passthrough)"

    log_info "Firewall hardening applied successfully."
    echo ""
    show_status
}

# ---------------------------------------------------------------------------
# Remove hardening rules (restore Docker default passthrough)
# ---------------------------------------------------------------------------
remove_rules() {
    log_warn "Removing custom DOCKER-USER rules (restoring Docker defaults)..."

    iptables -F DOCKER-USER 2>/dev/null || true
    iptables -A DOCKER-USER -j RETURN 2>/dev/null || true

    log_info "DOCKER-USER chain reset to default passthrough."
    echo ""
    show_status
}

# ---------------------------------------------------------------------------
# Persistence helper (informational)
# ---------------------------------------------------------------------------
show_persistence_hint() {
    echo ""
    log_info "To make these rules persist across reboots, consider:"
    echo "  1) Install iptables-persistent:"
    echo "       sudo apt-get install -y iptables-persistent"
    echo "       sudo netfilter-persistent save"
    echo ""
    echo "  2) Or add this script to a systemd unit or /etc/rc.local:"
    echo "       sudo bash $(realpath "$0") --apply"
    echo ""
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
main() {
    local action="${1:---status}"

    require_root
    check_iptables

    case "$action" in
        --apply)
            apply_rules
            show_persistence_hint
            ;;
        --remove)
            remove_rules
            ;;
        --status)
            show_status
            ;;
        *)
            echo "Usage: sudo bash $0 [--apply] [--remove] [--status]"
            echo ""
            echo "  --apply   Apply DOCKER-USER hardening rules"
            echo "  --remove  Remove custom rules (restore Docker defaults)"
            echo "  --status  Show current DOCKER-USER chain (default)"
            exit 1
            ;;
    esac
}

main "$@"
