# Secure Layered Agentic Systems with OpenClaw on Raspberry Pi 5

## Assumptions, variables, and prioritized sources

This report is written against a target platform of a Raspberry Pi 5 (8GB) running Linux, hosting OpenClaw in an ARM64 Docker container, with inbound “ingress” exposure blocked/filtered as a deliberate isolation layer, and remote administration performed through Twingate (no public port-forwarding). citeturn20view0turn3search1turn15view0

Several deployment variables materially change the risk profile and the best hardening approach:

- **OS distribution and kernel**: e.g., Raspberry Pi OS (Debian-based), Debian, Ubuntu Server. Kernel configuration affects eBPF tooling, AppArmor availability, and cgroup v2 behavior. citeturn20view0turn4search30turn7search3turn16view1  
- **OpenClaw version and enabled features**: OpenClaw has explicit controls for gateway binding, auth, device pairing, DM/group allowlists, sandboxing, plugin loading, and a built-in `openclaw security audit` workflow; the exact defaults and knobs can shift between releases. citeturn13view0turn10view1turn15view0  
- **Agent workload**: “chat-only” vs. “tool-using” (filesystem/shell/browser) vs. “multi-agent routing” and automation. Tool access dominates blast radius. citeturn13view0turn10view0turn14view0  
- **Network adjacency**: Is the Pi on a trusted VLAN, a mixed home LAN, or a semi-hostile network? This affects whether LAN ingress must be treated as adversarial. citeturn3search4turn13view0  

### Source prioritization
The most reliable sources for this design are, in descending priority:

| Priority | Source class | Why it matters for this design |
|---|---|---|
| Highest | OpenClaw official documentation (security, sandboxing, Docker, gateway runbook) | Defines the security model, recommended defaults (loopback binding, pairing/allowlists), ports, on-disk secret locations, and the semantics of sandboxing/tool policy. citeturn13view0turn14view0turn15view0turn10view1 |
| Highest | OpenClaw formal security models (TLA+) | Documents the project’s modeled claims and known high-risk surfaces such as gateway exposure and node execution pipelines. citeturn12view1 |
| High | Raspberry Pi official specs and benchmarking | Establishes Pi 5 CPU, I/O, crypto extensions, thermal/power envelope, and “real” performance deltas that drive tuning decisions. citeturn20view0turn22view0 |
| High | Docker official documentation (iptables/DOCKER-USER, internal networks, seccomp, AppArmor, rootless, multi-platform builds) | Determines what “ingress blocked” actually means with Docker NAT rules, and what hardening knobs are practical on ARM64. citeturn8search2turn8search10turn4search2turn4search3turn16view0turn4search0 |
| High | Twingate official docs (Connectors, firewall rules, Docker Compose, P2P behavior) | Defines the remote access path, outbound-only posture, required outbound ports, and recommended connector deployment patterns. citeturn3search2turn3search3turn3search1turn3search8 |
| Medium | Well-cited security community guidance (OWASP LLM Top 10; peer-reviewed agent security papers) | Provides modern agentic threat categories (prompt injection, excessive agency, supply chain) and empirical/benchmarked attack surfaces. citeturn2search14turn2search28turn2search22 |
| Medium | Incident reporting and vendor analysis (e.g., discovery of exposed instances; malicious “skills”) | Useful to prioritize mitigations (don’t expose gateway; treat skills/plugins as code execution), but should be corroborated against primary docs. citeturn0news37turn0news38turn0news39turn13view0 |

## Layered reference architectures for OpenClaw on Raspberry Pi 5

OpenClaw’s core “always-on” component is the Gateway service: it owns the control/event plane, sessions, and channel connections; it binds the WebSocket control plane to loopback (`127.0.0.1`) by default, multiplexing HTTP endpoints on the same port (default `18789`) and optionally a Canvas file server on `18793`. citeturn10view1turn12view0

Twingate’s model is “no inbound ports required”: Clients and Connectors establish outbound connectivity to Twingate infrastructure and negotiate peer-to-peer (or fall back to relays), so you can keep your Raspberry Pi behind a firewall without public exposure. citeturn3search1turn3search8

### Architecture patterns that satisfy “agent in Docker + ingress blocked + Twingate access”

