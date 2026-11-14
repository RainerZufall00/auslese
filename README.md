<p align="center">
  <img src="docs/images/icon.png" width="112" alt="Auslese icon">
</p>

<h1 align="center">Auslese</h1>

<p align="center">
  <b>Your briefing. Not your inbox.</b><br>
  A calm RSS reader for iPhone &amp; iPad · iOS 26 · English &amp; German · free · no tracking
</p>

<p align="center">
  <a href="https://apps.apple.com/app/id6816957876">
    <img src="docs/images/app-store-badge.svg" height="54" alt="Download on the App Store">
  </a>
</p>

<p align="center">
  <img src="docs/images/01-briefing.webp" width="24%" alt="Daily briefing with top stories">
  <img src="docs/images/02-in-short.webp" width="24%" alt="In Short: on-device summary of an article">
  <img src="docs/images/03-for-you.webp" width="24%" alt="For You: articles picked by interest, each with a reason">
</p>

## 💡 The idea

Most RSS readers turn your feeds into an inbox: hundreds of unread articles and a red badge that never goes away.
Auslese works the other way around. Every day you get a **calm, limited briefing** from your sources – the top
stories and a selection that suits you. Whatever doesn't fit waits neatly bundled and quietly moves to the archive
over time.

No unread counts. No red badges. No guilt.

## 📰 Your briefing

- **Top Stories** – what your news sources are covering together right now, ranked by how many sources pick up a
  story, not by clicks
- **For You** – a limited, varied selection based on your interests, with only a few articles per source
- **More** – everything else, bundled by source: there when you want it, never in the way
- **Why am I seeing this?** – every article says why it made the cut: *“5 sources reporting”*,
  *“Matches Self-Hosting”* or *“Similar to what you read”*

<p align="center">
  <img src="docs/images/04-vivid.webp" width="24%" alt="Vivid design in dark mode">
  <img src="docs/images/05-topics.webp" width="24%" alt="Browse articles by topic on iPad">
</p>

## ✨ Features

- 📖 **Distraction-free reading** – a clean reader view without ads, pop-ups or trackers
- 🧠 **In Short** – Apple Intelligence summarizes articles in three or four sentences, even ones in another
  language, right on the device, with no cloud involved
- 🔗 **Who else is reporting?** – one tap shows every source covering the same story
- 🧹 **Tidies up with you** – breaking news fades after hours, essays stay for days; sources you no longer read get
  a gentle suggestion to unfollow or show only highlights
- 🚫 **No noise** – hide paywalled articles (or keep them per source if you subscribe); ads and deal posts never
  make it into the briefing
- 🧘 **Reads in peace** – the list doesn't rearrange while you read; new articles wait at the bottom
- 🎨 **Calm or Vivid** – two designs, light and dark, plus a briefing widget for Home and Lock Screen
- 🔍 **Archive & search** – save, share and find any article again with full-text search

## 🚀 Set up in a minute

<p align="center">
  <img src="docs/images/06-setup.webp" width="24%" alt="Pick topics during setup">
  <img src="docs/images/07-private.webp" width="24%" alt="No account, no tracking">
</p>

1. Pick topics like tech, self-hosting, science, cooking or cycling – Auslese suggests matching English and German
   sources from its catalog, plus local news for regions in Germany, Austria and Switzerland.
2. Add your own sources by link. Auslese finds the feed itself, also for YouTube channels, Mastodon and Bluesky
   profiles or subreddits.
3. Coming from another reader? Import your subscriptions via **OPML** – and export them any time. Your
   subscriptions belong to you.

**Needs:** iOS / iPadOS 26 · Apple Intelligence for *In Short* summaries (optional)

## 🔒 Private by design

No account, no server, no analytics, no tracking, no ads. Everything Auslese learns about your interests stays on
your device. Optionally, your sources and settings can be backed up end-to-end encrypted in your own iCloud, and
saved articles synced between your devices.

[Privacy Policy](https://rainerzufall00.github.io/auslese/privacy/) ·
[Datenschutzerklärung](https://rainerzufall00.github.io/auslese/datenschutz/)

## 💬 Feedback

[Support page](https://rainerzufall00.github.io/auslese/support/en/) ·
[Hilfe auf Deutsch](https://rainerzufall00.github.io/auslese/support/) ·
[Open an issue](https://github.com/RainerZufall00/auslese/issues/new) for questions, bugs or wishes.

This repository holds the app's source code as well as its website, support pages and privacy policy (`docs/`, served via GitHub Pages).

## 🛠 Build

Open `Auslese.xcodeproj` in Xcode 27 or later and run the `Auslese` scheme. To run it on a device, copy
`Config/Local.xcconfig.example` to `Config/Local.xcconfig` and enter your own team; iCloud backup also needs your
own iCloud container. Store builds are made with Xcode Cloud; every push and pull request is compiled by GitHub
Actions (`.github/workflows/ci.yml`). `CLAUDE.md` describes the architecture in detail (German).

## 📄 License

[MIT](LICENSE)

## ☕ Support

Auslese is free, without ads or subscriptions. If it makes your daily reading a little calmer, you can buy me a
coffee:

<a href="https://buymeacoffee.com/rainerzufall00">
  <img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" height="50" alt="Buy Me a Coffee">
</a>
