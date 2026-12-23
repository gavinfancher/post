# post

A native macOS email client for Gmail, built for privacy. It talks to the Gmail API and nothing
else: no server in between, no analytics, and the only mail on disk is an encrypted cache you can
turn off or clear. Remote images and trackers are
blocked until you say otherwise. It looks like the rest of my apps: dark, calm, dense but readable,
with coral as this app's accent.

<!-- TODO(gavin): rewrite this intro in your own words: why you built it, what bugged you about other clients. -->

## Privacy, concretely

- **A built-in Google client, or your own.** A copy of post built with `Resources/oauth-client.json`
  (made by `post client bundle`, never committed) signs in with one button. Anyone can still use a
  client from their own Google Cloud project instead (setup screen › "Use your own…"). Until the
  client's project passes Google's verification, Google caps it at 100 users and shows an
  "unverified app" warning at sign-in.
- **Two permissions:** `gmail.modify` (read, send, label, move to Trash) and `gmail.settings.basic`,
  which post uses only for Gmail's filters (that's how rules run). Untick the second at sign-in and
  everything but rules still works. post can't permanently delete mail or read contacts.
- **Secrets in the keychain**: tokens, the OAuth client and the cache key. Settings live in a plain
  JSON file (below). Mail you've looked at lives in the local cache, encrypted with AES-GCM; turn it
  off and nothing of your mail is kept. Attachments you preview go to a temporary folder that's
  emptied on quit. Network requests use ephemeral sessions (no cookies, no HTTP cache).
- **Messages render in a locked-down web view:** JavaScript off, a non-persistent data store, a
  strict Content-Security-Policy, a content blocker that refuses every http(s) load, and a sanitizer
  that strips scripts, frames, forms, `<link>`/`<meta>`/`<base>` and event handlers first.
- **Remote images blocked by default.** One click loads them for a message; "Always for sender"
  trusts a sender, unless Gmail couldn't verify that it was really them.
- **Tracking pixels removed** even when images load (known tracker hosts, 1×1 and hidden images,
  open-tracking paths). The message says what it blocked and from whom.
- **Links are cleaned** (`utm_*`, `fbclid`, `gclid`, `mc_eid`, HubSpot params, …) and unwrapped
  (Google, Outlook safe links, Facebook redirects). Every click goes through post first. It asks
  before opening a link whose text names a different site, one that goes through a click tracker,
  plain http, or anything from a sender that failed Gmail's checks.
- **Sender checks:** SPF/DKIM/DMARC from Gmail's own Authentication-Results header (a check mark
  or a warning), plus warnings when a display name pretends to be another address or replies go
  somewhere else.
- **Plain-text sending.** Nothing in a message you send can track the reader.
- **Notifications** can show everything, the sender only (the default), or just "New mail".

## Features

- Several Gmail accounts, each with a color, plus unified Inbox, Unread, Starred, Sent and Drafts.
- Each account's Inbox, Starred, Sent, Drafts, Unread, Important, All Mail, Spam, Trash, and your
  labels (nested with `/`), with unread counts. Make labels from the sidebar.
- A three-pane window. The list is grouped Today / Yesterday / This week / month, with unread dots,
  stars, label chips and attachment clips. Click, ⌘-click and ⇧-click to select several.
- Conversations show as cards. Read messages collapse, quoted text is hidden until you ask, and
  embedded (`cid:`) images load inline.
- Archive, trash, restore, spam, not spam, read or unread, star, label, move. Each one happens
  right away, with **Undo** (⌘Z or `z`). When the open conversation leaves the list, the next one opens.
- Search with Gmail's own syntax (`from:`, `has:attachment`, `older_than:7d`, …).
- Compose, reply, reply all and forward (forwarding keeps attachments), each in its own window.
  Drafts save to Gmail as you type, attachments can be dropped in, addresses autocomplete from mail
  you've seen, and each account can have a signature and a display name.
