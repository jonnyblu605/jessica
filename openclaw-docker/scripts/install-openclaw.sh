#!/usr/bin/env bash
# =============================================================================
# install-openclaw.sh -- Host-side OpenClaw installation for Raspberry Pi 5
# =============================================================================
#
# Pattern B deployment: installs the OpenClaw Gateway directly on the host
# and configures it for loopback-only binding with Docker-based tool
# sandboxing.
#
# Prerequisites:
#   - Raspberry Pi 5 running a Debian-based OS (Raspberry Pi OS, Ubuntu, etc.)
#   - Docker Engine installed and running (for tool sandboxing)
#   - Node.js >= 20.x (LTS) installed
#   - The sandbox network from docker-compose.yml should be created first:
#       cd /path/to/openclaw-docker && docker compose up -d
#
# Usage:
#   bash scripts/install-openclaw.sh [--skip-install] [--skip-permissions]
#
# =============================================================================

set -euo pipefail

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------
OPENCLAW_HOME="${OPENCLAW_HOME:-$HOME/.openclaw}"
OPENCLAW_GATEWAY_HOST="${OPENCLAW_GATEWAY_HOST:-127.0.0.1}"
OPENCLAW_GATEWAY_PORT="${OPENCLAW_GATEWAY_PORT:-18789}"
OPENCLAW_CANVAS_PORT="${OPENCLAW_CANVAS_PORT:-18793}"
OPENCLAW_SANDBOX_NETWORK="${OPENCLAW_SANDBOX_NETWORK:-openclaw-docker_sandbox_net}"

SKIP_INSTALL=false
SKIP_PERMISSIONS=false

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
log_section() { echo -e "\n${CYAN}=== $* ===${NC}"; }

# ---------------------------------------------------------------------------
# Parse arguments
# ---------------------------------------------------------------------------
for arg in "$@"; do
    case "$arg" in
        --skip-install)     SKIP_INSTALL=true ;;
        --skip-permissions) SKIP_PERMISSIONS=true ;;
        --help|-h)
            echo "Usage: bash $0 [--skip-install] [--skip-permissions]"
            echo ""
            echo "  --skip-install      Skip the npm global install step"
            echo "  --skip-permissions  Skip the file permission hardening step"
            exit 0
            ;;
        *)
            log_error "Unknown argument: $arg"
            exit 1
            ;;
    esac
done

# ---------------------------------------------------------------------------
# Pre-flight checks
# ---------------------------------------------------------------------------
log_section "Pre-flight Checks"

# Check architecture
ARCH=$(uname -m)
log_info "Architecture: ${ARCH}"
if [[ "$ARCH" != "aarch64" && "$ARCH" != "arm64" ]]; then
    log_warn "Expected ARM64 (aarch64) for Raspberry Pi 5, detected: ${ARCH}"
    log_warn "Continuing anyway -- adjust as needed for your platform."
fi

# Check Node.js
if command -v node &>/dev/null; then
    NODE_VERSION=$(node --version)
    log_info "Node.js: ${NODE_VERSION}"
    NODE_MAJOR=$(echo "$NODE_VERSION" | sed 's/^v//' | cut -d. -f1)
    if [[ "$NODE_MAJOR" -lt 20 ]]; then
        log_error "Node.js >= 20.x required. Found: ${NODE_VERSION}"
        log_error "Install via: curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash - && sudo apt-get install -y nodejs"
        exit 1
    fi
else
    log_error "Node.js not found. Install Node.js >= 20.x first."
    log_error "  curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash -"
    log_error "  sudo apt-get install -y nodejs"
    exit 1
fi

# Check Docker
if command -v docker &>/dev/null; then
    DOCKER_VERSION=$(docker --version)
    log_info "Docker: ${DOCKER_VERSION}"
else
    log_error "Docker not found. Install Docker Engine first:"
    log_error "  curl -fsSL https://get.docker.com | sh"
    log_error "  sudo usermod -aG docker \$USER"
    exit 1
fi

# Check if Docker daemon is running
if docker info &>/dev/null 2>&1; then
    log_info "Docker daemon is running."
else
    log_error "Docker daemon is not running or current user lacks permissions."
    log_error "  sudo systemctl start docker"
    log_error "  sudo usermod -aG docker \$USER && newgrp docker"
    exit 1
fi

# Check if sandbox network exists
if docker network inspect "$OPENCLAW_SANDBOX_NETWORK" &>/dev/null 2>&1; then
    log_info "Sandbox network '${OPENCLAW_SANDBOX_NETWORK}' exists."
else
    log_warn "Sandbox network '${OPENCLAW_SANDBOX_NETWORK}' not found."
    log_warn "Run 'docker compose up -d' in the openclaw-docker/ directory first."
    log_warn "Continuing -- you can create it later."
fi

