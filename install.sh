#!/usr/bin/env bash
set -euo pipefail

# ─────────────────────────────────────────────
#  SSH Kill Switch — Installer
#  Manage SSH keys via Telegram bot
# ─────────────────────────────────────────────

KEYS_DIR="/etc/ssh/keys.d"
KILLED_DIR="/etc/ssh/killed"
SCRIPT_DIR="/opt/ssh-kill-switch"
SERVICE_NAME="ssh-kill-switch"
CHECK_KEYS="/usr/local/bin/ssh-check-keys.sh"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
BOLD='\033[1m'
DIM='\033[2m'
RESET='\033[0m'

step() { echo -e "\n${BLUE}${BOLD}▸${RESET} ${BOLD}$1${RESET}"; }
info() { echo -e "  ${DIM}$1${RESET}"; }
ok()   { echo -e "  ${GREEN}✓${RESET} $1"; }
warn() { echo -e "  ${YELLOW}!${RESET} $1"; }
err()  { echo -e "  ${RED}✗${RESET} $1"; exit 1; }

echo ""
echo -e "${BOLD}  SSH Kill Switch${RESET}"
echo -e "${DIM}  Manage SSH key access via Telegram${RESET}"
echo ""

# ─────────────────────────────────────────────
#  Check requirements
# ─────────────────────────────────────────────

if [[ $EUID -ne 0 ]]; then
  err "This script must be run as root (sudo)"
fi

if ! command -v sshd &>/dev/null; then
  err "sshd not found. Is OpenSSH server installed?"
fi

# ─────────────────────────────────────────────
#  Collect configuration
# ─────────────────────────────────────────────

step "Configuration"

if [[ -t 0 ]]; then
  read -rp "  Telegram Bot Token: " BOT_TOKEN
  read -rp "  Your Telegram Chat ID: " CHAT_ID
else
  echo ""
  err "Interactive terminal required. Run with: curl ... | sudo bash -s"
fi

if [[ -z "$BOT_TOKEN" || -z "$CHAT_ID" ]]; then
  err "Bot token and chat ID are required"
fi

ok "Bot token and chat ID saved"

# ─────────────────────────────────────────────
#  Detect SSH user
# ─────────────────────────────────────────────

step "Detecting SSH user"

SSH_USER="${SUDO_USER:-}"
if [[ -z "$SSH_USER" ]]; then
  read -rp "  Which user should the bot run as? " SSH_USER
fi

SSH_USER_HOME=$(eval echo "~$SSH_USER")
AUTHORIZED_KEYS="$SSH_USER_HOME/.ssh/authorized_keys"

ok "User: $SSH_USER ($SSH_USER_HOME)"

# ─────────────────────────────────────────────
#  Create key directories
# ─────────────────────────────────────────────

step "Creating key directories"

mkdir -p "$KEYS_DIR"
mkdir -p "$KILLED_DIR"
chown "$SSH_USER:$SSH_USER" "$KILLED_DIR"

ok "$KEYS_DIR — stores public keys"
ok "$KILLED_DIR — stores kill markers (owned by $SSH_USER)"

# ─────────────────────────────────────────────
#  Migrate existing authorized_keys
# ─────────────────────────────────────────────

step "Migrating existing SSH keys"

