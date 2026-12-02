# MP-9247 Plan — Docker / UFW bypass on Droplet 1-Clicks

## Ticket summary

| Field | Value |
|---|---|
| **Jira** | [MP-9247](https://do-internal.atlassian.net/browse/MP-9247) (clones VULN-6167) |
| **Epic** | MP-9238 Marketplace VULN Remediation |
| **Severity** | CRR-2 Medium (30-day rem) |
| **Problem** | Docker iptables runs before UFW → `-p` / `ports:` bypass UFW; MOTDs claim ports are blocked; shared script opens Docker API `2375/2376` and sets forward ACCEPT |
| **Companion** | [VULN-6172](https://do-internal.atlassian.net/browse/VULN-6172) Supabase (separate; not in this branch) |

## Code review verdict

Local `mp-9247-init` work matches MP-9247 / VULN-6167 remediation: DOCKER-USER via `after.rules`, drop `2375/2376` + `DEFAULT_FORWARD_POLICY=ACCEPT`, MOTD fixes, Temporal localhost bind, Rails `:3000` removal. Logic looks correct; main risk is **Dokku/Coolify functional verify** after published ports start honoring UFW.

---

## What we change (by layer)

### A. Shared / common (affects every consumer of `014-ufw-docker.sh`)

| File | Change |
|---|---|
| `common/files/var/lib/digitalocean/install-ufw-docker-user.sh` **(new)** | Installs chaifeng-style `# BEGIN UFW AND DOCKER` block into `/etc/ufw/after.rules` so `DOCKER-USER` defers to `ufw route allow` |
| `common/scripts/014-ufw-docker.sh` | Calls installer; **removes** `ufw allow 2375/2376` and `DEFAULT_FORWARD_POLICY=ACCEPT`; keeps `ufw limit ssh` + enable + reload |
| `common/scripts/014-ufw-docker-user.sh` **(new)** | Packer wrapper: install DOCKER-USER only (no enable). Not wired into templates yet |

### B. Product-specific script / compose / MOTD edits

| 1-Click | Code change |
|---|---|
| **docker-22-04** | MOTD: drop 2375/2376 claim; document `ufw route allow` / localhost bind |
| **dokku-24-04** | MOTD same; inherits fixed `014-ufw-docker.sh` (+ host nginx via `014-ufw-nginx.sh`) |
| **coolify-24-04** | Install DOCKER-USER; `ufw route allow` for 8000/80/443/6001/6002; MOTD notes route rules |
| **rails-24-04** | Remove host `3000:3000` + `ufw allow 3000`; DOCKER-USER + route 80/443; MOTD no direct `:3000` |
| **temporal-24-04** | `127.0.0.1:7233:7233`; CA/key `chmod` 600 for keys (was 644 on all certs); inherits `014-ufw-docker.sh` |
| **campfire-24-04** | DOCKER-USER + route 80/443 |
| **conduktor-console-24-04** | DOCKER-USER + route 8080 |
| **open-webui-24-04** | DOCKER-USER + route **8080** (container port; host maps `3000:8080`) |
| **strapi-24-04** | DOCKER-USER + route **1337** (host `80:1337`) |
| **github-action-runner-24-04** | Replace forward ACCEPT with DOCKER-USER; SSH-only |

### C. Inherit shared fix only (no product script edit in this branch)

| 1-Click | Why |
|---|---|
| **docker-agent-24-04** | Uses `common/scripts/014-ufw-docker.sh` |
| **cagent-24-04** | Uses `common/scripts/014-ufw-docker.sh` |
| **temporal-24-04** | Shared script + compose/cert edits above |

---

## Impact

| Impact | Detail |
|---|---|
| **Security** | Published container ports no longer auto-public; Docker API ports not pre-opened; Rails `:3000` and Temporal `:7233` not internet-facing |
| **Customer UX** | Extra publishes need `ufw route allow … port <container-port>` or `-p 127.0.0.1:…` (MOTD on Docker/Dokku/Coolify/Rails) |
| **Breaking** | Any workflow that relied on silent UFW bypass for `-p` will stop until a route rule exists |
| **Temporal remote workers** | Need SSH tunnel / reverse proxy / deliberate public publish + route — localhost bind is intentional per ticket |
| **Out of this PR** | Supabase → VULN-6172; apps that already bind `127.0.0.1` (Plex claim, Buzz, Plausible, Jellyfin) are lower urgency |

---

## Verify matrix (rebuild + smoke)

### P0 — must verify (named in ticket / high blast radius)

| 1-Click | Verify |
|---|---|
| **docker-22-04** | `ufw status` has no 2375/2376; `docker run -d -p 6379:6379 redis` then remote `redis-cli` **fails**; after `ufw route allow proto tcp from any to any port 6379` remote works; MOTD text OK |
| **dokku-24-04** | Fresh app via nginx on 80/443 still works; random `docker run -p` blocked; MOTD no longer mentions Docker API ports |
| **coolify-24-04** | UI `:8000`, realtime 6001/6002 reachable; undeclared publish blocked; Validate/SSH still on 22 |
| **rails-24-04** | App only via 80/443 (nginx); remote `:3000` closed; loading container `:80` still works |
| **temporal-24-04** | Remote `nc` to 7233/8080 fails; local/loopback OK; certs `*.key`/`*.pfx` mode 600 |

### P1 — verify (touched in branch)

| 1-Click | Verify |
|---|---|
| **campfire-24-04** | Public 80/443 OK; other `-p` blocked |
| **conduktor-console-24-04** | `:8080` OK |
| **open-webui-24-04** | Host `:3000` OK (route on **8080**) |
| **strapi-24-04** | Host `:80` OK (route on **1337**) |
| **github-action-runner-24-04** | SSH only; no forward ACCEPT; runner still registers |
| **docker-agent-24-04** / **cagent-24-04** | Boot + SSH; no 2375/2376; accidental publish blocked |

### P2 — not in this branch (track separately)

| Item | Note |
|---|---|
| **supabase-24-04** | VULN-6172 — localhost compose override + apply generic DOCKER-USER |
| Other Docker 1-Clicks without `014-ufw-docker.sh` | Ticket wants eventual rollout; many already localhost-bound |

---

## Reproduction / acceptance (from ticket)

```bash
# Docker 1-Click — before fix: PONG; after: blocked until route allow
docker run -d -p 6379:6379 redis
ufw status   # 6379 not allowed
redis-cli -h <DROPLET_IP> ping

# Temporal / Rails
nc -zv <DROPLET_IP> 7233
curl -sI http://<DROPLET_IP>:3000/
```

Also confirm: `iptables -n -L DOCKER-USER` shows ufw-docker rules; `grep -A2 'UFW AND DOCKER' /etc/ufw/after.rules`.

---

## Code review notes (keep / watch)

### Correct

- Installer block matches chaifeng IPv4 `after.rules` pattern
- Route rules use **container** ports (Open WebUI 8080, Strapi 1337) — required by ufw-docker
- Shared script no longer opens Docker API or forces forward ACCEPT
- Rails compose + MOTD + UFW aligned (nginx-only public surface)

### Watch during QA

1. **Dokku** — host nginx path should keep 80/443; confirm proxy-to-container still works after DOCKER-USER
2. **Coolify customer apps** — new publishes need `ufw route allow` (documented in MOTD)
3. **IPv6** — installer does not touch `after6.rules` (IPv4-only; OK for most droplets, note if IPv6 Docker is in scope)
4. **Untracked files** must be committed: `install-ufw-docker-user.sh` + optional `014-ufw-docker-user.sh`

---

## Suggested rebuild / ship order

1. Build **docker-22-04** → prove bypass closed + route allow works
2. Build **rails-24-04** + **temporal-24-04** → prove named exposures closed
3. Build **coolify-24-04** + **dokku-24-04** → prove intended ports still open
4. Build remaining P1 images
5. Ship shared `014` consumers (**docker-agent**, **cagent**) with same image pipeline
6. Hand off **Supabase** to VULN-6172 / MP follow-up

---

## Bottom line

Branch direction is right for MP-9247.

**Must rebuild/verify:** Docker, Dokku, Coolify, Rails, Temporal, plus Campfire / Conduktor / Open WebUI / Strapi / GH runner / docker-agent / cagent.

**Do not treat Supabase as done** here.
