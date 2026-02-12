# OpenClaw Docker Setup -- Raspberry Pi 5

Secure deployment of OpenClaw on a Raspberry Pi 5 using **Pattern B**: the
Gateway runs directly on the host, while tool execution (filesystem, shell,
browser automation) is isolated in Docker sandbox containers with no network
egress. Remote access is provided through a dedicated Twingate connector
running on the Pi itself -- no public ports are exposed.

This project implements the recommendations from `deep-research-report.md`.

---

## Architecture

```
Remote operator device
  +-- Twingate Client (authenticated)
       +-- (P2P / relay, outbound-only negotiation)
            |
            v
  Raspberry Pi 5
  +------------------------------------------+
  | docker-compose.yml                       |
  |   twingate-connector (network_mode:host) |
  +------------------------------------------+
            |
            +-- (loopback) --> OpenClaw Gateway (host process, 127.0.0.1:18789)
                                  |
                                  +-- tool execution --> sandbox container
                                  |                      (sandbox_net, internal, no egress)
                                  +-- model/channel APIs --> outbound (host, filtered)
```

**Key properties:**

- Gateway binds to `127.0.0.1` only -- invisible to LAN/WAN
- DOCKER-USER iptables rules provide fail-closed ingress even if Docker
  accidentally publishes a port to `0.0.0.0`
- Sandbox containers run on a Docker `internal: true` network with no
  default route -- tool execution cannot reach the internet or LAN
- Twingate Connector runs on the Pi itself (in this compose file) with
  `network_mode: host` so it can reach loopback-bound services
- This is a separate connector from the homelab -- each host gets its own
  connector and tokens via the Twingate Admin console

## Project Structure

```
openclaw-docker/
  docker-compose.yml          Twingate connector + sandbox network + anchor
  .env.example                Template for secrets and configuration
  .gitignore                  Excludes .env files and state directories
  scripts/
    install-openclaw.sh       Host-side installation, binding, permissions
    harden-firewall.sh        DOCKER-USER iptables rules (fail-closed)
    security-audit.sh         Wrapper for openclaw security audit workflow
  configs/
    openclaw-sandbox.yml      Reference config for sandbox/tool policy
  README.md                   This file
```

## Prerequisites

| Requirement        | Details                                                       |
|--------------------|---------------------------------------------------------------|
| Hardware           | Raspberry Pi 5 (8 GB recommended) with active cooling        |
| OS                 | Raspberry Pi OS, Debian, or Ubuntu Server (ARM64 / aarch64)  |
| Docker Engine      | Installed and running (`curl -fsSL https://get.docker.com \| sh`) |
| Node.js            | >= 20.x LTS (`nodesource` or `nvm`)                          |
| Twingate Account   | Connector tokens generated in Twingate Admin for this Pi      |
| Storage            | SSD recommended for state/logs (reduces SD card wear)         |
| Power              | 5V/5A USB-C supply for reliable sustained operation           |

## Quick Start

### 1. Clone / navigate to this directory

```bash
cd jessica/openclaw-docker
```

### 2. Set up environment variables

```bash
cp .env.example .env
# Edit .env -- fill in Twingate tokens, API keys, and network interface
nano .env
```

You will need to generate a new Twingate connector in the Twingate Admin
console specifically for this Pi. The tokens are different from your
homelab connector.

### 3. Create the sandbox network

```bash
docker compose up -d
```

This starts the Twingate connector (for remote access to the Pi), creates
the `sandbox_net` internal Docker network, and starts a lightweight anchor
container that keeps the network alive.

### 4. Install OpenClaw on the host

```bash
bash scripts/install-openclaw.sh
```

The script:
- Validates prerequisites (Node.js >= 20, Docker, ARM64)
- Installs OpenClaw globally via npm
- Creates and hardens the `~/.openclaw` state directory (permissions 700/600)
- Provides guidance for gateway configuration

### 5. Complete OpenClaw setup

```bash
openclaw setup
```

During setup, ensure:
- Gateway binds to `127.0.0.1` (NOT `0.0.0.0`)
- Tool sandboxing is enabled
- DM pairing and allowlists are configured

Refer to `configs/openclaw-sandbox.yml` for the full recommended settings.

### 6. Apply firewall hardening

```bash
sudo bash scripts/harden-firewall.sh --apply
```

This installs DOCKER-USER iptables rules that:
- Allow established/related connections
- Allow loopback traffic
- Drop all NEW inbound from the external interface

To persist across reboots:

```bash
sudo apt-get install -y iptables-persistent
sudo netfilter-persistent save
```

### 7. Run the security audit

```bash
bash scripts/security-audit.sh --fix
```

Run this after every configuration change.

### 8. Start the gateway

```bash
openclaw gateway start
```

Access the Control UI at `http://127.0.0.1:18789/` via your Twingate
client connection.

## Security Controls

This deployment maps controls to the threat model from the research report:

| Threat                      | Mitigation                                                   |
|-----------------------------|--------------------------------------------------------------|
| Open gateway exposure       | Loopback binding + DOCKER-USER fail-closed                   |
| Prompt injection/tool misuse| DM pairing/allowlists + sandbox isolation (internal network) |
| Malicious skills/plugins    | Explicit allowlist, pin versions, inspect code               |
| Data exfiltration           | `internal: true` network removes sandbox egress              |
| Container escape            | `cap_drop: ALL`, `no-new-privileges`, seccomp, pids_limit    |
| Identity bypass             | `gateway.trustedProxies` configuration                       |

## Important Warnings

**Do NOT mount `docker.sock` into any sandbox container.** This hands
host-level control to the container and completely bypasses sandboxing.

**Do NOT bind the gateway to `0.0.0.0`.** Even with firewall rules, defense
in depth means the gateway should never listen beyond loopback.

**Treat `~/.openclaw` as sensitive.** It contains credentials, channel tokens,
and session transcripts that may include tool output and file contents.

**Review skills/plugins as code.** OpenClaw uses npm for plugin installation
and lifecycle scripts may execute arbitrary code during install.

## Firewall Management

```bash
# Show current DOCKER-USER rules
sudo bash scripts/harden-firewall.sh --status

# Apply hardening rules
sudo bash scripts/harden-firewall.sh --apply

# Remove rules (restore Docker defaults -- use with caution)
sudo bash scripts/harden-firewall.sh --remove
```

To allow a trusted admin CIDR through the firewall:

```bash
export FIREWALL_ADMIN_CIDR="192.168.86.0/24"
sudo -E bash scripts/harden-firewall.sh --apply
```

## Deferred / Future Work

- **Observability stack**: Prometheus Node Exporter, cAdvisor, Grafana Loki,
  Falco -- can be added via the `observability` compose profile (scaffolded
  as comments in `docker-compose.yml`)
- **CI/CD pipeline**: ARM64 image builds with Cosign signing, Syft SBOM
  generation, and Trivy vulnerability scanning
- **Rootless Docker evaluation**: complications with `network_mode: host`
  (used by Twingate connector) make rootful the pragmatic choice for now

## References

- `deep-research-report.md` -- full security analysis and architecture rationale
- OpenClaw documentation: Security, Sandboxing, Docker install, Gateway Runbook
- Docker documentation: DOCKER-USER chain, internal networks, seccomp/AppArmor
- Twingate documentation: Connector deployment, endpoint requirements
