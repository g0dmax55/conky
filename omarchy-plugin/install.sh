#!/bin/bash
# Install the g0dmax55 conky dashboard as a Wayland-native Omarchy shell plugin.
# Links the plugin into ~/.config/omarchy/plugins, enables it in shell.json,
# installs the tools the panels use, and restarts the Omarchy shell.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$REPO/omarchy-plugin/g0dmax55.dashboard"
DEST="$HOME/.config/omarchy/plugins/g0dmax55.dashboard"
SHELL_JSON="$HOME/.config/omarchy/shell.json"

if [[ $REPO != "$HOME/conky" ]]; then  # rc files use ~/conky/...
  echo "Note: the rc files reference $HOME/conky/g0dmax55-conky; clone the repo to ~/conky." >&2
fi

echo ":: Installing packages used by the panels"
omarchy pkg add lm_sensors net-tools bind pacman-contrib net-snmp openbsd-netcat python curl iproute2 || true

echo ":: Linking plugin -> $DEST"
mkdir -p "$(dirname "$DEST")"
if [[ -e $DEST && ! -L $DEST ]]; then
  mv "$DEST" "$DEST.bak.$(date +%s)"
fi
ln -sfn "$SRC" "$DEST"

echo ":: Enabling plugin in $SHELL_JSON"
[[ -f $SHELL_JSON ]] && cp "$SHELL_JSON" "$SHELL_JSON.bak.$(date +%s)"
python3 - "$SHELL_JSON" <<'PY'
import json, os, sys
p = sys.argv[1]
d = json.load(open(p)) if os.path.exists(p) else {}
plugins = d.setdefault("plugins", [])
if not any(isinstance(x, dict) and x.get("id") == "g0dmax55.dashboard" for x in plugins):
    plugins.append({"id": "g0dmax55.dashboard"})
json.dump(d, open(p, "w"), indent=2)
PY

if [[ ! -f $REPO/g0dmax55-conky/scripts/.snmp_env ]]; then
  echo ":: Remote SNMP: copy g0dmax55-conky/scripts/.snmp_env.example to .snmp_env and fill it in (chmod 600)."
fi

echo ":: Restarting Omarchy shell"
omarchy restart shell
echo "Done. Edit ~/conky/g0dmax55-conky/.g0dmax55-conky*rc; changes appear on save."
