# /// script
# requires-python = ">=3.10,<3.13"
# dependencies = ["kokoro-onnx>=0.4.9", "soundfile"]
# ///
"""Local, free, open-source voice for AirClaude (Kokoro, Apache-2.0).

Runs on the Mac at 127.0.0.1:18791. The channel server posts {"text", "lang"} to /tts
and gets a WAV back, which it hands to the iPhone like the ElevenLabs audio.
"""
import io, json, os, sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Lock

import soundfile as sf
from kokoro_onnx import Kokoro

HERE = os.path.dirname(os.path.abspath(__file__))
PORT = int(os.environ.get("AIRCLAUDE_TTS_PORT", "18791"))
VOICES = {  # Spanish: ef_dora (female), em_alex / em_santa (male)
    "es": os.environ.get("AIRCLAUDE_VOICE_ES", "em_alex"),
    "en": os.environ.get("AIRCLAUDE_VOICE_EN", "am_michael"),
}
SPEED = float(os.environ.get("AIRCLAUDE_VOICE_SPEED", "1.05"))

kokoro = Kokoro(os.path.join(HERE, "models", "kokoro-v1.0.onnx"),
                os.path.join(HERE, "models", "voices-v1.0.bin"))
lock = Lock()


def synth(text: str, lang: str, voice: str | None = None) -> bytes:
    lang = "es" if lang.startswith("es") else "en"
    with lock:
        samples, rate = kokoro.create(text, voice=voice or VOICES[lang], speed=SPEED,
                                      lang="es" if lang == "es" else "en-us")
    buf = io.BytesIO()
    sf.write(buf, samples, rate, format="WAV", subtype="PCM_16")
    return buf.getvalue()


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        if self.path != "/tts":
            self.send_error(404); return
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        text = (body.get("text") or "").strip()[:2000]
        if not text:
            self.send_error(400); return
        t = time.time()
        voice = body.get("voice")
        if voice and voice not in kokoro.get_voices():
            voice = None
        wav = synth(text, body.get("lang", "es"), voice)
        print(f"[tts] {len(text)} chars in {time.time() - t:.2f}s", file=sys.stderr, flush=True)
        self.send_response(200)
        self.send_header("Content-Type", "audio/wav")
        self.send_header("Content-Length", str(len(wav)))
        self.end_headers()
        self.wfile.write(wav)

    def do_GET(self):
        self.send_response(200 if self.path == "/health" else 404)
        self.end_headers()

    def log_message(self, *a):
        pass


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--say":  # quick test: --say "texto" out.wav
        open(sys.argv[3], "wb").write(synth(sys.argv[2], "es")); sys.exit(0)
    print(f"[tts] Kokoro ready on 127.0.0.1:{PORT} (voice {VOICES['es']})", file=sys.stderr, flush=True)
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
