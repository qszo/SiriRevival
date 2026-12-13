#!/usr/bin/env python3
"""Sirix relay: speech in -> text -> LLM -> speech out, for iOS 6/7 devices.

The tweak on the phone only speaks plain HTTP to this relay, so the device
never needs modern TLS. The relay talks to any OpenAI-compatible API
(OpenAI, Groq, a local Ollama/LM Studio/whisper.cpp server, ...).

Config (environment variables):
  SIRIX_TOKEN      shared secret the tweak sends (required unless SIRIX_ALLOW_NO_AUTH=1)
  API_BASE         default https://api.openai.com/v1
  API_KEY          key for the upstream API
  LLM_MODEL        default gpt-4o-mini
  STT_MODEL        default whisper-1        (set STT_BASE to use a different host)
  TTS_MODEL        default tts-1            (set TTS_ENABLED=0 to skip server TTS)
  TTS_VOICE        default alloy
  STT_BASE / TTS_BASE / LLM_BASE   override API_BASE per stage
  SYSTEM_PROMPT    override the assistant persona
  PUBLIC_URL       base URL the phone can reach, used to build audio links
"""
import os
import threading
import time
import uuid
from collections import OrderedDict

import requests
from flask import Flask, Response, abort, jsonify, request

API_BASE = os.environ.get("API_BASE", "https://api.openai.com/v1").rstrip("/")
API_KEY = os.environ.get("API_KEY", "")
LLM_BASE = os.environ.get("LLM_BASE", API_BASE).rstrip("/")
STT_BASE = os.environ.get("STT_BASE", API_BASE).rstrip("/")
TTS_BASE = os.environ.get("TTS_BASE", API_BASE).rstrip("/")
LLM_MODEL = os.environ.get("LLM_MODEL", "gpt-4o-mini")
STT_MODEL = os.environ.get("STT_MODEL", "whisper-1")
TTS_MODEL = os.environ.get("TTS_MODEL", "tts-1")
TTS_VOICE = os.environ.get("TTS_VOICE", "alloy")
TTS_ENABLED = os.environ.get("TTS_ENABLED", "1") != "0"
TOKEN = os.environ.get("SIRIX_TOKEN", "")
ALLOW_NO_AUTH = os.environ.get("SIRIX_ALLOW_NO_AUTH", "0") == "1"
PUBLIC_URL = os.environ.get("PUBLIC_URL", "").rstrip("/")
TIMEOUT = float(os.environ.get("UPSTREAM_TIMEOUT", "60"))
SYSTEM_PROMPT = os.environ.get(
    "SYSTEM_PROMPT",
    "You are a voice assistant running on an old iPhone. Answer in one to three "
    "short spoken sentences. No markdown, no lists, no emoji.",
)

HISTORY_TURNS = 6          # user+assistant pairs kept per device
HISTORY_TTL = 15 * 60      # seconds of silence before a conversation resets
AUDIO_TTL = 5 * 60
MAX_AUDIO_BYTES = 8 * 1024 * 1024

app = Flask(__name__)
app.config["MAX_CONTENT_LENGTH"] = MAX_AUDIO_BYTES

_lock = threading.Lock()
_history = {}              # device -> (last_used, [messages])
_audio = OrderedDict()     # id -> (created, bytes)


def _auth():
    if ALLOW_NO_AUTH and not TOKEN:
        return
    given = request.headers.get("X-Sirix-Token", "")
    if not TOKEN or given != TOKEN:
        abort(401)


def _headers():
    return {"Authorization": "Bearer " + API_KEY} if API_KEY else {}


def transcribe(wav: bytes) -> str:
    r = requests.post(
        STT_BASE + "/audio/transcriptions",
        headers=_headers(),
        files={"file": ("speech.wav", wav, "audio/wav")},
        data={"model": STT_MODEL},
        timeout=TIMEOUT,
    )
    r.raise_for_status()
    return (r.json().get("text") or "").strip()


def chat(device: str, text: str) -> str:
    now = time.time()
    with _lock:
        last, msgs = _history.get(device, (0, []))
        if now - last > HISTORY_TTL:
            msgs = []
        msgs = msgs + [{"role": "user", "content": text}]
    payload = {
        "model": LLM_MODEL,
        "messages": [{"role": "system", "content": SYSTEM_PROMPT}] + msgs,
    }
    r = requests.post(LLM_BASE + "/chat/completions", headers=_headers(),
                      json=payload, timeout=TIMEOUT)
    r.raise_for_status()
    reply = (r.json()["choices"][0]["message"]["content"] or "").strip()
    with _lock:
        msgs = (msgs + [{"role": "assistant", "content": reply}])[-HISTORY_TURNS * 2:]
        _history[device] = (now, msgs)
    return reply


def synthesize(text: str) -> bytes:
    r = requests.post(
        TTS_BASE + "/audio/speech",
        headers=_headers(),
        json={"model": TTS_MODEL, "voice": TTS_VOICE, "input": text,
              "response_format": "mp3"},
        timeout=TIMEOUT,
    )
    r.raise_for_status()
    return r.content


def _store_audio(data: bytes) -> str:
    aid = uuid.uuid4().hex
    now = time.time()
    with _lock:
        _audio[aid] = (now, data)
        for k in [k for k, (t, _) in _audio.items() if now - t > AUDIO_TTL]:
            del _audio[k]
    return aid


def _audio_url(aid: str) -> str:
    base = PUBLIC_URL or request.host_url.rstrip("/")
    return "%s/audio/%s.mp3" % (base, aid)


def _respond(device: str, text: str):
    if not text:
        return jsonify(transcript="", reply="I didn't catch that.", audio_url="")
    reply = chat(device, text)
    url = ""
    if TTS_ENABLED and reply:
        try:
            url = _audio_url(_store_audio(synthesize(reply)))
        except requests.RequestException as e:
            app.logger.warning("TTS failed: %s", e)
    return jsonify(transcript=text, reply=reply, audio_url=url)


@app.errorhandler(requests.RequestException)
def upstream_error(e):
    app.logger.error("upstream error: %s", e)
    return jsonify(error="upstream", detail=str(e)), 502


@app.post("/assist")
def assist():
    """Body: raw 16 kHz mono WAV. Returns {transcript, reply, audio_url}."""
    _auth()
    wav = request.get_data()
    if len(wav) < 1000:
        return jsonify(transcript="", reply="I didn't catch that.", audio_url="")
    device = request.headers.get("X-Sirix-Device", "default")
    return _respond(device, transcribe(wav))


@app.post("/text")
def text():
    """Body: {"text": "..."} - handy for testing without audio."""
    _auth()
    body = request.get_json(silent=True) or {}
    device = request.headers.get("X-Sirix-Device", "default")
    return _respond(device, (body.get("text") or "").strip())


@app.get("/audio/<aid>.mp3")
def audio(aid):
    with _lock:
        item = _audio.get(aid)
    if not item:
        abort(404)
    return Response(item[1], mimetype="audio/mpeg")


@app.get("/health")
def health():
    return jsonify(ok=True)


if __name__ == "__main__":
    if not TOKEN and not ALLOW_NO_AUTH:
        raise SystemExit("Set SIRIX_TOKEN (or SIRIX_ALLOW_NO_AUTH=1 for local testing).")
    app.run(host=os.environ.get("HOST", "0.0.0.0"),
            port=int(os.environ.get("PORT", "8787")), threaded=True)