#### Pattern A: Containerized OpenClaw Gateway + Twingate Connector on host networking
This matches your requirement most directly and keeps the OpenClaw UI/control plane loopback-only on the Pi host.

**Data flow diagram**
```text
Remote operator device
  └─ Twingate Client (authenticated)
       └─(P2P or relay, outbound-only negotiation)─> Twingate Connector (on Pi)
             └─(local access, no public ports)─> OpenClaw Gateway (Docker container)
                   └─ tools/models/channels outbound as allowed
```
Twingate peer-to-peer is designed to work without opening inbound ports to the public internet. citeturn3search1turn3search15

**Why this is attractive**
- Strong “no public exposure” posture if you bind OpenClaw to loopback and avoid publishing to `0.0.0.0`. OpenClaw explicitly recommends keeping the gateway loopback-only unless you’re sure you need otherwise. citeturn12view0turn13view0  
- Simple operational model: you remote in via Twingate to reach the Pi’s local-only services. citeturn3search8turn12view0  

**Key trade-off**
- If you also want OpenClaw’s *tool sandboxing* (tools executed inside Docker with “no network by default”), you must avoid giving the containerized gateway broad control of the host Docker daemon (e.g., mounting `/var/run/docker.sock`), because that effectively reintroduces host-level control. OpenClaw explicitly warns that binding `/var/run/docker.sock` “hands host control to the sandbox.” citeturn14view1  

#### Pattern B: Host-installed OpenClaw Gateway + Docker-based tool sandboxing (recommended by OpenClaw)
This is the pattern OpenClaw describes as “Gateway stays on the host; tool execution runs in an isolated sandbox when enabled,” which avoids Docker-out-of-Docker complexity. citeturn14view0turn15view0

If you can relax “agent in Docker” to “tools in Docker,” this can be the more security-preserving interpretation because tool execution is what typically creates “spicy” blast radius (filesystem, shell, browser automation). citeturn13view0turn14view0

### Recommended baseline configuration goals
OpenClaw’s own security guidance centers on “access control before intelligence”: restrict who can talk to the bot, scope where it can act, then assume models can be manipulated and design so manipulation has limited blast radius. citeturn13view0turn2search14turn2search28

In practice, for your Pi deployment, “secure baseline” means:

- Gateway **loopback-only** binding + authenticated Control UI access. citeturn10view1turn12view0turn13view0  
- DM pairing/allowlists and strict group mention policies so strangers cannot drive the agent. citeturn13view0  
- A **network layer** that prevents accidental exposure even if Docker publishes a port (DOCKER-USER chain / nftables equivalent). citeturn8search2turn8search10  
- Treat skills/plugins as “code execution”: only load explicitly trusted artifacts and pin versions; OpenClaw notes plugin installation uses npm and lifecycle scripts may execute code during install. citeturn13view0  

## Threat models for agentic systems and how to map controls to threats

OpenClaw’s “Threat Model” section is blunt: an AI assistant may execute shell commands, read/write files, access network services, and message contacts—so messaging surfaces become control planes unless gated. citeturn13view0

Modern agentic threat taxonomy (useful for systematic coverage) is well captured by the 2025 OWASP Top 10 for LLM Applications (prompt injection, sensitive data disclosure, supply chain vulnerabilities, improper output handling, excessive agency, etc.). citeturn2search14turn2search18

Academic work on “agent security” highlights both direct and indirect prompt injection and other agent-specific failure modes (e.g., memory poisoning, tool misuse). citeturn2search28turn2search22

### Practical threat model for your Raspberry Pi OpenClaw stack

**Adversaries**
1. **Internet-scale scanner / opportunistic attacker**: finds exposed ports and attempts auth bypass or default creds. Recent reporting describes large numbers of exposed OpenClaw instances and emphasizes the risks of open gateway exposure. citeturn0news37turn0news38turn13view0  
2. **Messaging-channel adversary**: untrusted party DMs or posts in a group chat, trying to socially engineer the agent to run tools or leak data. OpenClaw explicitly calls out that most failures are not “fancy exploits” but “someone messaged the bot and the bot did what they asked.” citeturn13view0  
3. **Supply-chain adversary**: malicious skills, plugins, or container images. CrowdStrike reported “malicious skills” (skills are effectively “code + instructions”) and OpenClaw warns that plugin installs are untrusted-code territory. citeturn0news39turn13view0  
4. **Local network adversary**: someone on the same LAN/VLAN accesses the gateway if it binds to LAN or is published broadly. OpenClaw’s formal model page treats “binding beyond loopback without auth” as increasing exposure and notes token/password blocks unauthorized attackers under model assumptions. citeturn12view1turn10view1  
5. **Compromised operator device**: attacker steals Twingate credentials/session or admin tokens and becomes an authorized actor. Twingate reduces network exposure but does not remove the need for least privilege and audit logging. citeturn3search8turn13view0  

