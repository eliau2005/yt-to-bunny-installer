# yt-to-bunny-installer

One-command, self-installing edition of the **YouTube → Bunny.net** media pipeline for
Hebrew Torah lessons, operated live over Telegram.

For each entry in `playlist.json` it downloads from YouTube → uploads the video to Bunny
**Stream** → extracts an MP3 → uploads the audio to Bunny **Storage** → writes the resulting
URLs back into `playlist.json`. Everything is controlled from a Telegram bot.

This repo wraps that pipeline with a single bash command that installs **every** dependency
and walks you through a colorful TUI to fill in your `.env`.

## Install (Debian / Ubuntu)

```bash
curl -fsSL https://raw.githubusercontent.com/eliau2005/yt-to-bunny-installer/master/install.sh | bash
```

That command:

1. Installs system packages via `apt`: **ffmpeg**, **aria2** (`aria2c`), **unzip**, **curl**, **git**.
2. Installs **Node.js ≥ 18** (NodeSource) if missing.
3. Installs **Deno** — *mandatory*; it is yt-dlp's JavaScript-challenge solver. Without it every
   YouTube download fails with `No valid formats found (max resolution 0p)`.
4. Installs the latest **yt-dlp** binary to `/usr/local/bin`.
5. Clones this repo (to `~/yt-to-bunny-installer`) and runs `npm install` (axios + dotenv).
6. Runs a **colorful TUI wizard** (`setup.js`) to collect your Bunny + Telegram credentials and
   write `.env` (permissions `600`, secrets masked as you type).
7. Runs a **preflight check** — verifies every tool is on `PATH` and every required env var is set.
8. Installs a **systemd service** (`yt-to-bunny`), enables it, and **starts the bot**.

The installer is **idempotent** — re-run it any time. Already-installed tools are skipped and an
existing `.env` is kept (use `--reconfigure` to edit it).

### Flags

```bash
curl -fsSL .../install.sh | bash -s -- --no-service   # don't install systemd unit
curl -fsSL .../install.sh | bash -s -- --no-start     # install but don't start the bot
curl -fsSL .../install.sh | bash -s -- --reconfigure  # re-run the .env wizard
```

## After install — finish setup in Telegram

The pipeline needs two things you provide at runtime through the bot (never committed):

1. **`cookies1.txt`** — your YouTube auth cookies (Netscape format). Upload the file to the bot.
2. **`playlist.json`** — the work queue. Upload it to the bot, then run it.

Send **`/start`** to the bot to bring up the control buttons.

## Environment variables

The wizard collects these into `.env` (see `.env.example`):

| Var | Required | Purpose |
|---|---|---|
| `BUNNY_LIBRARY_ID` | yes | Bunny **Stream** (video) library ID |
| `BUNNY_API_KEY` | yes | Bunny **Stream** API key |
| `BUNNY_STORAGE_API_KEY` | yes (fatal if missing) | Bunny **Storage** (MP3) key |
| `BUNNY_STORAGE_ZONE_NAME` | yes (fatal if missing) | Bunny Storage zone |
| `BUNNY_PULL_ZONE_URL` | yes (fatal if missing) | Storage pull-zone CDN host (e.g. `my-zone.b-cdn.net`) |
| `TELEGRAM_BOT_TOKEN` | yes | Telegram control bot token (from @BotFather) |
| `TELEGRAM_CHAT_ID` | yes | Target chat/group ID |
| `YOUTUBE_API_KEY` | no | Currently unused by the pipeline |

Re-run the wizard standalone any time:

```bash
cd ~/yt-to-bunny-installer && node setup.js
```

## Managing the service

```bash
sudo systemctl status yt-to-bunny      # is it running?
sudo systemctl restart yt-to-bunny     # restart
sudo systemctl stop yt-to-bunny        # stop
journalctl -u yt-to-bunny -f           # live logs
```

## Manual run (no service)

```bash
cd ~/yt-to-bunny-installer
node bot-listener.js   # Telegram supervisor (normal entry point)
node index.js          # run the pipeline once directly
```

## Requirements recap

- Debian/Ubuntu with `apt` and `systemd`
- Several GB of free disk (full-resolution downloads, ~1.75 GB per 80-min 1080p lesson, swept after MP3 extraction)
- A Bunny.net account (Stream + Storage) and a Telegram bot

See [`CLAUDE.md`](./CLAUDE.md) for the full architecture (two-process file-based IPC, cookie
rotation, concurrency model, Telegram UX).
