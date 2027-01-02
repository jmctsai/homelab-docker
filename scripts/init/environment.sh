#!/usr/bin/env bash
set -euo pipefail

# -----------------------------
# Ensure packages are installed
# -----------------------------
missing=()
for pkg in nfs-common cifs-utils python3 zstd curl; do
    if dpkg -s "$pkg" >/dev/null 2>&1; then
        echo "OK: $pkg"
    else
        missing+=("$pkg")
    fi
done
if ((${#missing[@]})); then
    echo "Installing ${missing[*]}..."
    sudo apt-get update
    sudo apt-get install -y "${missing[@]}"
fi

# -----------------------------
# Ensure just is installed
# -----------------------------
if ! command -v just &>/dev/null; then
    echo "Installing just..."
    curl --proto '=https' --tlsv1.2 -sSf https://just.systems/install.sh | sudo bash -s -- --to /usr/local/bin
else
    echo "OK: just $(just --version)"
fi

USER_HOME="${HOME:-/root}"
RC_FILE="$USER_HOME/.bashrc"
ALIASES_FILE="$USER_HOME/.aliases"

# -----------------------------
# Ensure alias file exists
# -----------------------------
if [[ ! -f "$ALIASES_FILE" ]]; then
    echo "# User aliases" > "$ALIASES_FILE"
fi

# -----------------------------
# Add or update alias (declarative)
# -----------------------------
set_alias() {
    local name="$1"
    local value="$2"

    if grep -qE "^alias ${name}=" "$ALIASES_FILE"; then
        # Replace only if different
        if ! grep -qE "^alias ${name}='${value//\//\\/}'" "$ALIASES_FILE"; then
            sed -i "s|^alias ${name}=.*|alias ${name}='${value}'|" "$ALIASES_FILE"
            echo "Updated alias: ${name}"
        fi
    else
        echo "alias ${name}='${value}'" >> "$ALIASES_FILE"
        echo "Added alias: ${name}"
    fi
}

# -----------------------------
# Your aliases
# -----------------------------
set_alias dcd    "docker compose down"
set_alias dcpull "docker compose pull"
set_alias dcu    "docker compose up -d"
set_alias dps    "docker ps"
set_alias gst    "git status"
set_alias gaa    "git add ."
set_alias gc     "git commit"
set_alias gp     "git push"

# -----------------------------
# Ensure .bashrc sources aliases
# -----------------------------
if ! grep -qF "source ~/.aliases" "$RC_FILE"; then
    {
        echo ""
        echo "# Load user aliases"
        echo "source ~/.aliases"
    } >> "$RC_FILE"
    echo "Linked ~/.aliases into .bashrc"
fi

# -----------------------------
# Final message
# -----------------------------
echo "bashrc initialized, aliases applied, and packages verified."
echo "NOTE: To activate aliases in this shell, run:"
echo "  source ~/.bashrc"
