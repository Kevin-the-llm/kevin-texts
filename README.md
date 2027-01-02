# kevin-texts

Kevin Texts is an Android texting app with Kevin, your own self-hosted AI
assistant, built in. It is the phone's main SMS and MMS app, adds
end-to-end encrypted secure chat between people who have it, and asks Kevin
for help only when you tap a Kevin button. Spam protection and Kevin's memory
are the exceptions, and both are off until you turn them on.

To run the server side, turn on Kevin Texts in the Helm chart in
[kevin-deploy](https://github.com/kevin-the-llm/kevin-deploy). This repo is
for reading, changing and building the app and its servers.

| Folder | What |
| --- | --- |
| `lib/`, `android/`, `packages/`, `native/` | The Flutter app, its Android side, its encrypted storage plugin and the Rust MLS engine for secure chat |
| `secure-relay/` | The secure chat relay: passes sealed messages between phones and can't read them |
| `link-peek/` | Finds the place behind a short Google Maps link, and the title and picture of a website, for the card under a link. The phone never asks Google or the website |
| `builder-bridge/` | Optional: connects a server's repair agent (the builder) to secure chat |
| `group-text-mcp/` | Optional: lets the chat search one SMS group text, from a phone's "SMS Backup & Restore" files |

## What it does

- **Plain texts.** SMS and MMS. It is the phone's main texting app.
- **Kevin.** Kevin has his own chat. In other chats he can suggest replies,
  help you write, and sum up a long chat. A text goes to Kevin only when you
  tap a Kevin button, except for spam protection and Kevin's memory (below).
  No server yet? **Try the demo** on Kevin's sign-in
  screen gives Kevin made-up answers that never leave the phone. Google
  Play's reviewers use it too. Sign out of Kevin in Settings to leave it.
- **One login for the Kevin apps.** When another Kevin app on the phone is
  signed in, such as Kevin Email, Kevin Texts uses that login and there is
  nothing to type. Signing out of Kevin signs out all of them
  ([kevin-shared-login](https://github.com/kevin-the-llm/kevin-shared-login)).
  Secure chat has a login of its own, so it stays on.
- **Secure chat.** When both people have this app, the chat goes through your
  server's relay and only the phones can read it. One person can have many
  secure chats.
- **Private chat.** A secure chat where Kevin is off, for good. While it is
  open, screenshots and screen recordings of the app show black.
- **Pins and a widget.** Press and hold a chat to pin it to the top. Secure
  and private chats can be pinned too, in one order with the text chats. A
  1×1 home screen widget opens one chat.
- **Mark as unread.** Press and hold a chat and tap Mark as unread. It makes
  no notification. An archived chat can't be marked, because a new unread
  message is what brings a chat out of the archive.
- **Snooze.** Press and hold a chat, or tap the three dots in it, and tap
  Snooze chat: for 1 hour, 8 hours, 24 hours or always. New texts still come
  in, with no notification, and a small clock shows next to the chat's name.
- **Select several chats.** Press and hold a chat and tap Select chats, then
  tap more chats. The buttons at the top pin, mark as read or unread, archive
  or delete all of them. Secure chats can't be deleted this way.
- **Group names.** In a group text, tap the three dots, then Group details,
  to give the group a name. It stays on this phone and only you see it. A
  group's notification has the group as its title and says who wrote.
- **Chat colors.** In a chat, tap the three dots, then Change color. Your
  texts, the Send button and the chat's round picture take the color, also on
  the widget and in the share menu. It stays on this phone. A private chat
  stays dark, so it never looks like another kind of chat.
- **Chat bubbles.** On Android 11 and newer, tap the bubble button on a
  text's notification to float that chat over other apps. Drag it to the
  bottom to take it away. Settings > Chat bubbles opens the phone's own page
  for them. Secure and private chats have none, nor a chat Kevin thinks is
  spam, and there are none while words are hidden in notifications.
- **Calls.** In a plain text chat with one person, the phone button at the
  top opens the phone's own call app with the number filled in. The call
  starts when you tap call there.
  A phone number inside a text works the same way: tap it. Numbers from
  outside North America need their "+" and country code.
- **Sign-in codes.** A text with a sign-in code gets a button that copies the
  code with one tap, under the text and on its notification. The phone finds
  the code by itself; nothing is sent anywhere.
- **Archive.** Swipe a chat, or press and hold it and tap Archive. A new
  message that comes in brings it back for good (the app compares unread
  counts, not times: the phone moves a chat's time without a new message).
  Archived chats are at the end of the list and at the top of Settings.
- **Trash.** A deleted chat stays in Trash, at the top of Settings, for 30
  days. Restore it there, or delete it for good sooner. A new text from the
  same person starts the chat again with only the new text; the older ones
  stay in the trash. Its texts stay in the phone's own text store until they
  are deleted for good, so another texting app can still show them. The app
  clears old trash when it starts and when a text comes in. Single texts that
  you delete don't go to the trash.
- **Spam & blocked.** At the top of Settings. The settings button shows how
  many chats in it have new texts since you last looked there.
- **Spam protection** (off until you turn it on in Settings). See below.
- **Reactions.** Press and hold a text and pick an emoji, or tap the button
  after them to search every emoji the phone can show. It goes out as
  a short text in the iPhone pattern (`Liked “…”`), which Google Messages
  and iPhones show as a reaction. The phone remembers which text each of
  your reactions is for, so it always shows as a round badge on that
  text's bottom-right corner. Reaction texts that come in (iPhone or
  Google pattern, "Liked an image") show the same way. One the app can't
  read: press and hold it, tap "This is a reaction", and pick its text.
  "Copy the shape" there copies its pattern with every letter as x and
  every digit as 0, so it can be shared with no words in it.
- **More for one text, or several.** Press and hold a text to forward it,
  give it a star, save its pictures and videos to the phone's gallery, or
  delete it. "Select more" picks several texts at once. A forward opens the
  other chat with the words and pictures in the box; nothing goes out until
  you tap Send. A delete takes only your copy. Texts with a star are listed
  under Starred at the top of Settings; stars stay on this phone. Secure and
  private chats do not have these yet.
- **Message details.** Press and hold a message and tap Details to see who
  sent it, when it was sent and received, its type, how the sending went,
  what is attached and who reacted. In a secure chat, Details is in the bar
  with Copy.
- **Scheduled texts.** Press and hold Send to pick when a text goes out, also
  with pictures or to a group. It waits above the text box: tap it to send it
  now, change its time, edit it or delete it. Settings lists all of them. The
  phone must be on at that time; if it was off, the text goes out about a
  minute after it starts and is unlocked. Android can send it up to an hour
  late until you allow "Alarms & reminders", which the app offers when you
  pick a time. Secure chats can't schedule yet.
- **Two SIMs.** On a phone with more than one SIM, a line above the text box
  names the SIM that the chat sends from. Tap it to choose another one for that
  chat. It counts for plain, picture, group and scheduled texts and for replies
  from a notification. A chat with no choice uses the SIM in the phone's
  settings. If a scheduled text's SIM is not in the phone at its time, the text
  does not go out by itself, and the app tells you.
- **GIFs and stickers.** Tap the GIF or sticker button of your keyboard (Gboard
  and others have them) and pick one: it goes in the text, and nothing goes out
  until you tap Send. A GIF from the picture button, the share menu or a
  forward moves too. A GIF goes in a text on its own. One that is too big for a
  text is made smaller on the phone. The app itself asks no GIF service for
  anything. Secure chats can't send them yet.
- **Voice messages.** While the text box is empty, a microphone is where Send
  is. Tap it, talk, and tap stop. Listen to the message first if you like,
  add words, then tap Send. The phone asks to use the microphone the first
  time. The sound is AMR, as clear as a phone call, because that is the one
  format every phone with picture texts must play. How long it can be depends
  on your phone company: about 9 minutes when a picture text may be 1 MB.
  Leaving the app stops the recording and keeps it. Secure chats do not have
  this yet.
- **Attachments.** Pictures show in the chat, and videos play in the phone's
  video player. Voice messages and other sounds play right in the chat. A
  contact card shows its name and opens in the contacts app, and any other
  file opens in the phone's app for it. An app file (APK) is never opened.
- **Website previews.** A link from you or a contact gets a card with the
  page's title, a few words and its picture. Your server's link-peek opens the
  website, so the website never sees the phone. Secure chats have them too;
  the link then goes from the phone to your server, and from there to the
  website. A link from an unknown number or in a private chat is never looked
  up. Turn them off in Settings.
- **Settings.** The gear at the top: Kevin on or off, Kevin's login and
  address, which Kevin buttons show, website previews, spam protection, default texting app,
  words in notifications, delivery reports (plain texts), your
  phone number, archived chats, scheduled texts, secure chat on or off and its address, read
  marks and typing dots, blocked numbers, light or dark, the version, and
  the debug log.
- **Send debug log.** At the end of Settings: shows recent errors, texts that
  did not go out, spam check steps, versions and the phone's signal state.
  You read it first, then send it to your Kevin server or share it with
  another app. It holds no messages, names or phone numbers. The server needs
  errand runner 0.3.58 or newer.

Picture and group texts use the `org.fossify:mmslib` library (Apache-2.0),
the same one Fossify Messages uses.

## Secure chat

- Messages are end-to-end encrypted on the phones with MLS (RFC 9420) and a
  post-quantum ciphersuite (X-Wing), in the app's own Rust engine
  (`native/secure_mls`, on OpenMLS).
- `secure-relay` is the MLS delivery service and nothing more. A phone signs
  in with its Kevin login and gets a relay token of its own. The relay can't
  read messages and never holds a key that could.
- **Turning it on:** signed in to Kevin, it is one switch. The app takes the
  relay's address from the `secure` entry of Kevin's `/.well-known/kevin`
  list. Signed out, Kevin's sign-in screen comes first. A Kevin server that
  lists no `secure` entry gets a screen where the person types the address.
- **What the relay can still see:** which accounts are in a chat and when a
  message was sent. It can't see the words or the chat's name.
- **Pictures:** the phone makes a picture smaller (at most 2048 pixels and
  700 KB), which also takes out where it was taken. It seals the picture with
  a key of its own and leaves it at the relay; the key goes to the others in
  an MLS message, so the relay can't open it. The relay forgets a picture
  when every phone has it, or after 30 days. On the phone each picture is in
  a sealed file, like the messages. The relay must be as new as the app's
  first version with this: an older one makes the app say that the server
  needs an update. A phone with an older app shows a note in place of the
  picture. Videos, and pictures to the builder, can't be sent yet.
- **What the relay refuses:** a message or a change to a chat from an
  account that is not in it, a message to someone who is not in it, a change
  that does not go to every member, and more than 120 key package claims in
  an hour from one account (5 of any one person's). A change can name the
  people it removes (`removed`); they are out of the relay's member list from
  then on. A chat made before 0.2.1 has no member list yet: the relay learns
  it from that chat's next change.
- **What the relay is trusted for:** it hands each phone the other phones'
  first keys. A relay that someone has taken over could hand out its own key
  for a new chat and read that chat, so the app lets people check:
  - **Safety number.** The chat menu shows 60 digits and a QR code for each
    person in the chat. Compare the digits in person or on a call, or scan
    the other phone's code. The same number on both phones means nobody is
    in the middle. The camera is used only for this, on the phone.
  - **Key change warning.** A phone remembers the first key it saw for each
    person. If a chat has another key for them (a new phone, a new install,
    or a swapped key), the chat says so until the person has compared the
    safety number. Comparing accepts exactly the key that gave that number,
    and it replaces the older key: a chat that still has the old one shows
    the warning. A new person who is in one chat with two different keys
    gets the warning from the start.
- **Who is who:** an account is the Kevin login's whole email address, so
  `jane@example.com` and `jane@other.example` are two people. The relay
  trusts the chat server for that address, so keep sign-up closed there or
  make sure it checks email addresses.
- **The builder:** a server can have an agent that looks after it. It joins
  secure chat with its own secret (`RELAY_BUILDER_SECRET`), not a Kevin
  login. Only the people in `RELAY_BUILDER_PEOPLE` see it and can start a
  chat with it. It can't start a chat itself. `builder-bridge` connects your
  own agent: the top of `bridge.py` lists what the agent can ask it. There is
  no ready-made agent here yet.
  In the app, turn on **Builder chat** in Settings. The switch is gray while
  your server has no builder for you. In the chat, a light says how the builder
  is doing: green on the graphics card, yellow on the slower processor, red when
  it is not running.
- **The security agent:** a second agent can join the same way, with
  `RELAY_SECURITY_SECRET` and `RELAY_SECURITY_PEOPLE`. It writes when security
  news affects your devices. It uses a `builder-bridge` of its own, which reads
  the same secret as `RELAY_BUILDER_SECRET`. The **Security chat** switch shows
  only when your server has this agent for you. There is no ready-made agent
  here yet.
- **Questions from the builder:** a repair can wait for a tap on Yes or No.
  A tap counts only from a phone whose safety number you confirmed on the
  server, with the number from the chat's menu:
  `python bridge.py confirm you@example.com "12345 67890 ..."`, run inside
  the bridge's container. Plain talk needs no confirming on your first phone.
- **Moving from 0.1.x:** accounts used to be the part before the `@`. People
  who already use secure chat keep that short account, because their chats
  are sealed to it. Set `RELAY_OLD_ACCOUNT_DOMAINS` to your mail domain:
  the first sign-in from an address there ties the short account to that
  email for good, and no address at another domain can take it. The
  group text `READERS_FILE` now lists whole emails; a short name matches
  nobody.
- **Private chat:** a secure chat where Kevin is off for good. It opens only
  after your fingerprint or the phone's PIN, and the screen is black in
  screenshots and recordings.
- **Notifications:** a small service keeps one connection to your server
  open. There is no Google push, and a notification never has the words of a
  secure message in it.

## Your server's certificate

The app trusts the usual public certificate authorities. If your server
uses its own CA, either:

- install that CA on the phone (Android settings, Security, Install a
  certificate, CA certificate), then on the "Sign in to Kevin" screen turn
  on **Trust certificates installed on this phone**; or
- put its certificate in `assets/server_ca.crt`, list it under `assets:` in
  `pubspec.yaml`, and build the app yourself. A bundled CA always wins.

Kevin's connection and the relay's then trust those CAs and nothing else.

The app asks Kevin's server where link-peek is: it reads
`https://<your Kevin address>/.well-known/kevin` and uses the `links`
address in it (kevin-server 0.3.0 and the kevin-deploy chart publish that
file). It never guesses a host name. With no `links` entry, short map links
simply get no place card, and websites no preview.

link-peek opens addresses that other people put in a text. It asks only public
internet addresses on ports 80 and 443, never the home network, and the
kevin-deploy chart's network policy holds it to that too.

## Kevin and your texts

- Kevin runs on your own server. The app reaches him at home or over your VPN.
- **Kevin's memory is an exception** to "only when you tap". It is off until
  you turn it on in Settings. There you choose the chats: only those where you
  pick "Kevin remembers this chat" in the menu (at first), only people in your
  contacts, only group chats, or all chats. With only your contacts, a group
  chat counts too, but what anyone outside your contacts says never goes to
  him. You can take out one chat in its menu. The new texts of those chats
  go to Kevin's inbox on your server about a minute after they come or go,
  with up to 10 texts from just before them on that day,
  also when the app is closed, and he makes memories and reminders of them.
  What he wants to remember waits for your yes in the Kevin app. Texts from
  before you turned it on never go to him, and neither do secure and private
  chats, chats in Spam & blocked, or texts you sent here from a private chat.
  The switch shows only when your server has the inbox.
- **Spam protection is the other exception**, and
  only after you turn it on in Settings. When a chat with ONE number that
  is not in your contacts has new texts and the chat list shows (or you
  open the chat), its first 5 texts from that number go to Kevin, one
  time, and he answers SPAM or OK. This can occur before you open the
  chat, so the answer is ready when you do. In the open chat, Kevin's mark
  at the top right shows the result: a turning ring while he thinks, a
  green check for OK, an orange "!" for spam, no badge when he did not
  check (yet).
  If he says spam, a popup offers to put the number on the phone's own
  block list. Texts from contacts, group texts, and secure and private
  chats never go to him. Kevin away: no check, nothing is said.
  If you turned spam protection on in an older version, Kevin checks only
  when you open the chat, until you turn it off and on again in Settings.
- A text goes to Kevin only when you tap a Kevin button (Replies, Help me
  write, Sum up). Then he gets the last texts of that one chat: 10, or 40 for
  Sum up, with the day and time of each. Each time, and for Ask Kevin, he
  also gets the day and time it is now. Pictures never go to him.
- **Ask Kevin:** Kevin's mark at the top right of an open chat opens a sheet
  over the chat. There you ask Kevin questions about that one chat. Nothing
  goes to him when the sheet opens. When you send a question, he gets the
  last 40 texts of the chat with the day and time of each, your question,
  and the last questions and answers of the sheet. The talk is not kept: it goes away when you close
  the sheet. A text he writes for you goes in the text box, never out by
  itself. The mark shows in plain chats, group texts and secure chats,
  never in a private chat.
- Other people wrote those texts, so a text could try to give Kevin an order.
  The app marks the texts as data and tells Kevin not to act on them. And the
  question goes only to the server's entry named `texts-helper`, which has no
  tools (the kevin-deploy chart makes it). The server
  decides which tools an entry has, so the app can't just ask for "no tools".
  If the server has no such entry, the question is not sent at all.
- Kevin's answer is not trusted either: a reply idea with a web link is left
  out, and "Help me write" shows no link that you did not write.
- Kevin never sends a text. His words go in the box, and you tap Send.
- Your own talk with Kevin (the octopus button at the top right of the
  chat list) is a normal Kevin chat.

## Server settings

Every setting is an environment variable.

| Service | Variable | Meaning |
| --- | --- | --- |
| secure-relay | `CHAT_URL` | LibreChat, to check Kevin logins |
| secure-relay | `RELAY_HOST`, `RELAY_PORT` | Listen address and port (`0.0.0.0`, `9800` in the image) |
| secure-relay | `RELAY_DB` | The relay's SQLite file, default `/data/relay.db` |
| secure-relay | `RELAY_OLD_ACCOUNT_DOMAINS` | Only for a relay that had accounts before 0.2.0: the mail domains, comma-separated, whose people keep their short account. Empty: no short account is handed to anyone |
| secure-relay | `RELAY_BUILDER_SECRET` | Optional: turns the builder on. The secret it signs in with, at least 32 characters |
| secure-relay | `RELAY_BUILDER_PEOPLE` | Emails of the people who may chat with the builder, comma-separated. Empty: nobody |
| secure-relay | `RELAY_BUILDER_NAME` | The builder's name in the app, default `Builder` |
| secure-relay | `RELAY_SECURITY_SECRET` | Optional: turns the security agent on. At least 32 characters, and not the builder's secret |
| secure-relay | `RELAY_SECURITY_PEOPLE` | Emails of the people who may chat with the security agent, comma-separated. Empty: nobody |
| secure-relay | `RELAY_SECURITY_NAME` | The security agent's name in the app, default `Security` |
| builder-bridge | `RELAY_URL` | The secure relay's address |
| builder-bridge | `RELAY_BUILDER_SECRET` | The same secret as the relay's |
| builder-bridge | `BUILDER_PEOPLE` | Secure chat accounts the builder talks to, comma-separated. An account is a whole email, or the short name of someone who joined before 0.2.0 |
| builder-bridge | `BRIDGE_AGENT_SECRET` | The secret your agent calls the bridge with, at least 32 characters |
| builder-bridge | `BRIDGE_DB` | The bridge's SQLite file, default `/data/bridge.db`. It holds the builder's keys |
| builder-bridge | `BRIDGE_HOST`, `BRIDGE_PORT` | Listen address and port (`0.0.0.0`, `9810` in the image) |
| link-peek | `CHAT_URL` | LibreChat, to check Kevin logins |
| link-peek | `PORT` | Default `9910` |
| group-text-mcp | `MCP_TRUSTED_SECRET` | The shared secret from the chat server |
| group-text-mcp | `READERS_FILE` | Emails of the people who may read the group text, one per line. No file means nobody |
| group-text-mcp | `SMS_DIR` | The folder of `sms-*.xml` backups, mounted read-only |
| group-text-mcp | `GROUP_ADDRESS` | Optional: which conversation to keep. Default: the biggest group |
| group-text-mcp | `NAMES_FILE` | Optional `number=Name` lines |
| group-text-mcp | `KEEP_DAYS`, `TZ` | How long messages are kept (365) and your time zone |
| group-text-mcp | `TRUSTED_SERVICES` | Optional: your own services that may read with the shared secret |

## Work on it

You need Flutter 3.50 (`tool/install_flutter.sh` prints its folder), Java
21, and the Android SDK. Building the APK also needs Rust and cargo-ndk
(`tool/install_rust.sh`).

    scripts/validate.sh                       # analyzer, Dart tests, Android lock check
    flutter build apk --debug && (cd android && ./gradlew :app:testDebugUnitTest)
    scripts/test-servers.sh                   # the servers (needs Docker)

After changing what the Rust exports, run
`scripts/make-secure-mls-bindings.sh` and commit the new Kotlin bindings.

## Images and releases

`scripts/build-images.sh VERSION` builds `secure-relay`, `link-peek`,
`group-text-mcp` and `builder-bridge`.

Releases are automatic. PR titles are Conventional Commits, and release-please
keeps a release PR open that bumps `VERSION` and writes `CHANGELOG.md`
from them:

- `fix: ...` and `feat: ...` go in the changelog, and F-Droid shows them as
  "What's new". Write them for the people who use the app.
- `ci:`, `chore:`, `docs:`, `test:` and `refactor:` stay out of the changelog
  and make no release.

When that PR merges, the release workflow tests, publishes
`ghcr.io/kevin-the-llm/<service>:<version>`, and creates the GitHub release `v<version>` with a signed APK on it, and a
signed app bundle (`.aab`) for Google Play.

Both are signed with the release key in four repository secrets:
`ANDROID_SIGNING_KEYSTORE_BASE64` (the keystore file, base64),
`ANDROID_SIGNING_STORE_PASSWORD`, `ANDROID_SIGNING_KEY_ALIAS` and
`ANDROID_SIGNING_KEY_PASSWORD`. Without them the release has the images
only.

After the release, the workflow starts the Publish workflow in
[kevin-the-llm/fdroid](https://github.com/kevin-the-llm/fdroid), so the F-Droid
repo offers the new APK within minutes. It signs in as the release bot, a
GitHub App installed on `fdroid` with only Actions read and write, from the
secrets `RELEASE_BOT_CLIENT_ID` and `RELEASE_BOT_PRIVATE_KEY`. Without them
the F-Droid repo picks up the release at its next six-hourly run.

## License

Apache License 2.0. See [LICENSE](LICENSE).
