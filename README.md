<h1 align="center">ssh-kill-switch</h1>

<p align="center">
  <b>Instantly revoke SSH key access from your phone via Telegram.</b>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/runtime-Bun-f9f1e1?logo=bun" alt="Bun">
  <img src="https://img.shields.io/badge/bot-grammY-009dca?logo=telegram" alt="grammY">
  <img src="https://img.shields.io/badge/platform-Linux-333?logo=linux&logoColor=white" alt="Linux">
</p>

---

```bash
curl -fsSL https://about.rjmunhoz.me/ssh-kill-switch/install.sh | sudo bash -s
```

## How it works

```mermaid
flowchart LR
    subgraph Phone
        TG["Telegram App"]
    end

    subgraph Server
        Bot["Kill Switch Bot"]
        KD["/etc/ssh/killed/"]
        CK["ssh-check-keys.sh"]
        KF["/etc/ssh/keys.d/"]
        SSHD["sshd"]
    end

    Client(("SSH Client")) -- login --> SSHD
    SSHD -- runs --> CK
    CK -- reads --> KF
    CK -- checks --> KD
    CK -- "returns allowed keys" --> SSHD

    TG -- "/keys kill laptop" --> Bot
    Bot -- "touch killed/laptop" --> KD

    style KD fill:#e74c3c,color:#fff,stroke:none
    style KF fill:#2ecc71,color:#fff,stroke:none
    style Bot fill:#0088cc,color:#fff,stroke:none
    style TG fill:#0088cc,color:#fff,stroke:none
```

Instead of reading `~/.ssh/authorized_keys`, sshd runs a script on every login attempt that checks each key against a kill list. Killing a key = creating a file. Reviving = deleting it.

| Path | Purpose |
|------|---------|
| `/etc/ssh/keys.d/*.pub` | One file per authorized key |
| `/etc/ssh/killed/` | Empty marker files for killed keys |
| `/usr/local/bin/ssh-check-keys.sh` | Called by sshd on every login |
| `/opt/ssh-kill-switch/bot.ts` | Telegram bot (Bun + grammY) |

## Setup

The installer will:

1. Ask for your **Telegram Bot Token** and **Chat ID**
2. Migrate existing keys from `authorized_keys` into `/etc/ssh/keys.d/`
3. Configure sshd to use `AuthorizedKeysCommand` instead of `AuthorizedKeysFile`
4. Install the Telegram bot as a systemd service

> **Requires:** Bun (installed automatically if not found) and an existing sshd setup.

### Creating a Telegram bot

1. Message [@BotFather](https://t.me/BotFather) on Telegram
2. Send `/newbot` and follow the prompts
3. Copy the bot token
4. To get your Chat ID, message [@userinfobot](https://t.me/userinfobot)

## Usage

| Command | Description |
|---------|-------------|
| `/keys` | Interactive keyboard — tap to toggle |
| `/keys kill <name>` | Immediately revoke access |
| `/keys revive <name>` | Restore access |
| `/keys status` | Show all keys and their state |
| `/keys kill` | Pick a key to kill |
| `/keys revive` | Pick a key to revive |

## Managing keys

```bash
# Add a new key
echo 'ssh-ed25519 AAAA...' > /etc/ssh/keys.d/mykey.pub

# Remove a key permanently
rm /etc/ssh/keys.d/mykey.pub
```

## Uninstall

```bash
sudo systemctl disable --now ssh-kill-switch
sudo rm -rf /opt/ssh-kill-switch /etc/systemd/system/ssh-kill-switch.service
sudo cp /etc/ssh/sshd_config.bak /etc/ssh/sshd_config
sudo systemctl restart sshd
```