**Assets to protect**
- OpenClaw credentials and channel tokens (WhatsApp creds, bot tokens, OAuth artifacts); OpenClaw documents on-disk locations and emphasizes permission hardening. citeturn13view0turn10view0  
- Session logs and transcripts stored on disk (`~/.openclaw/agents/.../sessions/*.jsonl`), which may contain sensitive data and tool outputs. citeturn13view0turn10view0  
- Host filesystem, secrets, SSH keys, and any mounted directories. OpenClaw cautions that bind mounts “bypass the sandbox filesystem” and that mounts like `docker.sock` are high risk. citeturn14view0turn14view1  

### Control mapping matrix
The following table maps key threats to layered mitigations that are feasible on a Pi 5 + Docker + Twingate design.

| Threat | Primary mitigation | Hardening layer(s) that enforce it |
|---|---|---|
| Open gateway exposure (public/LAN bind without auth) | Bind gateway to loopback; require token/password; use `openclaw security audit` to catch footguns | OpenClaw config + OpenClaw audit + Docker port binding + host firewall/DOCKER-USER citeturn10view1turn13view0turn8search2 |
| Prompt injection causing tool misuse | Pairing/allowlists; strict group mention rules; reduce tool permissions; sandbox tools where possible | OpenClaw DM/group policy + tool policy + sandboxing citeturn13view0turn14view0turn2search14turn2search28 |
| Malicious skills/plugins | Explicit allowlist; pin versions; inspect code; restrict who can write skill directories | OpenClaw plugin policy + filesystem permissions + CI supply-chain controls citeturn13view0turn5search1 |
| Data exfiltration to arbitrary hosts | Egress allowlisting (iptables/nftables/eBPF) + minimize network reach from sandbox | Host firewall + DOCKER-USER egress filters + Docker isolated networks citeturn8search2turn8search5turn8search0 |
| Container escape / daemon compromise | Drop Linux capabilities; no-new-privileges; seccomp/AppArmor; consider rootless where compatible | Docker runtime hardening (seccomp/AppArmor/rootless) citeturn4search2turn4search3turn16view0 |
| “Identity bypass” via reverse proxy headers | Configure trusted proxies if running behind proxy; don’t treat spoofed forwarded headers as localhost | OpenClaw `gateway.trustedProxies` + proxy config citeturn13view0 |
| Limited forensic visibility post-incident | Centralized logs + container/host metrics + runtime detection (Falco/Tetragon) | Observability stack + eBPF tooling optional citeturn6search3turn2search30turn6search0 |

## Network isolation and filtering patterns

Docker networking security is counterintuitive because Docker’s port publishing and NAT can divert traffic *before* host firewall frameworks like `ufw` see it, which can make “I blocked ingress” false unless you place rules correctly. citeturn8search10turn8search2

### Pattern comparison
| Pattern | Best for | Strengths | Weaknesses / caveats | Pi 5 practicality |
|---|---|---|---|---|
| iptables with DOCKER-USER chain | Classic Docker hosts | Docker explicitly documents DOCKER-USER as the correct place for custom filtering; supports conntrack matching for original IP/port | Operational complexity; must maintain rules as networks change | High: most common approach; well documented citeturn8search2 |
| nftables (native) | Modern distros, large rulesets | Atomic updates, sets/maps; central policy model | Docker’s behavior depends on backend and integration; you still must ensure Docker/NAT and your rules don’t conflict | Medium: works well if you’re disciplined, but Docker guidance focuses on iptables semantics citeturn2search26turn8search2 |
| Docker “internal” networks | Isolating internal-only components | `internal: true` / `--internal` removes default route and drops traffic to/from other networks | Doesn’t solve LAN exposure if you publish ports; may cause DNS timeout surprises for apps expecting external DNS | High: simple and effective for “no egress” sandboxes citeturn8search0turn8search5 |
| eBPF policy with Cilium | Kubernetes or advanced host policy | Identity-aware and L7-aware policies; kernel-level enforcement; optional DNS-based controls | Operational overhead; usually adopted with Kubernetes; learning curve | Medium: realistic if you choose k3s + Cilium; otherwise heavy citeturn2search13turn2search1 |
| eBPF runtime enforcement (Tetragon) | Runtime policy + deep observability | Can observe/enforce kernel-level actions with in-kernel filtering | Adds complexity; best integrated with Cilium/K8s | Medium: possible, but plan for operational load citeturn2search30 |

