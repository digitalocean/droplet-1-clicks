# PaperMC 1-Click Application

Deploy [PaperMC](https://papermc.io/) (high-performance Minecraft Java server) on Ubuntu 24.04. The image installs Temurin 25, downloads the newest **STABLE** Paper jar for the Marketplace `application_version`, and starts a systemd-managed server on first boot.

## System Components

| Component | Details |
|-----------|---------|
| Ubuntu | 24.04 LTS |
| Temurin JRE | 25 |
| PaperMC | version from `application_version` (e.g. `26.3`); jar = newest STABLE Fill build for that version |
| systemd | `minecraft@<heapMB>.service` (heap = 50% of MemTotal) |
| UFW | SSH (22) and Minecraft (25565) |

## System Requirements

**Minimum Droplet size: `s-2vcpu-4gb` (4 GB RAM / 2 vCPU).** Packer builds on this size. First boot refuses to start Minecraft if MemTotal is under **3 GiB** (blocks 1 GB / 2 GB plans); heap is capped at **50% of RAM** so the OS keeps headroom.

| Use case | Recommended |
|----------|-------------|
| Marketplace minimum | 4 GB RAM, 2 vCPU (`s-2vcpu-4gb`) |
| Small multiplayer / light plugins | 8 GB+ RAM |

### Vendor Portal (required for create-flow)

In-repo docs and onboot cannot hide small sizes in the create UI. Set System Requirements:

- `minMemory` = **4096** (MB)
- `minCPU` / `vCPU` = **2**

Until that is set, customers can still pick 1–2 GB images; onboot will skip Minecraft and MOTD will warn them to resize.

## Getting Started

1. **Create a Droplet** from this 1-Click image (use at least **4 GB RAM / 2 vCPU**).
2. Wait for first boot — world generation can take several minutes.
3. **SSH in** as root and follow the MOTD (`/opt/minecraft`, `systemctl status minecraft@…`).
4. In Minecraft Java (same game version as the server), Multiplayer → Add Server → paste the Droplet public IPv4 → Join Server.

Port **25565/tcp** is allowed in UFW. World data is saved when the service stops or the Droplet powers off.