KEY_COUNT=0
if [[ -f "$AUTHORIZED_KEYS" ]]; then
  while IFS= read -r line; do
    # skip empty lines and comments
    [[ -z "$line" || "$line" =~ ^# ]] && continue

    # extract key comment or generate a name
    comment=$(echo "$line" | awk '{print $3}')
    if [[ -z "$comment" ]]; then
      comment="key-$KEY_COUNT"
    fi

    # sanitize filename
    safe_name=$(echo "$comment" | tr -c '[:alnum:]-_' '-' | sed 's/-*$//')

    # handle duplicates
    target="$KEYS_DIR/$safe_name.pub"
    if [[ -f "$target" ]]; then
      safe_name="${safe_name}-${KEY_COUNT}"
      target="$KEYS_DIR/$safe_name.pub"
    fi

    echo "$line" > "$target"
    ok "$safe_name — $(echo "$line" | cut -c1-50)..."
    KEY_COUNT=$((KEY_COUNT + 1))
  done < "$AUTHORIZED_KEYS"

  # backup original
  cp "$AUTHORIZED_KEYS" "${AUTHORIZED_KEYS}.bak"
  info "Backed up original to ${AUTHORIZED_KEYS}.bak"
else
  warn "No authorized_keys found at $AUTHORIZED_KEYS"
fi

if [[ $KEY_COUNT -eq 0 ]]; then
  warn "No keys migrated. Add keys manually to $KEYS_DIR/<name>.pub"
fi

# ─────────────────────────────────────────────
#  Create AuthorizedKeysCommand script
# ─────────────────────────────────────────────

step "Creating key check script"

cat > "$CHECK_KEYS" << 'KEYSCRIPT'
#!/bin/bash
for keyfile in /etc/ssh/keys.d/*.pub; do
  [ -f "$keyfile" ] || continue
  name=$(basename "$keyfile" .pub)
  if [ ! -f "/etc/ssh/killed/$name" ]; then
    cat "$keyfile"
  fi
done
KEYSCRIPT
chmod 755 "$CHECK_KEYS"

ok "$CHECK_KEYS"
info "Returns only keys that don't have a kill marker"

# ─────────────────────────────────────────────
#  Configure sshd
# ─────────────────────────────────────────────

step "Configuring sshd"

SSHD_CONFIG="/etc/ssh/sshd_config"
cp "$SSHD_CONFIG" "${SSHD_CONFIG}.bak"
info "Backed up sshd_config to ${SSHD_CONFIG}.bak"

# remove existing directives
sed -i '/^AuthorizedKeysCommand /d' "$SSHD_CONFIG"
sed -i '/^AuthorizedKeysCommandUser /d' "$SSHD_CONFIG"
sed -i '/^AuthorizedKeysFile /d' "$SSHD_CONFIG"

# find the right place to insert (after Include or at top)
if grep -q '^Include ' "$SSHD_CONFIG"; then
  # insert after the last Include line
  LAST_INCLUDE=$(grep -n '^Include ' "$SSHD_CONFIG" | tail -1 | cut -d: -f1)
  sed -i "${LAST_INCLUDE}a\\
AuthorizedKeysFile /dev/null\\
AuthorizedKeysCommand ${CHECK_KEYS}\\
AuthorizedKeysCommandUser nobody" "$SSHD_CONFIG"
else
  # prepend to file
  sed -i "1i\\
AuthorizedKeysFile /dev/null\\
AuthorizedKeysCommand ${CHECK_KEYS}\\
AuthorizedKeysCommandUser nobody" "$SSHD_CONFIG"
fi

ok "AuthorizedKeysFile → /dev/null"
ok "AuthorizedKeysCommand → $CHECK_KEYS"
ok "AuthorizedKeysCommandUser → nobody"

# validate config
if ! sshd -t 2>/dev/null; then
  cp "${SSHD_CONFIG}.bak" "$SSHD_CONFIG"
  err "sshd config validation failed — restored backup"
fi

ok "sshd config validated"

# ─────────────────────────────────────────────
#  Install Bun (if needed)
# ─────────────────────────────────────────────

step "Checking for Bun"

BUN_PATH=""
if sudo -u "$SSH_USER" bash -c 'command -v bun' &>/dev/null; then
  BUN_PATH=$(sudo -u "$SSH_USER" bash -c 'command -v bun')
  ok "Found bun at $BUN_PATH"
elif sudo -u "$SSH_USER" bash -c 'command -v mise' &>/dev/null; then
  MISE_PATH=$(sudo -u "$SSH_USER" bash -c 'command -v mise')
  if sudo -u "$SSH_USER" "$MISE_PATH" exec -- bun --version &>/dev/null; then
    BUN_PATH="$MISE_PATH exec -- bun"
    ok "Found bun via mise"
  else
    info "Installing bun via mise..."
    sudo -u "$SSH_USER" "$MISE_PATH" use -g bun@latest
    BUN_PATH="$MISE_PATH exec -- bun"
    ok "Installed bun via mise"
  fi
else
  info "Installing bun..."
  sudo -u "$SSH_USER" bash -c 'curl -fsSL https://bun.sh/install | bash'
  BUN_PATH="$SSH_USER_HOME/.bun/bin/bun"
  ok "Installed bun at $BUN_PATH"
fi

# ─────────────────────────────────────────────
#  Create bot script
# ─────────────────────────────────────────────

step "Creating Telegram bot"

mkdir -p "$SCRIPT_DIR"

cat > "$SCRIPT_DIR/bot.ts" << 'BOTSCRIPT'
import { readdir, exists } from "node:fs/promises";
import { unlink } from "node:fs/promises";
import { Bot, InlineKeyboard } from "grammy";

const KEYS_DIR = "/etc/ssh/keys.d";
const KILLED_DIR = "/etc/ssh/killed";
const ALLOWED_CHAT_ID = __CHAT_ID__;

const bot = new Bot("__BOT_TOKEN__");

bot.use(async (ctx, next) => {
  if (ctx.chat?.id !== ALLOWED_CHAT_ID) return;
  await next();
});

async function getKeys() {
  const keys = (await readdir(KEYS_DIR)).filter(f => f.endsWith(".pub")).map(f => f.replace(".pub", ""));
  const killed = new Set(await readdir(KILLED_DIR));
  return keys.map(k => ({ name: k, alive: !killed.has(k) }));
}

async function killKey(name: string) {
  await Bun.write(`${KILLED_DIR}/${name}`, "");
}

async function reviveKey(name: string) {
  const f = `${KILLED_DIR}/${name}`;
  if (await exists(f)) await unlink(f);
}

async function keyExists(name: string) {
  return exists(`${KEYS_DIR}/${name}.pub`);
}

function statusLines(keys: { name: string; alive: boolean }[]) {
  return keys.map(k => `${k.alive ? "🟢" : "🔴"} <code>${k.name}</code>`).join("\n");
}

const html = { parse_mode: "HTML" as const };

async function buildKeyboard() {
  const keys = await getKeys();
  const kb = new InlineKeyboard();
  for (const k of keys) {
    kb.text(`${k.alive ? "🟢" : "🔴"} ${k.name}`, `toggle:${k.name}`).row();
  }
  kb.text("✓ Done", "done");
  return { kb, keys };
}

async function buildActionKeyboard(action: "kill" | "revive") {
  const keys = await getKeys();
  const filtered = action === "kill" ? keys.filter(k => k.alive) : keys.filter(k => !k.alive);
  if (filtered.length === 0) {
    const msg = action === "kill" ? "All keys are already killed." : "All keys are already active.";
    return { kb: null, text: `🔑 ${msg}` };
  }
  const kb = new InlineKeyboard();
  for (const k of filtered) {
    kb.text(k.name, `${action}:${k.name}`).row();
  }
  kb.text("✕ Cancel", "done");
  const verb = action === "kill" ? "kill" : "revive";
  return { kb, text: `🔑 <b>Pick a key to ${verb}:</b>` };
}

bot.command("keys", async (ctx) => {
  const args = ctx.match?.trim().split(/\s+/) ?? [];
  const action = args[0] as "kill" | "revive" | "status" | undefined;
  const keyName = args[1];

  if ((action === "kill" || action === "revive") && keyName) {
    if (!(await keyExists(keyName))) return ctx.reply(`Key <code>${keyName}</code> not found.`, html);
    if (action === "kill") await killKey(keyName);
    else await reviveKey(keyName);
    const emoji = action === "kill" ? "🔴" : "🟢";
    const verb = action === "kill" ? "Killed" : "Revived";
    return ctx.reply(`${emoji} <b>${verb}</b> <code>${keyName}</code>`, html);
  }

  if (action === "status") {
    const keys = await getKeys();
    if (keyName) {
      const k = keys.find(k => k.name === keyName);
      if (!k) return ctx.reply(`Key <code>${keyName}</code> not found.`, html);
      return ctx.reply(`${k.alive ? "🟢" : "🔴"} <code>${k.name}</code>`, html);
    }
    return ctx.reply(`🔑 <b>SSH Keys</b>\n\n${statusLines(keys)}`, html);
  }

  if (action === "kill" || action === "revive") {
    const { kb, text } = await buildActionKeyboard(action);
    if (!kb) return ctx.reply(text, html);
    return ctx.reply(text, { reply_markup: kb, ...html });
  }

  const { kb } = await buildKeyboard();
  await ctx.reply("🔑 Tap a key to toggle access:", { reply_markup: kb, ...html });
});

bot.callbackQuery(/^toggle:(.+)$/, async (ctx) => {
  const name = ctx.match![1];
  if (!(await keyExists(name))) return ctx.answerCallbackQuery(`Key '${name}' not found.`);
  const keys = await getKeys();
  const key = keys.find(k => k.name === name);
  if (key?.alive) await killKey(name);
  else await reviveKey(name);
  const { kb } = await buildKeyboard();
  await ctx.editMessageText("🔑 Tap a key to toggle access:", { reply_markup: kb, ...html });
  await ctx.answerCallbackQuery();
});

bot.callbackQuery(/^(kill|revive):(.+)$/, async (ctx) => {
  const action = ctx.match![1] as "kill" | "revive";
  const name = ctx.match![2];
  if (!(await keyExists(name))) return ctx.answerCallbackQuery(`Key '${name}' not found.`);
  if (action === "kill") await killKey(name);
  else await reviveKey(name);
  const emoji = action === "kill" ? "🔴" : "🟢";
  const verb = action === "kill" ? "Killed" : "Revived";
  await ctx.editMessageText(`${emoji} <b>${verb}</b> <code>${name}</code>`, html);
  await ctx.answerCallbackQuery();
});

bot.callbackQuery("done", async (ctx) => {
  await ctx.editMessageText(`🔑 <b>SSH Keys</b>\n\n${statusLines(await getKeys())}`, html);
  await ctx.answerCallbackQuery();
});

bot.api.setMyCommands([{ command: "keys", description: "Manage SSH keys" }]);
bot.start();
console.log("ssh-kill-switch bot started");
BOTSCRIPT

# replace placeholders
sed -i "s|__BOT_TOKEN__|${BOT_TOKEN}|g" "$SCRIPT_DIR/bot.ts"
sed -i "s|__CHAT_ID__|${CHAT_ID}|g" "$SCRIPT_DIR/bot.ts"

ok "$SCRIPT_DIR/bot.ts"

# ─────────────────────────────────────────────
#  Install dependencies
# ─────────────────────────────────────────────

step "Installing dependencies"

cd "$SCRIPT_DIR"

# init package.json if needed
if [[ ! -f "$SCRIPT_DIR/package.json" ]]; then
  sudo -u "$SSH_USER" bash -c "cd $SCRIPT_DIR && $BUN_PATH init -y" &>/dev/null
fi

sudo -u "$SSH_USER" bash -c "cd $SCRIPT_DIR && $BUN_PATH add grammy" 2>&1 | tail -1
ok "grammy installed"

# ─────────────────────────────────────────────
#  Create systemd service
# ─────────────────────────────────────────────

step "Creating systemd service"

cat > "/etc/systemd/system/${SERVICE_NAME}.service" << SERVICEFILE
[Unit]
Description=SSH Kill Switch — Telegram Bot
After=network.target

[Service]
Type=simple
User=${SSH_USER}
WorkingDirectory=${SCRIPT_DIR}
ExecStart=${BUN_PATH} run ${SCRIPT_DIR}/bot.ts
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
SERVICEFILE

systemctl daemon-reload
systemctl enable "$SERVICE_NAME" &>/dev/null

ok "/etc/systemd/system/${SERVICE_NAME}.service"

# ─────────────────────────────────────────────
#  Start everything
# ─────────────────────────────────────────────

step "Starting services"

systemctl restart sshd
ok "sshd restarted"

systemctl start "$SERVICE_NAME"
ok "$SERVICE_NAME started"

# ─────────────────────────────────────────────
#  Done
# ─────────────────────────────────────────────

echo ""
echo -e "${GREEN}${BOLD}  ✓ SSH Kill Switch installed${RESET}"
echo ""
echo -e "  ${DIM}Keys directory:${RESET}  $KEYS_DIR"
echo -e "  ${DIM}Kill markers:${RESET}    $KILLED_DIR"
echo -e "  ${DIM}Bot script:${RESET}      $SCRIPT_DIR/bot.ts"
echo -e "  ${DIM}Service:${RESET}         $SERVICE_NAME"
echo ""
echo -e "  ${BOLD}Telegram commands:${RESET}"
echo -e "  ${DIM}/keys${RESET}                — toggle keys interactively"
echo -e "  ${DIM}/keys kill <name>${RESET}    — kill a key"
echo -e "  ${DIM}/keys revive <name>${RESET}  — revive a key"
echo -e "  ${DIM}/keys status${RESET}         — show all keys"
echo ""
echo -e "  ${BOLD}Add a new key:${RESET}"
echo -e "  ${DIM}echo 'ssh-ed25519 AAAA...' > $KEYS_DIR/<name>.pub${RESET}"
echo ""
echo -e "  ${BOLD}Uninstall:${RESET}"
echo -e "  ${DIM}sudo systemctl disable --now $SERVICE_NAME${RESET}"
echo -e "  ${DIM}sudo rm -rf $SCRIPT_DIR /etc/systemd/system/${SERVICE_NAME}.service${RESET}"
echo -e "  ${DIM}# Then restore ${SSHD_CONFIG}.bak${RESET}"
echo ""