### Recommended “ingress blocked” posture for OpenClaw on Docker
OpenClaw already defaults to loopback binding for the Gateway WebSocket and recommends loopback + VPN/tunnel as the safest default. citeturn10view1turn12view0turn13view0

To make that “default safe” even in the presence of Docker/NAT, implement **two independent controls**:

1. **Bind/publish to loopback only** (so LAN/WAN cannot reach it even if firewall misbehaves).  
2. **Enforce DOCKER-USER ingress filtering** (so “accidental `0.0.0.0` publish” is still blocked). citeturn8search2turn8search10turn13view0

### iptables (DOCKER-USER) pattern snippets
Docker notes that packets traverse `DOCKER-USER` early, and recommends placing additional rules there. citeturn8search2

Below is a **defensive default**: drop any inbound traffic coming from the external interface to published container ports, while allowing established/related flows. Adapt interface names and allowlists as needed.

```bash
# 1) Ensure DOCKER-USER exists (Docker creates it; safe to run anyway)
iptables -N DOCKER-USER 2>/dev/null || true

# 2) Always allow established connections
iptables -C DOCKER-USER -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN 2>/dev/null || \
  iptables -I DOCKER-USER 1 -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN

# 3) Allow loopback access (for local-only published ports)
iptables -C DOCKER-USER -i lo -j RETURN 2>/dev/null || \
  iptables -I DOCKER-USER 2 -i lo -j RETURN

# 4) OPTIONAL: allow from a dedicated admin VLAN CIDR (example)
# iptables -I DOCKER-USER 3 -i eth0 -s 192.168.50.0/24 -j RETURN

# 5) Default: drop NEW inbound from your external interface to published ports
iptables -C DOCKER-USER -i eth0 -m conntrack --ctstate NEW -j DROP 2>/dev/null || \
  iptables -A DOCKER-USER -i eth0 -m conntrack --ctstate NEW -j DROP
```

Why `conntrack` matters: Docker documents that traffic has already undergone DNAT when it arrives at DOCKER-USER, and that matching original destination requires conntrack extensions. citeturn8search2

### Docker “internal” network pattern for sandbox-style isolation
Docker documents that an internal network has no default route to other networks and drops traffic to/from other networks (containers can still talk to each other). citeturn8search5

In Compose:

```yaml
networks:
  sandbox_net:
    driver: bridge
    internal: true
```

OpenClaw’s own tool sandboxing defaults to “no network” for sandbox containers and allows overriding via `agents.defaults.sandbox.docker.network`. citeturn14view0

## Twingate integration for zero-trust remote access

Twingate’s core operational security advantage for this scenario is that it does not require exposing inbound ports to the public internet: Clients and Connectors establish outbound authenticated connections and then negotiate peer-to-peer connectivity when possible (with relay fallback). citeturn3search1turn3search30

### Connector placement and minimal firewall requirements
Twingate states Connectors should “never be accessible from the public internet” and should reside behind a firewall within the private network of protected resources. citeturn3search8

However, Connectors do require outbound connectivity. Twingate’s Endpoint Requirements and Connector Best Practices document outbound TCP 443 and TCP 30000–31000 (relay fallback), and broad outbound UDP (1–65535) for best peer-to-peer connectivity. citeturn3search3turn3search11

**Design implication for “filtered ingress/egress”**: you can keep **inbound** locked down aggressively while still allowing Twingate’s required **outbound** flows; if you restrict outbound UDP too tightly, plan for relay mode and potentially higher latency. citeturn3search3turn3search1turn3search15

