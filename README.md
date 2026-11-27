# PS5

Watch and record your PS5 broadcasts in IINA, on your own Mac.

## Features

- **Broadcast:** Start a Twitch broadcast on the PS5, and the plugin plays it in an IINA window with
  the title "PS5". The stream stays on your local network and does not go to Twitch. Low-latency
  playback is on by default.
- **Record:** Turn on **Record PS5 broadcasts** in the preferences to save each broadcast as an MP4
  file in `~/Movies/PS5`. The plugin copies the streams with FFmpeg and does not re-encode them.

## How it works

1. `dnsmasq` answers the DNS queries of the PS5 and points the Twitch ingest hosts
   (`contribute.live-video.net`, `global-contribute.live-video.net`, `live.twitch.tv`) at this Mac.
   `ingest.twitch.tv` is left alone, because the PS5 checks its certificate over HTTPS.
2. The PS5 pushes plain RTMP to `mediamtx` on port 1935.
3. The plugin opens the stream in a new IINA window.

This uses the method from
[Hijacking the PS5's RTMP Stream](https://yashgarg.dev/posts/hijacking-ps5-rtmp-stream/) by Yash
Garg. The idea was first demoed in
[ephraimduncan/ps5-discord](https://github.com/ephraimduncan/ps5-discord).

## Requirements

- IINA 1.4.0 or newer
- [Homebrew](https://brew.sh)
- A Mac and a PS5 on the same network, and a Twitch account linked on the PS5
- FFmpeg, only to record broadcasts
- Node.js 22 or newer and pnpm 11 for local development

> [!NOTE]
> **Run PS5 Setup** checks each dependency. It installs `mediamtx` and `dnsmasq` with Homebrew
> only when they are missing, and it uses the installed copy when they are present. The setup does
> not install Homebrew or FFmpeg. Install Homebrew first, and install FFmpeg with
> `brew install ffmpeg` if you want to record.

> [!IMPORTANT]
> The plugin runs shell scripts, and IINA does not give them your shell `PATH`. The scripts look
> for Homebrew in `/opt/homebrew/bin/brew` (Apple Silicon) and `/usr/local/bin/brew` (Intel), and
> for `mediamtx` in the Homebrew `bin` folders. Check these preferences if your tools are in other
> places:
>
> - **ffmpeg path**: the full path to the FFmpeg binary. When the path is not valid, the plugin
>   tries `/opt/homebrew/opt/ffmpeg-full/bin/ffmpeg`, `/opt/homebrew/bin/ffmpeg`, and
>   `/usr/local/bin/ffmpeg`.
> - **Recording folder**: the folder for MP4 files. The default is `~/Movies/PS5`.
> - **Mac IP address**: leave it blank to detect the address. Set it if the Mac has more than one
>   network interface.

## Installation

1. Open IINA → Settings → Plugins.
2. Choose **Install from GitHub** and enter:
   `https://github.com/5thDimensionalVader/iina-ps5`
3. Enable **PS5**.

## Setup

Do this one time. It is safe to run again. Run it while the receiver is stopped.

1. In IINA, choose Plugins → **Run PS5 Setup**. macOS asks for an administrator password one time.
   The setup does these steps:
   - Installs `mediamtx` and `dnsmasq` with Homebrew, if they are missing.
   - Copies `dnsmasq` to `/Library/Application Support/com.ps5.iina-plugin/` and installs the
     LaunchDaemon `com.ps5.iina-plugin.dns` that runs it.
   - Adds macOS firewall rules for `mediamtx` and the `dnsmasq` copy, if the firewall is on.
2. Write down the IP address that the setup shows.
3. On the PS5, go to Settings → Network → Settings → Set Up Internet Connection. Highlight your
   network, push the Options button, and choose Advanced Settings → DNS Settings → Manual. Set
   Primary DNS to the IP address of this Mac and Secondary DNS to `1.1.1.1`.
4. Reserve the IP address of this Mac in your router. If the address changes, the PS5 cannot find
   the receiver.

The DNS service runs a copy of `dnsmasq`, so a `brew upgrade` does not break it. After a
`brew upgrade` of `mediamtx` or `dnsmasq`, run **Run PS5 Setup** again. A firewall rule belongs to
the versioned Homebrew path of a binary, so an upgrade breaks the rule.

To remove the DNS service, choose Plugins → **Remove PS5 DNS Service**. macOS asks for an
administrator password. The removal stops `dnsmasq`, unloads the service, removes the firewall rule
of the `dnsmasq` copy, and deletes the service files. It does not remove the Homebrew packages or
the `mediamtx` firewall rule.

## Use

1. In IINA, choose Plugins → **Start PS5 Receiver**. macOS does not ask for a password. To start
   the receiver with IINA, turn on **Start the PS5 receiver when IINA starts** in the preferences.
2. On the PS5, choose Create → Broadcast → Twitch → Go Live. A window with the title "PS5" opens.
3. To stop, choose Plugins → **Stop PS5 Receiver** or quit IINA. The PS5 ends its broadcast when
   the receiver stops. This is expected.

Start the receiver before you start a broadcast. If the receiver does not operate, the PS5 uses its
Secondary DNS and the broadcast goes to Twitch.

> [!CAUTION]
> The stream key of your Twitch account is part of the stream address. The plugin does not show or
> log the address, and it removes the key from `run/mediamtx.log`. But the name of the raw
> recording folder contains the key while a broadcast records. Do not share the plugin data folder.

## Recording

Turn on **Record PS5 broadcasts** in the preferences. Set the recording folder and the FFmpeg path
if the defaults do not apply. Both `ffmpeg-full` and plain `ffmpeg` work. Restart the receiver
after you change a preference.

The name of a file is `PS5 YYYY-MM-DD HH-MM-SS.mp4`, from the start time of the recording. If the
name exists, the plugin adds ` (2)`, ` (3)`, and so on. A recording uses about 3 GB for each hour.

A network drop on the PS5 can split one broadcast into two files. **Stop PS5 Receiver** saves the
file of the current broadcast. If FFmpeg or the recording folder is not available, the plugin keeps
the raw files and saves them the next time the receiver starts. If a save fails, the plugin keeps
the file with the extension `.failed.mp4` and writes a line to `run/recording.log` in the plugin
data folder.

## Preferences

Open IINA → Settings → Plugins → PS5 → Preferences. An invalid value falls back to the default.

| Preference               | Default                                                                     |
| ------------------------ | --------------------------------------------------------------------------- |
| Start receiver with IINA | Off                                                                         |
| RTMP port                | `1935`                                                                      |
| Mac IP address           | Blank (detect automatically)                                                |
| DNS redirect             | On                                                                          |
| Upstream DNS servers     | `1.1.1.1,8.8.8.8`                                                           |
| Twitch hosts             | `contribute.live-video.net,global-contribute.live-video.net,live.twitch.tv` |
| Window title             | `PS5`                                                                       |
| Low latency              | On                                                                          |
| Record broadcasts        | Off                                                                         |
| Recording folder         | `~/Movies/PS5`                                                              |
| ffmpeg path              | `/opt/homebrew/opt/ffmpeg-full/bin/ffmpeg`                                  |

## Local development and testing

Requirements: macOS, Node.js 22 or later, pnpm 11, and Homebrew.

```sh
pnpm install
pnpm check
```

PS5 is organized as a pnpm workspace:

- `@ps5/contracts` contains the typed messages shared by the plugin entries and the webview.
- `@ps5/plugin` contains the TypeScript IINA runtime bundled with esbuild: a main entry
  (`dist/index.js`) for each player window and a global entry (`dist/global.js`) that runs the
  receiver. The shell scripts in `packages/plugin/scripts/` are bundled into the global entry,
  written to the plugin data folder at run time, and run with `/bin/zsh`.
- `@ps5/ui` contains the React and TypeScript sidebar bundled with Vite.

To test the checkout directly in IINA, first uninstall the GitHub copy so IINA does not load two
plugins with the `com.ps5.iina-plugin` identifier. Make the IINA plugin CLI available if it is not
already on your `PATH`:

```sh
ln -s /Applications/IINA.app/Contents/MacOS/iina-plugin /usr/local/bin/iina-plugin
```

Then build and link the development checkout:

```sh
pnpm iina:link
```

Restart IINA after linking or rebuilding. Remove the development link with:

```sh
pnpm iina:unlink
```

Other useful commands:

```sh
pnpm dev        # preview the sidebar UI in a browser
pnpm build      # create and validate the production bundle in dist/
pnpm typecheck  # type-check every workspace package
pnpm test       # run plugin unit tests
pnpm lint       # run ESLint
pnpm format     # format source and configuration files
```

The production `dist/` bundle must be committed, because IINA installs the plugin directly from the
GitHub repository. These files are generated artifacts. Edit the sources under `packages/` and run
`pnpm build` instead of editing `dist/` directly.