- **Undo send** (5 s by default; off, 10, 20, 30).
- **Unsubscribe:** RFC 8058 one-click (no page opens), an unsubscribe email, or the sender's page.
- Attachments open in Quick Look or save to disk. "Show original" and "Save as .eml" for any message.
- New-mail checks through Gmail's history API (every minute by default), notifications, a Dock
  badge, and an optional menu bar extra.
- Gmail-style single-key shortcuts: `j/k`, `e`, `#`, `!`, `s`, `u`, `r/a/f`, `c`, `/`,
  `g`+`i/s/t/d/e/a/u` (e: Archive), `;`, `z`, `v` (move to folder). Apple Mail-style ⌘ shortcuts in the menus. The full list is in
  Settings → Shortcuts.
- Registers as a `mailto:` handler (choose it in Apple Mail → Settings → Default email reader).

## Config

Every setting is in one JSON file, and Settings (⌘,) is just a view of it:

    $POST_CONFIG, else $XDG_CONFIG_HOME/post/config.json, else ~/.config/post/config.json

It's written with every default on first launch, pretty-printed with sorted keys, so it diffs well and
can live in a dotfiles repo. Missing keys use their defaults and numbers are clamped to sane ranges,
so a file with one setting in it is fine. Edits apply to a running post at once, because the file is
watched with kqueue rather than polled. If the file doesn't parse, post keeps the last good settings and
shows the error (with the key's path) in Settings → Config. Hover over any setting in the Settings
window to see its key.

| section | keys |
| --- | --- |
| `privacy` | `loadRemoteContent`, `blockTrackers`, `cleanLinks`, `confirmLinks` (always/suspicious/never), `trustedSenders` |
| `reading` | `conversations` (false: one row per email), `markReadOnOpen`, `showSnippets`, `hideQuotedText`, `newestFirst`, `expandThreads`, `darkMail` (auto, always, off), `darkMailSenders` (the same by sender: `{"news@example.com": "always"}`), `hoverActions` (buttons on a hovered email, left to right: read, archive, trash, star, spam, move) |
| `appearance` | `mode` (dark, light, system), `accent` (coral, red, orange, amber, yellow, lime, green, mint, teal, cyan, sky, blue, indigo, violet, purple, pink, rose, sand, graphite, or `"#rrggbb"`), `icon` (night, day, solid, glow, mono), `iconColor` (`"app"` to follow the accent, or a color like `accent`) |
| `rules` | Gmail filters, declared here and made in Gmail by post: `{"name": "DoorDash", "account": "…" (optional), "enabled": true, "when": {"from", "to", "subject", "words", "without", "hasAttachment"}, "then": {"folder" (none: Archive), "keepInInbox" (leave it in the inbox, with the folder as a label; off: out of the inbox), "markRead", "star", "important", "neverSpam", "trash", "forward"}}` |
| `sidebar` | `favorites` (`{"box": "inbox"}`, `{"account": "…", "folder": "org/homelab", "name": "Homelab"}`), `showAllAccounts`, `allAccounts`, `boxes`, `more`, `showFolders`, `hiddenFolders`, `counts` (unread, none), `density` (compact, comfortable, spacious), `showIcons`, `showAccountColors`, `sectionTitles`, `sections` (order of favorites, allAccounts, accounts), `names` (your own names: `{"inbox": "Incoming", "more": "Other", "me@gmail.com": "personal"}`), `folderOrder`, `closedFolders`, `closedAccounts` |
| `sending` | `undoSendSeconds` |
| `sync` | `pollSeconds` (default 15), `pageSize`, `concurrency` |
| `notifications` | `enabled`, `detail` (full/senderOnly/none), `dockBadge`, `menuBarExtra` |
| `keys` | `singleKey` |
| `cache` | `enabled`, `encrypt`, `maxSizeMB`, `attachments`, `maxAttachmentMB`, `loadDays` (load this many days of mail ahead; default 30, 0 for none), `prefetch` |
| `accounts` | a list of `{email, color, name, signature}` |

The same binary is also a command-line tool (`make cli` links it to `~/.local/bin/post`):

```sh
post config show                               # everything, defaults filled in
post config get sync.pollSeconds
post config set privacy.loadRemoteContent false
post config set accounts.0.signature "Gavin"   # not JSON, so taken as a string
post config reset cache.maxSizeMB              # or no key: everything but accounts
post config edit                               # $EDITOR, then validates
post config check                              # exit 1 if post can't use the file
post cache stats
post cache clear
```

## Cache and performance

The cache is SQLite at `~/Library/Caches/com.gavinfancher.post/mail.sqlite` (`POST_CACHE_DIR`
overrides it), in a 0700 folder. Each payload is JSON, compressed with LZFSE, then sealed with
AES-GCM. Past `maxSizeMB` it drops the least recently used messages and attachments. Clearing it
(from Settings, the Mailbox menu or `post cache clear`) deletes everything and replaces the key.

How it stays fast and cheap:

- **Lists are diffed, not refetched.** `threads.list` returns each thread's `historyId`; only
  threads whose id moved since they were cached get a metadata request. An unchanged inbox costs one
  small request per account. The cached first page paints before the network answers.
- **Threads open from the cache**, then a `format=minimal` request (ids and labels, no bodies)
  confirms what's current, and only new messages download. Messages never change in Gmail; labels
  always come from the server.
- **Polling is one history request per account.** Only the labels a change touched are recounted.
  At launch, history since the last run replaces a full label refresh.
- **Loading ahead**: the last `cache.loadDays` days download in the background, newest first, and pick up
  where they left off. It stops at 85% of `maxSizeMB`. The sidebar shows how far along it is.
- **Prefetch**: the top unread conversations, and the one below whatever you open.
- **Partial responses** (`fields=`) on every call, gzip, HTTP/2, bounded concurrency
  (`sync.concurrency`), backoff on 429/5xx.
- **Rendering**: HTML is sanitized off the main thread and kept in an in-memory cache. Plain-text
  mail is native text with no web view. Every web view shares one in-memory data store.
- At idle post uses no CPU between polls. The demo uses about 130 MB.

`log stream --predicate 'subsystem == "com.gavinfancher.post"' --level debug` shows every Gmail
request with its status, size and time, plus cache trims.

## Stack

Swift 6 / SwiftUI, macOS 15+, Swift Package Manager. No dependencies outside Apple's SDK.
Native was the point, so this is an exception to my usual FastAPI + static frontend stack, the way
speed is a Go exception.

- `Sources/PostKit/`: no UI. Config file, the SQLite cache, the Gmail REST client, OAuth (PKCE + loopback), keychain, MIME parsing
  and building (RFC 2047 headers, charsets, multipart), reply logic, the HTML sanitizer, tracker
  list, link cleaner, and the demo mailbox.
- `Sources/Post/`: the SwiftUI app. `Model/AppModel.swift` holds the state and actions, and `Views/` holds the UI.
- `Tests/PostKitTests/`: parsing, building, sanitizing, link cleaning, config, the cache (including
  encryption), history parsing, and the demo end to end.

## Run it

```sh
make demo     # two made-up accounts, entirely offline
make test     # all the tests: PostKit, and the app on made-up accounts
make app      # build/post.app (notifications and mailto: only work from the app bundle)
# once: an Apple Development certificate (free; Xcode > Settings > Accounts > Manage Certificates),
# so rebuilds keep their keychain access. Without one, each rebuild asks you to sign in again.
make install  # copy it into /Applications
make cli      # link the post command into ~/.local/bin
make run      # from source, with your accounts
```

The first time with real accounts, the setup screen walks through [making the Google
client](docs/google-setup.md). Each rebuild is signed ad hoc, so macOS asks once per rebuild whether
post may read its keychain items. Choose "Always Allow".

`POST_SNAPSHOT=/some/dir build/post.app/Contents/MacOS/Post --demo` renders the main window in a few
states to PNGs and quits, for checking the UI from a script.

## Not yet

- Rich-text composing (on purpose for now).
- Full-text search over the cache (search goes to Gmail for now).
- Snooze and scheduled send (the Gmail API doesn't expose them; they'd have to be local).
- Send-as aliases, filters, contacts.
- A signed, notarized release build, if this ever goes open source.