### Docker Compose for Twingate Connector on the Raspberry Pi
Twingate’s docs show a Docker Compose deployment requiring `TWINGATE_NETWORK`, `TWINGATE_ACCESS_TOKEN`, and `TWINGATE_REFRESH_TOKEN`. citeturn3search2turn3search6

They also provide examples using `network_mode: host` for certain environments (e.g., Synology), which is a useful pattern when you want the Connector to reach services bound only to `127.0.0.1` on the host. citeturn3search13

```yaml
services:
  twingate-connector:
    image: twingate/connector:latest
    network_mode: host
    restart: unless-stopped
    environment:
      - TWINGATE_NETWORK=<TENANT_NAME>
      - TWINGATE_ACCESS_TOKEN=<ACCESS_TOKEN>
      - TWINGATE_REFRESH_TOKEN=<REFRESH_TOKEN>
```

### Exposing OpenClaw safely through Twingate
OpenClaw’s Docker guidance defaults to opening the Control UI on `http://127.0.0.1:18789/` and uses a token/pairing workflow for UI access; it also supports regenerating dashboard links and approving devices using CLI commands. citeturn15view0turn23search2turn13view0

A secure integration model is:

- Keep OpenClaw **published on host loopback only** (no LAN/WAN). citeturn12view0turn13view0  
- Run the Twingate Connector with `network_mode: host` so it can reach the loopback-bound services. citeturn3search13  
- In Twingate Admin, define Resources that map to the Pi host’s loopback service ports via that Connector (exact resource definitions depend on your admin console workflow). citeturn3search8turn3search21  

This aligns with OpenClaw’s own recommended “loopback + tailnet/VPN” posture, substituting Twingate for the tailnet. citeturn12view0turn3search1

## Secure build, deploy, and least-privilege configuration

### Container hardening checklist that aligns with Docker’s security model
Docker frames container security around kernel namespaces/cgroups plus additional hardening features; the goal is to reduce the attack surface of the daemon and “loopholes” in container configuration. citeturn4search25

For an OpenClaw container on Pi, the most valuable knobs are:

- **Seccomp**: Docker’s default seccomp profile disables ~44 syscalls out of 300+ as a “moderately protective” default. Prefer keeping it enabled; only loosen if you have a proven compatibility issue. citeturn4search2  
- **AppArmor**: Docker applies a default AppArmor profile (`docker-default`) on AppArmor-enabled systems; you can supply a custom profile for tighter confinement. citeturn4search3  
- **No-new-privileges + capability drop**: remove `CAP_*` by default and add back only what is required. This is a standard container hardening move supported by Docker’s general security guidance. citeturn4search25  
- **Read-only root filesystem** where feasible; mount only specific writable volumes/tmpfs. This constrains persistence after compromise. (If OpenClaw needs to write caches, mount those explicitly.) citeturn15view0turn13view0  

### Rootless vs. rootful Docker on Raspberry Pi
Rootless mode runs the Docker daemon and containers as a non-root user to mitigate daemon/runtime vulnerabilities, executing them inside a user namespace. citeturn16view0

However, rootless networking behavior differs substantially; networking depends on RootlessKit drivers and has materially different characteristics, including host networking limitations documented by long-standing issues. citeturn19search0turn19search3

**Practical guidance**
- If you require `network_mode: host` for the Twingate Connector container, consider running the Connector as a rootful container (or as a host systemd service) and optionally run OpenClaw in a more constrained/rootless context where feasible. citeturn3search13turn16view0turn19search3  
- If you must keep the entire stack in Docker Compose, evaluate rootless carefully because “host network mode” and some port behaviors are limited or behave unexpectedly in rootless Docker. citeturn19search3turn19search0  

### Example: hardened Docker Compose for containerized OpenClaw Gateway (ARM64)
OpenClaw provides an official “Containerized Gateway (Docker Compose)” flow (`./docker-setup.sh`) that builds an image, runs onboarding, generates a gateway token, and starts the gateway. citeturn15view0

Below is a **security-forward** Compose sketch to combine:
- loopback-only publishing  
- restrictive container privileges  
- explicit persistent volumes for OpenClaw state  

Adapt image build/pull to your preferred method (build from source vs. prebuilt image).

