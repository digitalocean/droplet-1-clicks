# DigitalOcean Serverless Inference hostname resolves to a private (10.x) address
# on Droplets. NemoClaw's SSRF preflight blocks that unless the host is allowlisted.
# Safe, exact-host allowlist only — required for Model Access Key via
# "Other OpenAI-compatible endpoint" → https://inference.do-ai.run/v1
export NEMOCLAW_TRUSTED_PRIVATE_INFERENCE_HOSTS="${NEMOCLAW_TRUSTED_PRIVATE_INFERENCE_HOSTS:-inference.do-ai.run}"
