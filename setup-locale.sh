#!/usr/bin/env bash
#
# setup-locale.sh <machine>
#
# Ensures an OrbStack VM runs in a UTF-8 locale. OrbStack VMs normally inherit
# the host Mac's locale, but that is not guaranteed — without LANG set, Ubuntu
# falls back to the C/POSIX (ASCII) locale, which garbles the Unicode glyphs in
# tmux, Claude, and other tools. This bakes en_US.UTF-8 in as the system default
# so it holds regardless of the host environment.
#
# Idempotent; usable on its own to (re)apply the locale to an existing machine.
#
set -euo pipefail

err()  { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }
info() { printf '\033[36m==>\033[0m %s\n' "$*"; }

NAME="${1:-}"
[ -n "$NAME" ] || err "usage: $0 <machine>"
command -v orb >/dev/null || err "orb (OrbStack) not found on PATH"
orb info "$NAME" >/dev/null 2>&1 || err "no OrbStack machine named '$NAME'"

info "Configuring en_US.UTF-8 locale on '$NAME'..."
orb run -m "$NAME" -u root bash -s <<'EOF'
set -e
export DEBIAN_FRONTEND=noninteractive
# The `locales` package provides locale-gen; it is usually present already.
if ! command -v locale-gen >/dev/null 2>&1; then
  apt-get update -qq && apt-get install -y -qq locales >/dev/null
fi
# Generate the locale if it isn't built yet (locale -a normalizes to "utf8").
if ! locale -a 2>/dev/null | grep -qiE '^en_US\.utf-?8$'; then
  locale-gen en_US.UTF-8 >/dev/null
fi
# Set it as the system default (writes /etc/default/locale, read by PAM on login).
update-locale LANG=en_US.UTF-8

# PAM-based login reads /etc/default/locale, but Tailscale SSH does NOT run
# pam_env, so SSH sessions would otherwise land in the C/ASCII locale — which
# makes tmux render Unicode (its window-name glyphs) as underscores. Export LANG
# from shell drop-ins that every shell reads regardless of PAM:
#   - /etc/profile.d for sh/bash login shells
#   - /etc/zsh/zshenv for zsh (sourced by every zsh; zsh is the default shell)
cat > /etc/profile.d/00-locale.sh <<'SH'
export LANG=en_US.UTF-8
SH
mkdir -p /etc/zsh
if ! grep -qs 'LANG=en_US.UTF-8' /etc/zsh/zshenv 2>/dev/null; then
  printf 'export LANG=en_US.UTF-8\n' >> /etc/zsh/zshenv
fi
EOF

# Show the effective locale for a fresh login shell as confirmation.
info "Verifying..."
orb run -m "$NAME" bash -lc 'echo "LANG=$LANG"; locale charmap'

info "UTF-8 locale set on '$NAME'."
