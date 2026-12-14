# NewsFire

A fast, native RSS reader for macOS, written in Swift and SwiftUI. Free, no account, no tracking.

NewsFire keeps your subscriptions and articles on your Mac. It can write a short daily briefing of your feeds with Apple Intelligence, a local Ollama model or (optionally) a cloud model you bring your own API key for.

## Features

**Reading**
- RSS, Atom and JSON Feed, with automatic feed discovery when you paste a website address
- Groups, unread and favorites views, search
- Reader View: loads the full article from the website without ads and navigation
- Your own fonts: pick any font installed on your Mac for titles and for text separately (also used in the article list, with bold titles and light previews), plus an adjustable text size
- Offline archive per feed, so opened articles stay readable without a connection
- Day sections, site icons and article thumbnails in the list (from the feed's media tags, or the first image in the article)
- YouTube channel feeds: video thumbnail, description and a link to watch on YouTube

**Staying on top of things**
- Rules: mute, favorite or notify by words in the title, summary or author, optionally per feed
- Topics: follow a story or subject by words, with its own sidebar entry and optional notifications
- Notifications per feed, Dock badge and an optional menu bar item
- iCloud sync (beta, off by default): feeds, their groups and the read articles stay the same on all your Macs
- Three widgets (small, medium, large): **Unread** (everything, or one group, topic or saved search that you choose),
  **Counters** (unread numbers per group, topic, saved search or feed) and **Top Stories** (the stories most sources report on)
- Shortcuts actions through App Intents
- `feed://` and `feeds://` links open in NewsFire
- OPML import and export

**Digest**
- "What's the news today": a briefing for all feeds, one group or one feed, for the last 24 hours, 3 days or 7 days
- Engines: Apple Intelligence (on this Mac), Ollama (local or on your network), Anthropic, or any OpenAI-compatible server
- Top stories: articles about the same event are grouped, even across feeds, and ranked by how many sources reported them. With an engine ready, the model decides what belongs together; without one, matching words do
- Storage: offline articles are limited (default 1 GB, changeable in Settings), pictures to 300 MB; sizes are shown in Settings
- Saving and finding: Save Page (⌥⌘S) keeps any web page for offline reading, saved searches stay in the sidebar, Feed Diagnostics shows slow and failing feeds
- Per feed: open articles in Reader View or in the feed's own content; Read Aloud for any article
- Reading: five colour themes (System, Paper, Sepia, Slate, Night) that only change the article, text weight, size, line spacing, text width, paragraph spacing, hyphenation and justified text; all in Settings or in the Aa popover while reading
- Keyboard (click the article list first): J/K next/previous, Space scrolls and moves on, M read, S favorite, R reader view, O original, / search, G then U/F/A to jump to Unread/Favorites/All, ? shows all shortcuts; ⌘+ ⌘- ⌘0 change the text size, ⇧⌘F stars the open article, ⌥⌘A opens Ask Your Feeds
- Feeds that fail twice in a row are marked in the sidebar, with a bar at the bottom ("Details", "Try Again") and the reason in the feed's settings
- "For you" in the digest: articles that match your followed topics or the words that stand out in your favorites (from about 8 starred articles), worked out on your Mac without AI; with an engine they also get room in the briefing
- Ask Your Feeds (⌥⌘A, or the speech-bubble button): type a question; the model first reads the headlines of the last 7, 14 or 30 days to pick the relevant articles (in any language), then writes the answer from those articles only, with numbered citations that open the articles. Needs an engine; nothing is saved
- Without an engine, the digest shows top stories (or recurring topics) and headlines grouped by feed
- Read Aloud (optional, off by default): the system speech synthesizer reads the digest while you keep working. The voice follows the digest's language, and you can choose any installed voice and the speed. Everything stays on your Mac
- Off by default. Cloud engines stay off until you add your own API key and confirm what is sent

## Requirements

- macOS 26.6 or later (as set in the project)
- Xcode with the macOS 26 SDK or later to build
- Apple Intelligence digests need a Mac that supports it. Everything else works without it.

## Build

1. Open `NewsFire.xcodeproj` in Xcode.
2. In *Signing & Capabilities* choose your team for both targets, **NewsFire** and **WidgetExtension**.
3. Both targets share the App Group `group.eu.hansolo.NewsFire`. If you build under a different bundle identifier, change the App Group in both targets and in `NewsFire/Shared/Storage.swift`.
4. Both targets need the *App Sandbox* capability. The app also needs *Outgoing Connections (Client)* and *User Selected File: Read/Write* (OPML import and export).
5. Run the **NewsFire** scheme.

If the widget does not show up in the widget gallery after a rebuild, run the app once from `/Applications`, make sure only one copy of NewsFire is installed, and see [Widget troubleshooting](#widget-troubleshooting).

## Project layout

| Folder | Contents |
|---|---|
| `NewsFire/Models` | SwiftData models: `Feed`, `Folder`, `Article` |
| `NewsFire/Services` | Feed fetching and parsing, feed discovery, sync, OPML, notifications, App Intents |
| `NewsFire/Speech` | Read-aloud for the digest (system speech synthesizer) |
| `NewsFire/Reader` | Reader View script, extraction and the offline store |
| `NewsFire/Rules` | Rules for muting, favoriting and notifying |
| `NewsFire/Topics` | Followed topics: matcher, store, editor |
| `NewsFire/AI` | Digest engine and the Apple Intelligence, Ollama, Anthropic and OpenAI-compatible clients, Keychain access |
| `NewsFire/Design` | Image and site icon cache, shared views, the flame mark |
| `NewsFire/Shared` | Code shared with the widget (storage, widget snapshot) |
| `NewsFire/Views` | SwiftUI views |
| `Widget` | WidgetKit extension |
| `docs` | Privacy policy and support page (published with GitHub Pages) |

## Privacy

NewsFire has no accounts, no analytics and no tracking, and it contains no third-party SDKs. Feeds and articles are loaded directly from the publishers. The privacy policy is in [`docs/privacy.html`](docs/privacy.html) (English) and [`docs/datenschutz.html`](docs/datenschutz.html) (German).

Article text leaves your Mac for a digest only if you choose a cloud engine or a server that is not on your Mac. API keys are stored in the macOS Keychain.

## Widget troubleshooting

- Open NewsFire once so it can save a snapshot of your unread headlines for the widget.
- The widget data is rewritten about a second after the last change (sync, article read). Top stories are recalculated at most every ten minutes.
- Check that the extension is enabled: `pluginkit -mAvv -i eu.hansolo.NewsFire.Widget`. A leading `+` means enabled; `pluginkit -e use -i eu.hansolo.NewsFire.Widget` enables it.
- `killall chronod NotificationCenter` makes macOS reload widget data.
- Two copies of the app with the same bundle identifier (for example an old build in `/Applications`) confuse macOS. Keep one.

