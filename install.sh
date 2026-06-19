#!/usr/bin/env bash
#
# yt-to-bunny-installer — one-command installer for the YouTube → Bunny pipeline.
#
#   curl -fsSL https://raw.githubusercontent.com/eliau2005/yt-to-bunny-installer/master/install.sh | bash
#
# Installs every system dependency (Node, Deno, yt-dlp, aria2c, ffmpeg/ffprobe),
# runs a colorful TUI wizard to write .env, verifies the install, installs a
# systemd service, and starts the Telegram bot.
#
# Target: Debian / Ubuntu (apt). Idempotent — safe to re-run.
#
# Flags:
#   --reconfigure   re-run the .env wizard even if .env already exists
#   --no-service    skip installing the systemd service
#   --no-start      do not start the bot at the end
#   --dir <path>    where to clone the repo (default: $HOME/yt-to-bunny-installer)

set -euo pipefail

REPO_URL="https://github.com/eliau2005/yt-to-bunny-installer.git"
DEFAULT_DIR="${YTB_DIR:-$HOME/yt-to-bunny-installer}"
NODE_MAJOR_MIN=18

RECONFIGURE=0
INSTALL_SERVICE=1
AUTO_START=1
TARGET_DIR=""

# --------------------------------------------------------------------------
# colors
# --------------------------------------------------------------------------
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    BOLD=$'\e[1m'; DIM=$'\e[2m'; RESET=$'\e[0m'
    RED=$'\e[31m'; GREEN=$'\e[32m'; YELLOW=$'\e[33m'
    BLUE=$'\e[34m'; MAGENTA=$'\e[35m'; CYAN=$'\e[36m'; GRAY=$'\e[90m'
else
    BOLD=''; DIM=''; RESET=''; RED=''; GREEN=''; YELLOW=''
    BLUE=''; MAGENTA=''; CYAN=''; GRAY=''
fi

say()   { printf '%s\n' "${*}"; }
step()  { printf '\n%s\n' "${BOLD}${CYAN}▸ ${*}${RESET}"; }
ok()    { printf '  %s\n' "${GREEN}✓${RESET} ${*}"; }
warn()  { printf '  %s\n' "${YELLOW}!${RESET} ${*}"; }
err()   { printf '  %s\n' "${RED}✗${RESET} ${*}" >&2; }
die()   { err "$*"; exit 1; }

banner() {
    printf '\n%s\n' "${MAGENTA}══════════════════════════════════════════════════════════${RESET}"
    printf '%s\n'   "  ${BOLD}${CYAN}YouTube → Bunny${RESET}  ${MAGENTA}·${RESET}  ${CYAN}one-command installer${RESET}"
    printf '%s\n'   "${MAGENTA}══════════════════════════════════════════════════════════${RESET}"
}

# --------------------------------------------------------------------------
# arg parsing
# --------------------------------------------------------------------------
while [ $# -gt 0 ]; do
    case "$1" in
        --reconfigure) RECONFIGURE=1 ;;
        --no-service)  INSTALL_SERVICE=0 ;;
        --no-start)    AUTO_START=0 ;;
        --dir)         shift; TARGET_DIR="${1:-}" ;;
        -h|--help)
            grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) warn "ignoring unknown flag: $1" ;;
    esac
    shift
done

banner

# --------------------------------------------------------------------------
# 1. platform guard + sudo
# --------------------------------------------------------------------------
step "Checking platform"
if ! command -v apt-get >/dev/null 2>&1; then
    die "This installer supports Debian/Ubuntu (apt) only. apt-get not found."
fi
ok "Debian/Ubuntu (apt) detected"

if [ "$(id -u)" -eq 0 ]; then
    SUDO=""
    ok "running as root"
else
    if command -v sudo >/dev/null 2>&1; then
        SUDO="sudo"
        ok "will use sudo for system installs"
    else
        die "Not root and sudo is not installed. Re-run as root or install sudo."
    fi
fi

# --------------------------------------------------------------------------
# 2. apt system dependencies
# --------------------------------------------------------------------------
step "Installing system packages (ffmpeg, aria2, unzip, curl, git)"
export DEBIAN_FRONTEND=noninteractive
$SUDO apt-get update -y
$SUDO apt-get install -y ffmpeg aria2 unzip curl git ca-certificates
ok "apt packages installed"

