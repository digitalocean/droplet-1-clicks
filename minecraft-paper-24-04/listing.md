# PaperMC 1-Click Application

Deploy [PaperMC](https://papermc.io/) (high-performance Minecraft Java server) on Ubuntu 24.04. The image installs Temurin 25, downloads the newest **STABLE** Paper jar for the Marketplace `application_version` (default **26.3**), and starts a systemd-managed server on first boot.

## System Components

| Component | Details |
|-----------|---------|
| Ubuntu | 24.04 LTS |
| Temurin JRE | 25 |
| PaperMC | version from `application_version` (e.g. `26.3`); jar = newest STABLE Fill build when `paper_build` is `latest` |
| systemd | `minecraft@<heapMB>.service` |
| UFW | SSH (22) and Minecraft (25565) |

## System Requirements

**Minimum Droplet size: `s-2vcpu-4gb` (4 GB RAM / 2 vCPU).** Packer builds on this size.

| Use case | Recommended |
|----------|-------------|
| Marketplace minimum | 4 GB RAM, 2 vCPU (`s-2vcpu-4gb`) |
| Small multiplayer / light plugins | 8 GB+ RAM |

### Vendor Portal (required for create-flow)

In-repo docs cannot hide small sizes in the create UI. Set System Requirements:

- `minMemory` = **4096** (MB)
- `minCPU` / `vCPU` = **2**

## Getting Started

1. **Create a Droplet** from this 1-Click image (use at least **4 GB RAM / 2 vCPU**).
2. Wait for first boot — world generation can take several minutes.
3. **SSH in** as root and follow the MOTD (`/opt/minecraft`, `systemctl status minecraft@…`).
4. In Minecraft Java (same game version as the server), Multiplayer → Add Server → paste the Droplet public IPv4 → Join Server.

Port **25565/tcp** is allowed in UFW. World data is saved when the service stops or the Droplet powers off.
