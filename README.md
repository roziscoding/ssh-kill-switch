# ssh-kill-switch

Instantly revoke SSH key access from your phone via Telegram.

```
curl -fsSL https://raw.githubusercontent.com/roziscoding/ssh-kill-switch/master/install.sh | sudo bash -s
```

## How it works

Instead of reading `~/.ssh/authorized_keys` directly, sshd runs a script on every login that checks each key against a kill list. Killing a key = creating a file. Reviving = deleting it. A Telegram bot lets you toggle keys from anywhere.

```
/etc/ssh/keys.d/        ← one .pub file per key
/etc/ssh/killed/        ← empty files = killed keys
/usr/local/bin/ssh-check-keys.sh  ← sshd runs this on login
/opt/ssh-kill-switch/bot.ts       ← Telegram bot (Bun + grammY)
```

## Setup

The installer will:

1. Ask for your **Telegram Bot Token** and **Chat ID**
2. Migrate existing keys from `authorized_keys` into `/etc/ssh/keys.d/`
3. Configure sshd to use `AuthorizedKeysCommand` instead of `AuthorizedKeysFile`
4. Install the Telegram bot and create a systemd service

> **Requires:** Bun (installed automatically if not found) and an existing sshd setup.

### Creating a Telegram bot

1. Message [@BotFather](https://t.me/BotFather) on Telegram
2. Send `/newbot` and follow the prompts
3. Copy the bot token
4. To get your Chat ID, message [@userinfobot](https://t.me/userinfobot)

## Usage

### `/keys`

Opens an inline keyboard — tap a key to toggle its access.

### `/keys kill <name>`

Immediately revokes access for the named key.

### `/keys revive <name>`

Restores access for the named key.

### `/keys status`

Shows the current state of all keys.

### `/keys kill` or `/keys revive`

Shows a picker with the relevant keys.

## Managing keys

Add a new key:

```bash
echo 'ssh-ed25519 AAAA...' > /etc/ssh/keys.d/mykey.pub
```

Remove a key permanently:

```bash
rm /etc/ssh/keys.d/mykey.pub
```

## Uninstall

```bash
sudo systemctl disable --now ssh-kill-switch
sudo rm -rf /opt/ssh-kill-switch /etc/systemd/system/ssh-kill-switch.service
sudo cp /etc/ssh/sshd_config.bak /etc/ssh/sshd_config
sudo systemctl restart sshd
```
