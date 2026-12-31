# <img src="site/assets/logo.png" width="48" height="48" alt="" /> Prosody

Prosody is a macOS menu bar app for recording and dictation. Capture system audio, your microphone, or both; save searchable Markdown transcripts; or speak into the text field where you are working. Speech recognition runs on your Mac with your selected model.

**Beta 4 · macOS 15 or later · Apple silicon**

[GitHub Releases](https://github.com/K0g1/Prosody/releases) · [Website](https://k0g1.github.io/Prosody/) · [Handbook](https://k0g1.github.io/Prosody/guide/) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md)

## Install

Prosody 1.2.0 Beta 4 is a public prerelease for Apple silicon Macs running macOS 15 or later. Download `Prosody-1.2.0-beta.4.dmg` and its SHA-256 file from the [GitHub Releases](https://github.com/K0g1/Prosody/releases). Verify the checksum, open the disk image, and drag Prosody to Applications.

This beta is ad-hoc signed and isn't notarized. If macOS blocks it, verify the download first, then use **System Settings → Privacy & Security → Open Anyway** for Prosody. The app downloads speech models separately.

See the [Beta 4 release notes](docs/releases/v1.2.0-beta.4.md) for changes, compatibility notes, and known limitations.

## Record or dictate

- **Set up speech recognition:** Use the first-run guide or **Settings → Models**. Choose **TinyASR** and the language you speak for a 32 to 42 MB download. **Parakeet Unified**, **Parakeet TDT v3**, and **Fluid Speech Pro** are still available. Once the model is installed, recognition works offline.
- **Record:** In **Settings → Audio**, select your source and click **Request Permissions**. Open the menu bar recorder and click **Start Recording**, then **Pause**, **Resume**, or **Finish**.
- **Dictate:** Enable **Accessibility** in **Settings → Dictation** and allow microphone access. Click a text field, hold **Right Command** as you speak, then release. You can start the next dictation while an earlier result is being prepared or delivered; a small queue keeps results in order. Press **Escape** to cancel unfinished dictation.
- **Find and play a transcript:** Open **Transcripts** to search titles and labels, filter by retained audio, or copy plain text or Markdown. Turn on **Include Dictation** to show saved dictations. When audio is available, click a timestamp or drag the timeline; use **Follow Audio** to follow the highlighted passage.
- **Customize:** Use **Settings → Appearance** to choose from 95 themes, including untinted Clear Glass. Use **Tray Elements** to arrange the recorder or **Labels** to set colors, naming patterns, and folders.

See [Using Prosody](docs/USING_PROSODY.md) for shortcuts, transcript recovery, and backups. To revisit setup or turn on automatic update checks, open **Settings → General**. Prosody asks before installing an update.

- **Import and export:** Use **File → Transcribe Audio Files** to import a batch. Shift-click a range in Transcripts, then use **File → Export Transcripts** or **Edit → Copy Transcript Text**.
- **Automate:** Use Prosody actions in Shortcuts or enable the optional CLI in **Settings → General**. See the [CLI skill](docs/skills/prosody-cli/SKILL.md).

## Data and privacy

Audio capture, speech recognition, and the default **Offline Outline** notes run on your Mac. **Local-only mode** is on by default and restricts notes requests to local endpoints. If you turn it off and configure a remote notes provider, that provider receives transcript text and notes context when it generates notes. Transcripts and optional retained audio are saved in your output folders. Provider credentials stay in the macOS Keychain.

## Build from source

Install Xcode, select its Swift 6 toolchain, and install stable Rust with Cargo. Then run this from the checkout:

```sh
./script/build_and_run.sh
```

See the [development guide](docs/DEVELOPMENT.md), [architecture](docs/ARCHITECTURE.md), [contributing guide](CONTRIBUTING.md), and [release validation guide](docs/release-validation.md). For sensitive issues, follow the [security policy](SECURITY.md).

Prosody's source and assets are covered by [LICENSE](LICENSE): **all rights reserved**. This repository is not offered under an open-source license. Third-party notices for FluidAudio and downloadable models are in [Resources/ThirdPartyNotices/README.md](Resources/ThirdPartyNotices/README.md).
