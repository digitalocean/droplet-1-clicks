# Open WebUI 1-Click Application

Deploy [Open WebUI](https://github.com/open-webui/open-webui), an extensible, feature-rich, self-hosted AI interface designed to operate entirely offline. It supports various LLM runners, including Ollama and OpenAI-compatible APIs.

## System Requirements

This application requires **at least 2 GB RAM** for stable operation. Prefer 4 GB+ when connecting to remote inference or enabling RAG/document features.

## Getting Started

1. **Deploy** this 1-Click from the DigitalOcean Marketplace.
2. **Open** `http://your-droplet-ip:3000` in a browser.
3. **Create an admin account** on first visit (the first user becomes admin).
4. **Connect an inference endpoint** (for example a Hugging Face HUGS GPU Droplet, local Ollama, or any OpenAI-compatible API) under Admin → Connections.

### Connect to a HUGS GPU Droplet (optional)

1. Create a GPU Droplet from a Hugging Face 1-Click Models image and note the MOTD bearer token and inference endpoint.
2. In Open WebUI: user icon → Settings → Admin → Connections.
3. Set the API base URL to `http://<gpu-droplet-ip>/v1` (include a port if required) and paste the MOTD token.
4. Click **Verify Connection**; available models should appear automatically.

## Management

| Action | Command |
|--------|---------|
| Status | `docker ps --filter name=open-webui` |
| Update | `/opt/update-open-webui.sh VERSION` (no leading `v`) |
| Recreate / start | `/opt/start-open-webui.sh` |
| Env / secret | `/opt/open-webui.env` |
| Image pin | `/opt/open-webui.image` |

Always pass `--env-file /opt/open-webui.env` when recreating the container so the per-droplet `WEBUI_SECRET_KEY` is preserved.

## Firewall Configuration

UFW is pre-configured with the following ports:

- **22** (SSH) — rate-limited
- **3000** (Open WebUI UI)

Docker-published ports are filtered via DOCKER-USER. Open WebUI publishes `3000:8080`, so the matching `ufw route allow` uses container port **8080**. Extra `-p` / compose publishes need a route allow on the **container** port (or bind `127.0.0.1:<host>:<container>` / use a Cloud Firewall), for example:

```bash
ufw route allow proto tcp from any to any port 6379 comment 'Custom App'
```

Docker API ports **2375/2376** are not opened.

## Support

- [Open WebUI documentation](https://docs.openwebui.com/)
- [Open WebUI GitHub](https://github.com/open-webui/open-webui)
- [DigitalOcean Marketplace listing](https://marketplace.digitalocean.com/apps/open-webui)
- [DigitalOcean Community](https://www.digitalocean.com/community)