```yaml
services:
  openclaw-gateway:
    image: openclaw:local  # or a pinned digest from your registry
    restart: unless-stopped

    # Bind ONLY to loopback on the host (ingress isolation)
    ports:
      - "127.0.0.1:18789:18789"
      - "127.0.0.1:18793:18793" # if you enable Canvas host

    environment:
      - HOME=/home/node
      # supply tokens/keys via env or docker secrets (preferred)
      - OPENCLAW_GATEWAY_TOKEN=${OPENCLAW_GATEWAY_TOKEN}

    volumes:
      - /opt/openclaw/state:/home/node/.openclaw
      - /opt/openclaw/workspace:/home/node/.openclaw/workspace

    # Least privilege (may require tuning for your exact OpenClaw usage)
    user: "1000:1000"        # OpenClaw docker docs note the image runs as node uid 1000 by default
    read_only: true
    tmpfs:
      - /tmp
    cap_drop:
      - ALL
    security_opt:
      - no-new-privileges:true
      # keep default seccomp unless you have a proven need to customize
    pids_limit: 512
```

OpenClaw’s Docker docs emphasize the default image is “security-first” and runs as non-root `node` (uid 1000), and they document how to handle permission mismatches on bind mounts. citeturn15view0

### OpenClaw-internal hardening that should be treated as mandatory
OpenClaw includes a `openclaw security audit` capability (`--deep`, `--fix`) that flags “common footguns” including gateway auth exposure, browser control exposure, elevated allowlists, and filesystem permissions; it also applies safe guardrails like tightening group policy and redaction settings and enforcing restrictive permissions on state/config/credential files. citeturn13view0

A disciplined operational routine is:

```bash
openclaw security audit
openclaw security audit --deep
openclaw security audit --fix
```

This is especially important after changing network exposure, enabling channels, or adding skills/plugins. citeturn13view0

### CI/CD and supply-chain controls for ARM64 images
To build and deploy repeatably for Raspberry Pi (ARM64), rely on multi-platform BuildKit builds and sign/attest artifacts.

- Docker defines multi-platform builds as a single build targeting multiple OS/architecture combinations (e.g., `linux/amd64`, `linux/arm64`). citeturn4search0  
- Docker also documents a GitHub Actions pattern for multi-platform images. citeturn4search8  
- Sigstore Cosign supports signing container images (including keyless signing); verification enables policy enforcement (“only run signed images”). citeturn5search0turn5search4  
- SLSA provides a framework/checklist to prevent tampering and improve integrity across the software supply chain. citeturn5search1turn5search9turn5search13  
- Syft generates SBOMs for container images/filesystems; Trivy scans images for known vulnerabilities and misconfigurations. citeturn5search14turn5search3turn5search15  

**Minimal CI sketch (illustrative)**
```yaml
# .github/workflows/build-sign-sbom.yml (illustrative)
name: build-sign-sbom

on:
  push:
    tags: ["v*"]

jobs:
  build:
    runs-on: ubuntu-latest
    permissions:
      id-token: write   # for keyless cosign
      contents: read
    steps:
      - uses: actions/checkout@v4

      - uses: docker/setup-buildx-action@v3

      - uses: docker/login-action@v3
        with:
          registry: ghcr.io
          username: ${{ github.actor }}
          password: ${{ secrets.GITHUB_TOKEN }}

      - name: Build and push (arm64)
        run: |
          docker buildx build \
            --platform linux/arm64 \
            -t ghcr.io/<org>/<image>:${{ github.ref_name }} \
            --push .

      - name: Generate SBOM (Syft)
        run: |
          syft ghcr.io/<org>/<image>:${{ github.ref_name }} -o spdx-json > sbom.spdx.json

      - name: Scan image (Trivy)
        run: |
          trivy image --exit-code 1 --severity HIGH,CRITICAL ghcr.io/<org>/<image>:${{ github.ref_name }}

      - name: Sign image (Cosign keyless)
        run: |
          cosign sign ghcr.io/<org>/<image>:${{ github.ref_name }}
```

The specific tools are interchangeable, but the control objectives—reproducible builds, SBOMs, vulnerability scanning, and signed images—are aligned with SLSA-style supply-chain hardening. citeturn5search1turn5search0turn5search14turn5search3

