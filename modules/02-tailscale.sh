#!/bin/bash
# Module 02: Tailscale remote mesh VPN (optional interactive login)
set -euo pipefail

log_step "02 — Tailscale setup"

if ! command -v tailscale >/dev/null 2>&1; then
    curl -fsSL https://tailscale.com/install.sh | sh
fi

systemctl enable --now tailscaled

if tailscale ip -4 >/dev/null 2>&1; then
    log_ok "Tailscale already connected: $(tailscale ip -4)"
elif [ -n "${TAILSCALE_AUTHKEY:-}" ]; then
    tailscale up --authkey="$TAILSCALE_AUTHKEY"
    log_ok "Tailscale authenticated via auth key: $(tailscale ip -4)"
elif [ "${NON_INTERACTIVE:-false}" != "true" ]; then
    log_warn "Follow the URL below to sign in to Tailscale (or press Ctrl+C to skip):"
    tailscale up || log_warn "Tailscale setup skipped — run 'sudo tailscale up' later."
else
    log_warn "TAILSCALE_AUTHKEY not set in non-interactive mode — run 'sudo tailscale up' later."
fi

if [ "${ENABLE_TAILSCALE_SERVE:-false}" = "true" ] && tailscale ip -4 >/dev/null 2>&1; then
    tailscale serve --bg http://127.0.0.1:80 || log_warn "Could not configure Tailscale Serve (check HTTPS certs in Tailscale admin)."
fi

log_ok "Tailscale module complete."