# --------------------------------------------------------------------------
# 3. Node.js >= 18
# --------------------------------------------------------------------------
step "Ensuring Node.js >= ${NODE_MAJOR_MIN}"
node_ok=0
if command -v node >/dev/null 2>&1; then
    cur="$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)"
    if [ "${cur:-0}" -ge "$NODE_MAJOR_MIN" ]; then
        ok "node $(node -v) already installed"
        node_ok=1
    else
        warn "node $(node -v) is older than v${NODE_MAJOR_MIN}; upgrading"
    fi
fi
if [ "$node_ok" -eq 0 ]; then
    curl -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR_MIN}.x" | $SUDO -E bash -
    $SUDO apt-get install -y nodejs
    ok "node $(node -v) installed"
fi

# --------------------------------------------------------------------------
# 4. Deno (mandatory — yt-dlp's JS-challenge solver)
# --------------------------------------------------------------------------
step "Ensuring Deno (yt-dlp JS-challenge solver — mandatory)"
if command -v deno >/dev/null 2>&1; then
    ok "deno $(deno --version 2>/dev/null | head -n1 | awk '{print $2}') already installed"
else
    $SUDO env DENO_INSTALL=/usr/local sh -c "$(curl -fsSL https://deno.land/install.sh)" -- -y >/dev/null 2>&1 || \
        $SUDO env DENO_INSTALL=/usr/local sh -c "$(curl -fsSL https://deno.land/install.sh)"
    if command -v deno >/dev/null 2>&1; then
        ok "deno installed to /usr/local/bin"
    else
        die "Deno installation failed — the pipeline cannot download from YouTube without it."
    fi
fi

# --------------------------------------------------------------------------
# 5. yt-dlp
# --------------------------------------------------------------------------
step "Ensuring yt-dlp"
if command -v yt-dlp >/dev/null 2>&1; then
    ok "yt-dlp $(yt-dlp --version 2>/dev/null) already installed"
else
    $SUDO curl -fL https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp -o /usr/local/bin/yt-dlp
    $SUDO chmod a+rx /usr/local/bin/yt-dlp
    ok "yt-dlp $(yt-dlp --version 2>/dev/null) installed"
fi

# --------------------------------------------------------------------------
# 6. get the code (clone if running piped/standalone)
# --------------------------------------------------------------------------
step "Locating project files"
SELF="${BASH_SOURCE[0]:-}"
REPO_DIR=""
if [ -n "$SELF" ] && [ -f "$(dirname "$SELF")/bot-listener.js" ]; then
    REPO_DIR="$(cd "$(dirname "$SELF")" && pwd)"
    ok "using existing checkout at $REPO_DIR"
else
    REPO_DIR="${TARGET_DIR:-$DEFAULT_DIR}"
    if [ -d "$REPO_DIR/.git" ]; then
        ok "updating existing checkout at $REPO_DIR"
        git -C "$REPO_DIR" pull --ff-only || warn "git pull failed; continuing with current files"
    else
        ok "cloning into $REPO_DIR"
        git clone --depth 1 "$REPO_URL" "$REPO_DIR"
    fi
fi
cd "$REPO_DIR"

# --------------------------------------------------------------------------
# 7. npm install
# --------------------------------------------------------------------------
step "Installing npm dependencies (axios, dotenv)"
npm install --no-audit --no-fund
ok "node modules installed"

# --------------------------------------------------------------------------
# 8. .env wizard (colorful TUI)
# --------------------------------------------------------------------------
step "Configuring environment (.env)"
run_wizard=1
if [ -f "$REPO_DIR/.env" ] && [ "$RECONFIGURE" -eq 0 ]; then
    warn ".env already exists — keeping it (use --reconfigure to edit)"
    run_wizard=0
fi
if [ "$run_wizard" -eq 1 ]; then
    # Attach a real terminal so the wizard works even under `curl | bash`.
    if [ -e /dev/tty ]; then
        node "$REPO_DIR/setup.js" < /dev/tty
    else
        node "$REPO_DIR/setup.js"
    fi
fi

