"""Runs the relay against a mock OpenAI-compatible upstream and checks the flow."""
import os
import sys
import threading

from flask import Flask, jsonify, request
from werkzeug.serving import make_server

mock = Flask("mock")
seen = {}


@mock.post("/v1/audio/transcriptions")
def stt():
    seen["stt_file"] = request.files["file"].read()
    seen["stt_model"] = request.form["model"]
    return jsonify(text="what time is it in Jakarta")


@mock.post("/v1/chat/completions")
def llm():
    seen.setdefault("chats", []).append(request.get_json())
    return jsonify(choices=[{"message": {"content": "It is half past seven."}}])


@mock.post("/v1/audio/speech")
def tts():
    return b"ID3FAKEMP3", 200, {"Content-Type": "audio/mpeg"}


srv = make_server("127.0.0.1", 18999, mock, threaded=True)
threading.Thread(target=srv.serve_forever, daemon=True).start()

os.environ.update(API_BASE="http://127.0.0.1:18999/v1", API_KEY="k", SIRIX_TOKEN="secret")
sys.path.insert(0, os.path.dirname(__file__))
import server  # noqa: E402

c = server.app.test_client()
H = {"X-Sirix-Token": "secret", "X-Sirix-Device": "phone1"}

assert c.post("/assist", data=b"x" * 5000).status_code == 401, "auth must be enforced"

r = c.post("/assist", data=b"RIFF" + b"\0" * 5000, headers=H)
j = r.get_json()
assert r.status_code == 200, r.data
assert j["transcript"] == "what time is it in Jakarta" and j["reply"] == "It is half past seven."
assert j["audio_url"].endswith(".mp3"), j
assert seen["stt_file"].startswith(b"RIFF") and seen["stt_model"] == "whisper-1"

a = c.get(j["audio_url"].replace("http://localhost", ""))
assert a.status_code == 200 and a.data == b"ID3FAKEMP3" and a.mimetype == "audio/mpeg"

# history carries over for the same device, not for another one
c.post("/text", json={"text": "and tomorrow?"}, headers=H)
assert len(seen["chats"][-1]["messages"]) == 1 + 2 + 1, seen["chats"][-1]
c.post("/text", json={"text": "hi"}, headers={**H, "X-Sirix-Device": "other"})
assert len(seen["chats"][-1]["messages"]) == 2

# too-short audio never reaches upstream
n = len(seen["chats"])
assert c.post("/assist", data=b"x", headers=H).get_json()["reply"].startswith("I didn't")
assert len(seen["chats"]) == n

# upstream failure -> 502, not a crash
server.LLM_BASE = "http://127.0.0.1:1/v1"
assert c.post("/text", json={"text": "hi"}, headers=H).status_code == 502
print("relay tests passed")
