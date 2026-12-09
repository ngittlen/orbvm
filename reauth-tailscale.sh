#!/usr/bin/env bash
#
# reauth-tailscale.sh [machine ...]
#
# Re-registers OrbStack VMs with your tailnet using the auth key in
# ~/.config/orbvm/authkey (or $TS_AUTHKEY). Use this to recover machines that
# dropped to "NeedsLogin" — e.g. after a restart reaped an ephemeral node, or a
# key expired. It re-runs `tailscale up --ssh` just like create-vm.sh does.
#
# IMPORTANT: use a *reusable, non-ephemeral* key. Ephemeral nodes are deleted
# from the tailnet the moment they go offline, so a simple VM restart logs them
# out permanently (which is the bug this script exists to clean up).
#
# With no arguments, re-auths every *running* VM. Pass names to target specific
# machines. The key is passed through the VM environment, never the command line.
#
set -euo pipefail

AUTHKEY_FILE="${HOME}/.config/orbvm/authkey"

err()  { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }
info() { printf '\033[36m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[33mwarn:\033[0m %s\n' "$*" >&2; }

command -v orb       >/dev/null || err "orb (OrbStack) not found on PATH"
command -v tailscale >/dev/null || err "tailscale CLI not found on host"

# Resolve the auth key (env wins over the file). Never echo it.
KEY="${TS_AUTHKEY:-}"
if [ -z "$KEY" ] && [ -f "$AUTHKEY_FILE" ]; then
  KEY="$(tr -d '[:space:]' < "$AUTHKEY_FILE")"
fi
[ -n "$KEY" ] || err "no Tailscale auth key found.
  Set TS_AUTHKEY or write a key to $AUTHKEY_FILE (chmod 600).
  Generate a reusable + NON-ephemeral key: https://login.tailscale.com/admin/settings/keys"

# Build the target list: explicit args, or all running machines.
if [ "$#" -gt 0 ]; then
  TARGETS=("$@")
  for n in "${TARGETS[@]}"; do
    orb info "$n" >/dev/null 2>&1 || err "no OrbStack machine named '$n'"
  done
else
  command -v python3 >/dev/null || err "python3 needed to enumerate running VMs"
  mapfile -t TARGETS < <(orb list --format json \
    | python3 -c "import sys,json;[print(m['name']) for m in json.load(sys.stdin) if m.get('state')=='running']")
fi
[ "${#TARGETS[@]}" -gt 0 ] || err "no machines to re-auth"
info "Re-authenticating: ${TARGETS[*]}"

reauth_one() {
  local name="$1"
  info "[$name] re-registering with the tailnet..."
  # Pass the key + names through the VM environment (ORBENV), not argv, so the
  # key never appears in the VM process list. Mirrors create-vm.sh.
  TS_AUTHKEY_VM="$KEY" VM_NAME="$name" VM_OPERATOR="$(orb run -m "$name" whoami | tr -d '[:space:]')" \
  ORBENV="TS_AUTHKEY_VM:VM_NAME:VM_OPERATOR" \
  orb run -m "$name" -u root bash -s <<'EOF'
set -e
flags="--authkey=${TS_AUTHKEY_VM} --ssh --hostname=${VM_NAME} --reset"
if [ -e /dev/net/tun ]; then
  tailscale up $flags || tailscale up $flags --tun=userspace-networking
else
  tailscale up $flags --tun=userspace-networking
fi
tailscale set --operator="${VM_OPERATOR}" || true
# OrbStack guests already have a working resolver (/opt/orbstack-guest/etc/
# resolv.conf). Tailscale's DNS takeover is unreliable here — on some guests it
# fails to read OrbStack's read-only resolv.conf symlink ("failed to fetch the
# DNS configuration ... exit status 1") and leaves a dead MagicDNS file, which
# breaks all name resolution. Let OrbStack own DNS and restore its resolv.conf.
tailscale set --accept-dns=false || true
[ -e /opt/orbstack-guest/etc/resolv.conf ] && ln -sf /opt/orbstack-guest/etc/resolv.conf /etc/resolv.conf
state="$(tailscale status --json 2>/dev/null | grep -o '"BackendState":[^,]*' | head -1)"
printf '    %s\n' "${state:-state unknown}"
EOF
}

rc=0
for name in "${TARGETS[@]}"; do
  reauth_one "$name" || { warn "[$name] re-auth failed"; rc=1; }
done

[ "$rc" -eq 0 ] && info "Re-auth complete." || err "one or more machines failed to re-auth"
