#!/bin/bash
# Set or remove DigitalOcean Inference credentials for Goose (first-login calls this with --first-login).
# Run as root: /opt/goose/configure-do-key.sh
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
    echo "Run as root."
    exit 1
fi

FIRST_LOGIN=0
for _arg in "$@"; do
    case "$_arg" in
        --first-login) FIRST_LOGIN=1 ;;
    esac
done

# shellcheck source=/dev/null
. /opt/goose/lib-goose-do.sh

goose_do_sync_declarative_json
goose_do_migrate_legacy_provider

echo ""
if [ "$FIRST_LOGIN" -eq 1 ]; then
    echo "DigitalOcean Serverless Inference (optional)"
    echo "A Goose custom provider is installed: DigitalOcean Inference (provider id digitalocean_model)."
else
    echo "DigitalOcean Serverless Inference model access key (Goose provider id: digitalocean_model)."
fi
echo ""
echo "To create a DigitalOcean model access key:"
echo "  1. Go to https://cloud.digitalocean.com/model-studio/manage-keys"
echo "  2. Or from the cloud console, navigate to Inference > Manage"
echo "  3. Click 'Create Model Access Key'"
echo ""
if [ "$FIRST_LOGIN" -eq 1 ]; then
    echo "Leave the key empty to skip; configure or change it later with:  /opt/goose/configure-do-key.sh"
else
    echo "Press Enter with an empty key to remove a saved key from this image."
fi
echo ""

if [ "$FIRST_LOGIN" -eq 1 ]; then
    read -r -s -p "Enter your DigitalOcean model access key (or press Enter to skip): " DO_KEY
else
    read -r -s -p "Enter your DigitalOcean model access key (empty = remove): " DO_KEY
fi
echo ""

if [ -z "$DO_KEY" ]; then
    if [ "$FIRST_LOGIN" -eq 1 ]; then
        rm -f /etc/profile.d/goose-do.sh
        echo "Skipped Inference key. Run /opt/goose/configure-do-key.sh when you have a key."
    else
        goose_do_remove_env_files
        echo "Removed Inference key from /etc/profile.d, ~/.bashrc hook, and ~/.config/goose/secrets.yaml."
        echo "GOOSE_PROVIDER / GOOSE_MODEL in config.yaml were not changed; run 'goose configure' if you need to switch providers."
        echo "Unset in this shell: unset DO_MODEL_ACCESS_API_KEY"
    fi
    exit 0
fi

goose_do_apply_full "$DO_KEY"
if [ "$FIRST_LOGIN" -eq 1 ]; then
    echo "Inference configured for Goose: provider digitalocean_model, default model minimax-m2.5 (edit GOOSE_MODEL in ~/.config/goose/config.yaml to switch)."
    echo "Key stored in /root/.config/goose/secrets.yaml, /etc/profile.d/goose-do.sh, and your shell profile (non-login SSH loads .bashrc)."
else
    echo "Updated Inference credentials and default Goose provider (digitalocean_model / minimax-m2.5 when GOOSE_MODEL was unset)."
    echo "Open a new SSH session or run:  source /etc/profile.d/goose-do.sh"
fi