## Logging, monitoring, forensics, and performance on Raspberry Pi 5

### Observability stack options suitable for the Pi
For host metrics, Prometheus Node Exporter exposes hardware and kernel metrics. citeturn6search0turn6search4  
For container metrics, cAdvisor exports container resource usage and performance characteristics. citeturn6search1  
For log aggregation, Grafana Loki stores logs while primarily indexing labels/metadata rather than full log contents. citeturn6search2turn6search5  
For runtime security detection, Falco provides runtime security across hosts/containers/Kubernetes and can be deployed in “least privileged” ways (recommended in Falco docs). citeturn6search3turn6search6  

**Forensics note**: OpenClaw stores session transcripts on disk and calls out that disk access is the trust boundary; permissions on `~/.openclaw` and related state files are treated as critical. citeturn13view0turn10view0

### Practical logging/forensics recommendations for OpenClaw
1. **Treat OpenClaw transcripts as sensitive**: they can include tool output, file contents, and tokens; control retention and backups accordingly. citeturn13view0turn10view0  
2. **Enable/redact sensitive logging**: OpenClaw’s security audit explicitly checks redaction settings (and will revert dangerous “off” settings). citeturn13view0  
3. **Centralize logs off-box** (optional but valuable): Loki or a remote syslog destination limits attacker ability to erase evidence after a compromise. Loki’s architecture (compressed chunks, label indexing) is designed for cost-effective log aggregation. citeturn6search2turn6search5  
4. **Runtime detection**: Falco can detect abnormal behavior at runtime and forward alerts to a SIEM/data lake. citeturn6search3turn6search12  

### Raspberry Pi 5 hardware constraints and tuning guidance

#### What the Pi 5 gives you
Raspberry Pi 5 includes a Broadcom BCM2712 quad-core Cortex-A76 CPU at 2.4GHz, LPDDR4X RAM options including 8GB, PCIe 2.0 x1, dual USB 3.0, and other I/O improvements; it also advertises cryptography extensions and a 5V/5A USB-C power requirement for best reliability. citeturn20view0

Raspberry Pi’s own benchmarking shows substantial CPU uplift vs Pi 4. For Geekbench 6.2 averages (100+ runs):  
- Single-core: Pi 5 ~764–774 vs Pi 4 ~340 (×2.4)  
- Multi-core: Pi 5 ~1588–1604 vs Pi 4 ~723 (×2.2) citeturn22view0

**Simple chart (Geekbench 6.2 averages, higher is better)** citeturn22view0
```text
Single-core  Pi 4  |██████████████████                      | 340
            Pi 5  |███████████████████████████████████████ | ~770

Multi-core   Pi 4  |██████████████████                      | 723
            Pi 5  |███████████████████████████████████████ | ~1600
```

#### Thermal reality
Raspberry Pi’s own Geekbench benchmarking was run with an Active Cooler, underscoring that sustained performance depends on cooling. citeturn22view0turn20view0  
Raspberry Pi explicitly recommends active cooling for best performance on Pi 5. citeturn20view0

**Tuning implication**: if you plan for always-on OpenClaw with occasional bursts of browser automation or CPU-heavy tasks, treat cooling and power as security-adjacent reliability controls (avoids brownouts, file corruption, and instability that can mask incidents). citeturn20view0turn22view0

#### Memory and storage planning for containerized agents
Pi 5 supports fast microSD (SDR104), USB 3.0, and PCIe-based SSD attachment; moving OpenClaw state/logs to higher-endurance storage (SSD) reduces SD card wear from always-on logging and session persistence. citeturn20view0turn13view0  

### Agentic performance and “security knobs” trade-offs
Some defenses cost performance or operational simplicity:

- **Sandboxing tools in Docker** reduces blast radius but can constrain networking and the availability of runtimes inside sandbox images; OpenClaw notes the default sandbox image lacks Node and that the default sandbox network is “none” unless overridden. citeturn14view0  
- **Rootless Docker** improves daemon privilege posture but has materially different networking properties and may complicate host-network patterns used for VPN/connector adjacency. citeturn16view0turn19search0turn19search3  
- **Aggressive egress filtering** reduces exfil risk but can also break model providers, channel APIs, and Twingate performance if you block required outbound ports/protocols. citeturn3search3turn3search11turn8search2  

