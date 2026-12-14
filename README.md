# AIM for Android (and Linux, Windows)

An old-school AIM client with modern behaviour, for servers running
[Open OSCAR Server](https://github.com/mk6i/open-oscar-server).

- Classic look: grey bevelled windows on a teal desktop, the classic sounds
  (imported from your own AIM 5.1 installer — none are included).
- Stays connected: reconnects automatically after drops; messages you send while
  offline (or to a buddy who is offline) wait and go out later. You can cancel them.
- Goes Away automatically when the app is in the background.
- Notifications only say "You have N new AIM messages" — no names, no previews.
- Buddy icons (48×48, ≤7 KB, picked from your gallery, you choose the crop), profiles,
  away messages, typing indicator.
- Controller support (Steam Deck, ROG Ally, XInput, Android pads) with a T9 phone
  keypad that docks beside the chat — predictive or multi-tap, in several phone styles.
  Full screen (Prefs, or the button over the phone) makes the phone fill the whole screen
  with big stretched keys for comfortable touch typing.
- Gadget keyboards: a wide flip phone that opens sideways to a keyboard, a glowing console
  keyboard under a tube TV that switches on like a CRT, a thumb-keyboard "pocket mail" phone,
  a click-wheel music player whose keyboard slides up over the wheel, and a green-screen
  handheld that boots with a beeeep and pops up a name-entry style letter box (arrows / D-pad
  move the ▶). Key clicks and flip/slide/boot sounds are made in code (Prefs can turn them off).
- Send File: pick any files with the system file picker; they go straight to your buddy's
  device (same Wi-Fi first, then IPv6, then the router's public address), never through
  the server. Received files land in Download/AIM. Transfers keep going in the background.
- Home screen mode (Android, Prefs > Home Screen): turns a cheap phone into an AIM-only phone.
  The Home key and turning the phone on open AIM; leaving it or opening Android's settings needs
  a PIN you choose. Wi-Fi can still be joined from inside AIM.
- Qwen commands: in an IM window with a Qwen AI buddy (the Qwen AIM bridge from Qwen Launcher),
  a Qwen button opens every bridge command as buttons and pickers: switch, rename, move and
  delete chats, folders and folder notes, pick the model, stop or redo a reply, pictures, file
  transfers, memory and updates. It shows for buddies with "qwen" in their name or that answer
  like the bridge or whose profile is the bridge's ("local AI buddy ... /help"); Get Info has a checkbox to turn it on or off for any buddy.
- Invite links: "Get a Screen Name" with an invite from a friend.
- Optional chat history (off by default, cleared when you sign off).

## Download
Builds are posted to the **Releases** page (`latest`) by GitHub Actions on every push:
`aim-android.apk`, `aim-windows.zip`, `aim-linux.tar.gz`.

## Building yourself
```
flutter create --project-name aim_for_android --org com.hatdagger --platforms android,linux,windows .
python3 tool/setup_platforms.py
flutter build apk      # or: flutter build linux / flutter build windows
```

## Layout
- `lib/oscar/` — OSCAR protocol (FLAP/SNAC, sign-on, buddy list, IMs, profiles, icons),
  the reconnecting client with outbox, and the sign-up API client. Pure Dart.
- `lib/importer/` — unpacks the sounds from `aim513036.exe` (Wise → Cabinet/LZX → AOL .mld).
- `lib/app/` — app state, settings, sounds, T9 engine, controller input, Android bridge.
- `lib/ui/` — screens and retro widgets.
- `android_overlay/` — Kotlin foreground service, notifications and link handling.
- `server/` — the **AIM Server app** (separate download, `server-latest` release): runs Open OSCAR
  Server with a browser control panel, one port, UPnP, invite links and sign-ups. See `server/README.md`.
- `docs/SERVER_SPEC.md` — the server app's spec and its invite/sign-up API.

The T9 word list (`assets/t9_words.txt`) is derived from SCOWL; see `assets/t9_words_LICENSE.txt`.
AIM and AOL are trademarks of their owners; this project is not affiliated with them.