# --------------------------------------------------------------------------
# 9. preflight check
# --------------------------------------------------------------------------
step "Preflight check"
preflight_fail=0
for t in node yt-dlp deno aria2c ffmpeg ffprobe; do
    if command -v "$t" >/dev/null 2>&1; then ok "tool $t"; else err "MISSING tool $t"; preflight_fail=1; fi
done
if [ -f "$REPO_DIR/.env" ]; then
    while IFS= read -r line; do
        case "$line" in
            ok\ *)      ok "${line#ok }" ;;
            MISSING\ *) err "${line}"; preflight_fail=1 ;;
        esac
    done < <(node -e '
        require("dotenv").config();
        ["BUNNY_LIBRARY_ID","BUNNY_API_KEY","BUNNY_STORAGE_API_KEY","BUNNY_STORAGE_ZONE_NAME","BUNNY_PULL_ZONE_URL","TELEGRAM_BOT_TOKEN","TELEGRAM_CHAT_ID"]
            .forEach(k => console.log((process.env[k] ? "ok env " : "MISSING env ") + k));
    ')
else
    err "MISSING .env"; preflight_fail=1
fi
if [ "$preflight_fail" -ne 0 ]; then
    warn "Preflight reported problems above — fix them, then re-run with --reconfigure."
fi

# --------------------------------------------------------------------------
# 10. systemd service
# --------------------------------------------------------------------------
SERVICE_NAME="yt-to-bunny"
SERVICE_INSTALLED=0
if [ "$INSTALL_SERVICE" -eq 1 ]; then
    if command -v systemctl >/dev/null 2>&1; then
        step "Installing systemd service ($SERVICE_NAME)"
        SVC_USER="${SUDO_USER:-$(id -un)}"
        NODE_BIN="$(command -v node)"
        tmp_unit="$(mktemp)"
        sed -e "s#__USER__#${SVC_USER}#g" \
            -e "s#__DIR__#${REPO_DIR}#g" \
            -e "s#__NODE__#${NODE_BIN}#g" \
            "$REPO_DIR/yt-to-bunny.service" > "$tmp_unit"
        $SUDO cp "$tmp_unit" "/etc/systemd/system/${SERVICE_NAME}.service"
        rm -f "$tmp_unit"
        $SUDO systemctl daemon-reload
        $SUDO systemctl enable "$SERVICE_NAME" >/dev/null 2>&1 || true
        ok "service installed and enabled (user: $SVC_USER)"
        SERVICE_INSTALLED=1
    else
        warn "systemctl not found — skipping service install"
    fi
fi

# --------------------------------------------------------------------------
# 11. start the bot
# --------------------------------------------------------------------------
if [ "$AUTO_START" -eq 1 ]; then
    step "Starting the bot"
    if [ "$SERVICE_INSTALLED" -eq 1 ]; then
        $SUDO systemctl restart "$SERVICE_NAME"
        sleep 1
        if $SUDO systemctl is-active --quiet "$SERVICE_NAME"; then
            ok "service '$SERVICE_NAME' is running"
        else
            warn "service did not stay active — check: journalctl -u $SERVICE_NAME -e"
        fi
    else
        warn "no service installed; start manually with: cd $REPO_DIR && node bot-listener.js"
    fi
fi

# --------------------------------------------------------------------------
# done
# --------------------------------------------------------------------------
printf '\n%s\n' "${GREEN}${BOLD}✓ Done.${RESET}"
say "${GRAY}Project dir:${RESET} $REPO_DIR"
if [ "$SERVICE_INSTALLED" -eq 1 ]; then
    say "${GRAY}Logs:${RESET}        ${CYAN}journalctl -u ${SERVICE_NAME} -f${RESET}"
    say "${GRAY}Restart:${RESET}     ${CYAN}sudo systemctl restart ${SERVICE_NAME}${RESET}"
fi
say "${GRAY}Reconfigure:${RESET} ${CYAN}cd $REPO_DIR && node setup.js${RESET}"
printf '\n%s\n' "${BOLD}Next steps in Telegram:${RESET}"
say "  1. Send ${CYAN}/start${RESET} to your bot."
say "  2. Upload your ${CYAN}cookies1.txt${RESET} (YouTube auth) to the bot."
say "  3. Upload your ${CYAN}playlist.json${RESET} to the bot, then run it."
printf '\n'
