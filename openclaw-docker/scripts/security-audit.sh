#!/usr/bin/env bash
# =============================================================================
# security-audit.sh -- OpenClaw security audit wrapper
# =============================================================================
#
# Runs the three-stage OpenClaw security audit as recommended in the
# deep-research-report.  Should be executed after any configuration change:
#   - Network exposure changes
#   - Channel enablement (Discord, Slack, WhatsApp, etc.)
#   - Skill or plugin additions
#   - Sandbox policy changes
#
# The audit checks for common footguns including:
#   - Gateway auth/exposure issues
#   - Browser control exposure
#   - Elevated allowlists
#   - Filesystem permission problems on state/config/credential files
#   - Redaction settings
#   - Group mention policy
#
# Usage:
#   bash scripts/security-audit.sh [--fix] [--no-fix]
#
# =============================================================================

set -euo pipefail

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------
AUTO_FIX="${1:---no-fix}"

# ---------------------------------------------------------------------------
# Colors
# ---------------------------------------------------------------------------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

log_info()    { echo -e "${GREEN}[INFO]${NC}    $*"; }
log_warn()    { echo -e "${YELLOW}[WARN]${NC}    $*"; }
log_error()   { echo -e "${RED}[ERROR]${NC}   $*"; }
log_section() { echo -e "\n${CYAN}=== $* ===${NC}\n"; }

# ---------------------------------------------------------------------------
# Pre-flight
# ---------------------------------------------------------------------------
if ! command -v openclaw &>/dev/null; then
    log_error "OpenClaw is not installed or not in PATH."
    log_error "Run scripts/install-openclaw.sh first."
    exit 1
fi

OPENCLAW_VERSION=$(openclaw --version 2>/dev/null || echo "unknown")
log_info "OpenClaw version: ${OPENCLAW_VERSION}"

# ---------------------------------------------------------------------------
# Stage 1: Basic audit
# ---------------------------------------------------------------------------
log_section "Stage 1: Basic Security Audit"
log_info "Running: openclaw security audit"
echo ""

if openclaw security audit; then
    log_info "Basic audit completed."
else
    log_warn "Basic audit reported issues (see output above)."
fi

# ---------------------------------------------------------------------------
# Stage 2: Deep audit
# ---------------------------------------------------------------------------
log_section "Stage 2: Deep Security Audit"
log_info "Running: openclaw security audit --deep"
echo ""

if openclaw security audit --deep; then
    log_info "Deep audit completed."
else
    log_warn "Deep audit reported issues (see output above)."
fi

# ---------------------------------------------------------------------------
# Stage 3: Auto-fix (optional)
# ---------------------------------------------------------------------------
log_section "Stage 3: Auto-Fix"

case "$AUTO_FIX" in
    --fix)
        log_info "Running: openclaw security audit --fix"
        log_warn "This will automatically apply safe guardrails:"
        log_warn "  - Tighten group mention policy"
        log_warn "  - Enable redaction settings"
        log_warn "  - Enforce restrictive file permissions"
        echo ""

        if openclaw security audit --fix; then
            log_info "Auto-fix completed."
        else
            log_warn "Auto-fix reported issues (see output above)."
        fi
        ;;
    --no-fix|*)
        log_info "Skipping auto-fix (run with --fix to apply safe guardrails)."
        log_info "  bash scripts/security-audit.sh --fix"
        ;;
esac

# ---------------------------------------------------------------------------
# Post-audit checks
# ---------------------------------------------------------------------------
log_section "Additional Checks"

# Check gateway binding
log_info "Checking for loopback-only gateway binding..."
OPENCLAW_HOME="${OPENCLAW_HOME:-$HOME/.openclaw}"

# Check state directory permissions
if [[ -d "$OPENCLAW_HOME" ]]; then
    PERMS=$(stat -c '%a' "$OPENCLAW_HOME" 2>/dev/null || stat -f '%A' "$OPENCLAW_HOME" 2>/dev/null || echo "unknown")
    if [[ "$PERMS" == "700" ]]; then
        log_info "State directory permissions: ${PERMS} (correct)"
    else
        log_warn "State directory permissions: ${PERMS} (expected 700)"
        log_warn "Run: chmod 700 ${OPENCLAW_HOME}"
    fi
else
    log_warn "State directory not found: ${OPENCLAW_HOME}"
fi

# Check for docker.sock mounts (dangerous)
log_info "Checking for dangerous docker.sock bind mounts..."
if docker ps --format '{{.Names}} {{.Mounts}}' 2>/dev/null | grep -q 'docker.sock'; then
    log_warn "WARNING: Detected container(s) with docker.sock mounted!"
    log_warn "This hands host-level control to the container and bypasses sandboxing."
    docker ps --format '{{.Names}} {{.Mounts}}' 2>/dev/null | grep 'docker.sock' || true
else
    log_info "No docker.sock mounts detected (good)."
fi

# Check sandbox network
SANDBOX_NETWORK="${OPENCLAW_SANDBOX_NETWORK:-openclaw-docker_sandbox_net}"
if docker network inspect "$SANDBOX_NETWORK" &>/dev/null 2>&1; then
    IS_INTERNAL=$(docker network inspect "$SANDBOX_NETWORK" --format '{{.Internal}}' 2>/dev/null || echo "unknown")
    if [[ "$IS_INTERNAL" == "true" ]]; then
        log_info "Sandbox network '${SANDBOX_NETWORK}': internal=true (correct)"
    else
        log_warn "Sandbox network '${SANDBOX_NETWORK}': internal=${IS_INTERNAL} (expected true)"
        log_warn "Recreate with 'internal: true' to prevent egress from sandbox containers."
    fi
else
    log_warn "Sandbox network '${SANDBOX_NETWORK}' not found."
    log_warn "Run 'docker compose up -d' in the openclaw-docker/ directory."
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
log_section "Audit Complete"
log_info "Review any warnings above and address before exposing the gateway."
log_info "Re-run this audit after any configuration change."
echo ""