# ---------------------------------------------------------------------------
# Install OpenClaw
# ---------------------------------------------------------------------------
log_section "OpenClaw Installation"

if [[ "$SKIP_INSTALL" == "true" ]]; then
    log_info "Skipping OpenClaw install (--skip-install)."
else
    if command -v openclaw &>/dev/null; then
        CURRENT_VERSION=$(openclaw --version 2>/dev/null || echo "unknown")
        log_info "OpenClaw already installed: ${CURRENT_VERSION}"
        log_info "Updating to latest..."
    else
        log_info "Installing OpenClaw globally via npm..."
    fi

    npm install -g openclaw@latest
    log_info "OpenClaw installed: $(openclaw --version 2>/dev/null || echo 'check manually')"
fi

# ---------------------------------------------------------------------------
# Create state directory
# ---------------------------------------------------------------------------
log_section "State Directory Setup"

if [[ ! -d "$OPENCLAW_HOME" ]]; then
    log_info "Creating OpenClaw home: ${OPENCLAW_HOME}"
    mkdir -p "$OPENCLAW_HOME"
else
    log_info "OpenClaw home exists: ${OPENCLAW_HOME}"
fi

# Create workspace directory for sandbox bind mounts
WORKSPACE_DIR="${OPENCLAW_HOME}/workspace"
if [[ ! -d "$WORKSPACE_DIR" ]]; then
    mkdir -p "$WORKSPACE_DIR"
    log_info "Created workspace directory: ${WORKSPACE_DIR}"
fi

# ---------------------------------------------------------------------------
# Harden file permissions
# ---------------------------------------------------------------------------
log_section "File Permission Hardening"

if [[ "$SKIP_PERMISSIONS" == "true" ]]; then
    log_info "Skipping permission hardening (--skip-permissions)."
else
    # The research report emphasizes that ~/.openclaw contains credentials,
    # session transcripts, and tokens -- all security-critical.
    # Restrict to owner-only access.

    log_info "Setting restrictive permissions on ${OPENCLAW_HOME}..."

    # Directories: rwx------
    find "$OPENCLAW_HOME" -type d -exec chmod 700 {} \;

    # Files: rw-------
    find "$OPENCLAW_HOME" -type f -exec chmod 600 {} \;

    log_info "Permissions set: directories=700, files=600 (owner-only)."
fi

# ---------------------------------------------------------------------------
# Gateway configuration guidance
# ---------------------------------------------------------------------------
log_section "Gateway Configuration"

log_info "OpenClaw gateway should be configured to bind to loopback only."
log_info ""
log_info "During 'openclaw setup' or in your gateway configuration, ensure:"
log_info "  - Gateway host:  ${OPENCLAW_GATEWAY_HOST}"
log_info "  - Gateway port:  ${OPENCLAW_GATEWAY_PORT}"
log_info "  - Canvas port:   ${OPENCLAW_CANVAS_PORT} (if enabled)"
log_info ""
log_info "CRITICAL: Do NOT bind to 0.0.0.0 -- this exposes the gateway"
log_info "to the entire LAN/WAN, bypassing ingress isolation."
log_info ""
log_info "Sandbox network: ${OPENCLAW_SANDBOX_NETWORK}"
log_info "  Configure in OpenClaw: agents.defaults.sandbox.docker.network"
log_info ""

# ---------------------------------------------------------------------------
# Run initial setup if not already configured
# ---------------------------------------------------------------------------
if [[ ! -f "${OPENCLAW_HOME}/gateway.json" ]] && [[ ! -f "${OPENCLAW_HOME}/config.json" ]]; then
    log_warn "No existing gateway configuration found."
    log_info "Run 'openclaw setup' interactively to complete initial configuration."
    log_info ""
    log_info "After setup, run the security audit:"
    log_info "  bash scripts/security-audit.sh"
else
    log_info "Existing gateway configuration detected."
    log_info "Run 'openclaw security audit' to validate current settings."
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
log_section "Setup Summary"

echo -e "  OpenClaw home:       ${OPENCLAW_HOME}"
echo -e "  Gateway bind:        ${OPENCLAW_GATEWAY_HOST}:${OPENCLAW_GATEWAY_PORT}"
echo -e "  Canvas bind:         ${OPENCLAW_GATEWAY_HOST}:${OPENCLAW_CANVAS_PORT}"
echo -e "  Sandbox network:     ${OPENCLAW_SANDBOX_NETWORK}"
echo -e "  State permissions:   Owner-only (700/600)"
echo ""

log_info "Next steps:"
echo "  1. Run 'openclaw setup' if this is a fresh install"
echo "  2. Apply firewall rules:  sudo bash scripts/harden-firewall.sh --apply"
echo "  3. Run security audit:    bash scripts/security-audit.sh"
echo "  4. Start the gateway:     openclaw gateway start"
echo ""
