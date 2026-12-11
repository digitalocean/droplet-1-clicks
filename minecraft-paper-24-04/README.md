# PaperMC 1-Click Droplet

Packer template for a DigitalOcean Marketplace 1-Click image that runs [PaperMC](https://papermc.io/) on Ubuntu 24.04.

## Droplet Size

Build and require **`s-2vcpu-4gb`** (4 GB RAM / 2 vCPU).

- **Packer** builder size: `s-2vcpu-4gb`
- **Runtime:** first boot unlocks SSH, then starts Minecraft only if MemTotal ≥ **3 GiB**; heap = **50% of MemTotal** (`MemTotal_kB/2048`)
- **Vendor Portal:** set `minMemory=4096` and `minCPU`/`vCPU=2` so create-flow cannot offer 1–2 GB (see `listing.md`)

## What's Included

- **PaperMC** at `application_version` from Packer/autoupdate (default in `template.json`); jar resolved as newest Fill **STABLE** build for that version
- **Temurin 25** JRE
- **systemd** unit `minecraft@.service` (`-Xms`/`-Xmx` from the instance name)
- **UFW** allowing SSH (22) and Minecraft (25565)

## Building

From the `droplet-1-clicks` repository root:

```bash
export DIGITALOCEAN_API_TOKEN="your-token"
packer validate minecraft-paper-24-04/template.json
packer build minecraft-paper-24-04/template.json
```
