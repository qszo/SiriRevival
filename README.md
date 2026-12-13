# Sirix

A Siri replacement for **iOS 6 and 7**. Hold the home button and a small assistant
overlay listens, sends your voice to a relay you run, and plays back the answer.
Any OpenAI-compatible API works (OpenAI, Groq, a local Ollama/whisper.cpp, ...).

```
iPhone (tweak)  --plain HTTP, WAV-->  relay (your PC/server)  --TLS-->  STT + LLM + TTS
```

The phone never does modern TLS or holds your API key, which is what keeps this
workable on old firmware.

## 1. Run the relay

```sh
cd relay
pip install -r requirements.txt
export SIRIX_TOKEN=pick-a-secret
export API_KEY=sk-...                 # your upstream key
# optional: API_BASE, LLM_MODEL, STT_MODEL, TTS_MODEL, TTS_VOICE, PUBLIC_URL
python server.py                      # listens on :8787
```

Quick check: `curl -H 'X-Sirix-Token: pick-a-secret' -d '{"text":"hi"}' -H 'Content-Type: application/json' localhost:8787/text`

Set `TTS_ENABLED=0` to skip server-side speech. iOS 7 then speaks with its own voice;
iOS 6 has no built-in speech API, so on iOS 6 you want server TTS on.

`PUBLIC_URL` must be an address the phone can reach (e.g. `http://192.168.1.10:8787`)
if the relay is behind a proxy. Do not expose the relay to the internet over plain HTTP.

## Direct mode (no relay)

If the phone can already open `https://api.openai.com` in Safari (for example with
[TLSFix](https://github.com/ObscureMosquito/TLSFix) plus the modern root bundle), set
**Mode = Direct** in Settings > Sirix and fill in API base, key and models. The phone
then calls the API itself. Caveats: the key sits in plain text in
`/var/mobile/Library/Preferences/com.sirix.tweak.plist`, and TLSFix only patches the
processes in its own filter, so SpringBoard must be listed in its `tlsfix.plist`.

## 2. Install the tweak

Grab the `.deb` from the Actions run (artifact `sirix-deb`) or a release, install it
with Cydia/dpkg, then respring. Set the relay URL and token in
**Settings > Sirix** (needs PreferenceLoader), or write them directly:

```sh
defaults write com.sirix.tweak mode -string relay   # or: direct
defaults write com.sirix.tweak relayURL -string "http://192.168.1.10:8787"
defaults write com.sirix.tweak token -string "pick-a-secret"
```

## Build

Pushing to GitHub builds the deb (`.github/workflows/build.yml`): Theos on Ubuntu,
iPhoneOS 9.3 SDK, deployment target 6.0, `armv7 arm64`. Tag `vX.Y.Z` to publish a release.
Locally: `cd tweak && make package`.

## Status: NOT YET RUN ON A DEVICE

Written without a device or an iOS toolchain, so expect a first-run fix or two.
Please report:

* **Build errors** from the Actions log.
* **Hook not firing.** The tweak logs every Siri/home-button selector of
  `SBAssistantController` and `SBVoiceControlController` at load
  (`grep Sirix` in syslog). If your firmware names them differently, send me that list.
* **No audio recorded.** SpringBoard may lack microphone permission on some versions
  (look for `cannot record` in syslog).
* **Settings pane missing** if PreferenceLoader entry-only plists behave differently on your version.

Limits for now: portrait only, plain chat (no device actions like "open Safari"),
rootful jailbreaks only (iOS 6/7 have no rootless).