A pragmatic Pi 5 deployment usually favors: loopback-only exposure + Twingate access + OpenClaw allowlists/pairing + targeted Docker hardening + DOCKER-USER fail-closed filtering, before taking on the operational overhead of full eBPF policy stacks. citeturn12view0turn13view0turn8search2turn3search1turn2search14

## Bibliography

OpenClaw (primary)
- OpenClaw documentation: Gateway Runbook (ports, binding, auth expectations). citeturn10view1  
- OpenClaw documentation: Remote Access (loopback + VPN/SSH model). citeturn12view0  
- OpenClaw documentation: Security (audit command, credential map, DM/group gating, plugin risks, incident response). citeturn13view0  
- OpenClaw documentation: Sandboxing (tools in Docker, “no network by default,” bind-mount risk). citeturn14view0  
- OpenClaw documentation: Sandbox vs Tool Policy vs Elevated (mental model; docker.sock risk). citeturn14view1  
- OpenClaw documentation: Docker install (containerized gateway flow). citeturn15view0  
- OpenClaw documentation: Formal Verification (Security Models). citeturn12view1  
- OpenClaw repository (overview; referenced docs and components). citeturn9view0  

Raspberry Pi (primary)
- Raspberry Pi 5 official specs (CPU, I/O, PCIe, power, cooling recommendations). citeturn20view0  
- Raspberry Pi official benchmark post (Geekbench 6.2 averages and scaling). citeturn22view0  

Docker (primary)
- Docker: Packet filtering and firewalls (Docker NAT can bypass ufw-style rules). citeturn8search10  
- Docker: Docker with iptables (DOCKER-USER chain guidance; conntrack notes). citeturn8search2  
- Docker: Compose networks (`internal: true`). citeturn8search0  
- Docker: `docker network create --internal` behavior. citeturn8search5  
- Docker: Seccomp profiles. citeturn4search2  
- Docker: AppArmor profiles. citeturn4search3  
- Docker: Rootless mode. citeturn16view0  
- Docker: Rootless troubleshooting and networking characteristics (RootlessKit). citeturn19search0turn19search1  
- Docker: Multi-platform builds. citeturn4search0  
- Docker: GitHub Actions multi-platform CI examples. citeturn4search8  

Twingate (primary)
- Twingate: How peer-to-peer communication works; “no open inbound port required.” citeturn3search1  
- Twingate: Understanding Connectors (deployment placement and “not public internet”). citeturn3search8  
- Twingate: Docker Compose connector deployment template (required env vars). citeturn3search2  
- Twingate: Endpoint Requirements / Connector Best Practices (outbound ports). citeturn3search3turn3search11  
- Twingate: Synology compose example using `network_mode: host` (useful pattern). citeturn3search13  

Agentic security (standards and research)
- entity["organization","OWASP","web security nonprofit"] Top 10 for LLM Applications 2025 (threat taxonomy). citeturn2search14  
- “agent security bench (asb)” (ICLR 2025 proceedings PDF; prompt injection formalization/benchmarks). citeturn2search28  
- Indirect prompt injection against browsing agents (ACL Anthology PDF, 2025). citeturn2search22  

Supply-chain security tooling (primary)
- Sigstore Cosign docs (signing container images). citeturn5search0  
- entity["organization","Open Source Security Foundation","linux foundation project"] SLSA project overview (supply-chain framework). citeturn5search9  
- SLSA specification pages. citeturn5search1turn5search13  
- Syft GitHub (SBOM generation). citeturn5search14  
- Trivy documentation (image scanning). citeturn5search3turn5search15  

Runtime security and observability (primary)
- Prometheus Node Exporter guide. citeturn6search0  
- cAdvisor repository (container resource metrics). citeturn6search1  
- Grafana Loki docs (log aggregation model). citeturn6search2turn6search5  
- Falco docs (runtime security; least-privileged deployment option). citeturn6search3turn6search6  

Contextual incident and risk reporting (secondary)
- Reuters reporting on exposed instances and related risk framing. citeturn0news37  
- The Verge coverage on OpenClaw exposures and compromise risk. citeturn0news38  
- entity["company","CrowdStrike","cybersecurity company"] blog analysis on malicious skills. citeturn0news39