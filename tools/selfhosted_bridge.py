#!/usr/bin/env python3
"""
Mooziac Self-Hosted Lossless Addon Bridge (BitChord-style declarative manifest.json).
Zero external dependencies — Python 3 stdlib only.

Connects your OWN legal music library to Mooziac's "Lossless Addons & Sources":
  1. Local FLAC / ALAC / WAV folder:
       python3 tools/selfhosted_bridge.py --dir ~/Music/FLAC --port 8765
  2. Navidrome / Subsonic / Gonic / Airsonic:
       python3 tools/selfhosted_bridge.py --subsonic-url https://navidrome.example.com \
         --subsonic-user you --subsonic-pass secret --token my-addon-token
  3. Jellyfin:
       python3 tools/selfhosted_bridge.py --jellyfin-url https://jellyfin.example.com \
         --jellyfin-key YOUR_API_KEY --token my-addon-token

Expose behind HTTPS (Caddy, Nginx, or Cloudflare Tunnel) and paste:
  https://your-addon.example.com/manifest.json
into Mooziac Android -> Settings -> Audio & Playback -> Lossless Addons & Sources -> Add Custom Addon.
"""
import argparse
import hashlib
import json
import mimetypes
import os
import re
import secrets
import struct
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

AUDIO_EXTS = (".flac", ".alac", ".m4a", ".wav", ".aiff")


def read_flac_info(path):
    """Reads exact sample rate, bit depth, duration, and average bitrate from a FLAC STREAMINFO header."""
    try:
        file_size = os.path.getsize(path)
        with open(path, "rb") as f:
            head = f.read(42)
        if len(head) < 42 or head[:4] != b"fLaC":
            return {}
        block_type = head[4] & 0x7F
        if block_type != 0:
            return {}
        # Bytes 8..41 are 34-byte STREAMINFO
        s = head[18:26]  # 8 bytes: sr(20b) | ch-1(3b) | bps-1(5b) | total_samples(36b)
        val = struct.unpack(">Q", s)[0]
        sample_rate = (val >> 44) & 0xFFFFF
        bit_depth = ((val >> 36) & 0x1F) + 1
        total_samples = val & 0xFFFFFFFFF
        duration_sec = int(round(total_samples / sample_rate)) if sample_rate > 0 else 0
        bitrate_kbps = int(round((file_size * 8) / duration_sec / 1000)) if duration_sec > 0 else None
        out = {}
        if sample_rate > 0:
            out["sampleRateHz"] = sample_rate
        if bit_depth > 0:
            out["bitDepth"] = bit_depth
        if duration_sec > 0:
            out["durationSec"] = duration_sec
        if bitrate_kbps:
            out["bitrateKbps"] = bitrate_kbps
        return out
    except Exception:
        return {}


NOISE_TOKENS = {
    "official", "video", "audio", "lyric", "lyrics", "lyrical", "full", "song",
    "from", "feat", "ft", "music", "hd", "hq", "4k", "remastered", "version",
}


def norm_tokens(text):
    # Strip bracketed suffixes like "(From \"Bhool Bhulaiyaa\")" or "[Official Video]"
    cleaned = re.sub(r"[\(\[].*?[\)\]]", " ", text or "")
    raw = {t for t in re.split(r"[^a-z0-9]+", cleaned.lower()) if len(t) >= 2}
    filtered = raw - NOISE_TOKENS
    return filtered or raw


def score_match(query_title, query_artist, cand_title, cand_artist=""):
    qt = norm_tokens(query_title)
    ct = norm_tokens(cand_title)
    if not qt or not ct:
        return 0
    # Split "Song Title - Artist" filenames so title matches cleanly even with long artist lists
    ct_primary = norm_tokens(re.split(r"\s+-\s+", cand_title or "", maxsplit=1)[0])
    title_overlap = max(
        len(qt & ct) / max(len(qt), 1),
        len(qt & ct_primary) / max(len(qt), 1),
        len(qt & ct_primary) / max(len(ct_primary), 1) if ct_primary else 0.0,
    )
    qa = norm_tokens(query_artist)
    ca = norm_tokens(cand_artist)
    artist_overlap = (len(qa & ca) / max(len(qa), 1)) if (qa and ca) else 0.0
    if title_overlap < 0.5:
        return 0
    return int(title_overlap * 75 + artist_overlap * 25)


class LocalFolderBackend:
    def __init__(self, root_dir):
        self.root_dir = os.path.realpath(root_dir)
        self.index = []
        for r, _, files in os.walk(self.root_dir):
            for name in files:
                if name.lower().endswith(AUDIO_EXTS):
                    full = os.path.join(r, name)
                    stem = os.path.splitext(name)[0]
                    info = read_flac_info(full) if name.lower().endswith(".flac") else {}
                    self.index.append((full, stem, info))

    def resolve(self, title, artist, duration_sec, base_url):
        best_entry, best_score = None, 0
        for entry in self.index:
            path, stem, _ = entry
            s = score_match(title, artist, stem, stem)
            if s > best_score:
                best_score, best_entry = s, entry
        if not best_entry or best_score < 50:
            return None
        best_path, _, info = best_entry
        ext = os.path.splitext(best_path)[1].lower()
        mime = {".flac": "audio/flac", ".m4a": "audio/alac", ".alac": "audio/alac", ".wav": "audio/wav", ".aiff": "audio/aiff"}.get(ext, "audio/flac")
        enc = urllib.parse.quote(best_path, safe="")
        res = {"url": f"{base_url}/file?p={enc}", "mimeType": mime, "durationSec": 0}
        res.update(info)
        return res


class SubsonicBackend:
    def __init__(self, url, user, password):
        self.url = url.rstrip("/")
        self.user = user
        self.password = password

    def _auth_params(self):
        salt = secrets.token_hex(6)
        tok = hashlib.md5((self.password + salt).encode("utf-8")).hexdigest()
        return {"u": self.user, "t": tok, "s": salt, "v": "1.16.1", "c": "MooziacBridge", "f": "json"}

    def resolve(self, title, artist, duration_sec, base_url):
        params = self._auth_params()
        params["query"] = f"{title} {artist}".strip()
        params["songCount"] = "8"
        qs = urllib.parse.urlencode(params)
        req = urllib.request.Request(f"{self.url}/rest/search3.view?{qs}")
        with urllib.request.urlopen(req, timeout=5) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        songs = data.get("subsonic-response", {}).get("searchResult3", {}).get("song", []) or []
        best, best_score = None, 0
        for s in songs:
            sc = score_match(title, artist, s.get("title", ""), s.get("artist", ""))
            if sc > best_score:
                best_score, best = sc, s
        if not best or best_score < 55:
            return None
        stream_params = self._auth_params()
        stream_params["id"] = best["id"]
        stream_params["format"] = "raw"
        stream_url = f"{self.url}/rest/stream.view?{urllib.parse.urlencode(stream_params)}"
        ctype = best.get("contentType") or "audio/flac"
        return {
            "url": stream_url,
            "mimeType": ctype,
            "durationSec": int(best.get("duration") or 0),
            "sampleRateHz": int(best.get("samplingRate") or 0) or None,
            "bitDepth": int(best.get("bitDepth") or 0) or None,
            "bitrateKbps": int(best.get("bitRate") or 0) or None,
        }


class JellyfinBackend:
    def __init__(self, url, api_key):
        self.url = url.rstrip("/")
        self.api_key = api_key

    def resolve(self, title, artist, duration_sec, base_url):
        qs = urllib.parse.urlencode({
            "SearchTerm": title,
            "IncludeItemTypes": "Audio",
            "Recursive": "true",
            "Limit": "8",
        })
        req = urllib.request.Request(
            f"{self.url}/Items?{qs}",
            headers={"X-Emby-Token": self.api_key},
        )
        with urllib.request.urlopen(req, timeout=5) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        items = data.get("Items", []) or []
        best, best_score = None, 0
        for it in items:
            arts = " ".join(it.get("Artists") or [])
            sc = score_match(title, artist, it.get("Name", ""), arts)
            if sc > best_score:
                best_score, best = sc, it
        if not best or best_score < 55:
            return None
        item_id = best["Id"]
        dur_ticks = best.get("RunTimeTicks") or 0
        stream_url = f"{self.url}/Audio/{item_id}/stream?static=true&api_key={urllib.parse.quote(self.api_key)}"
        container = (best.get("Container") or "flac").lower()
        mime = {"flac": "audio/flac", "alac": "audio/alac", "wav": "audio/wav", "m4a": "audio/alac"}.get(container, "audio/flac")
        return {
            "url": stream_url,
            "mimeType": mime,
            "durationSec": int(dur_ticks // 10_000_000) if dur_ticks else 0,
        }


def make_handler(name, backend, token, local_root):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):
            print(f"[bridge] {fmt % args}", flush=True)

        def send_json(self, code, obj):
            body = json.dumps(obj).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def check_auth(self):
            if not token:
                return True
            hdr = self.headers.get("Authorization", "")
            return hdr == f"Bearer {token}"

        def send_file_range(self, path):
            total = os.path.getsize(path)
            mime = mimetypes.guess_type(path)[0] or "audio/flac"
            rng = self.headers.get("Range")
            with open(path, "rb") as f:
                if rng and rng.startswith("bytes="):
                    start_s, end_s = rng.split("=", 1)[1].split(",")[0].strip().split("-", 1)
                    start = int(start_s) if start_s else 0
                    end = min(int(end_s) if end_s else total - 1, total - 1)
                    if start >= total:
                        self.send_response(416)
                        self.send_header("Content-Range", f"bytes */{total}")
                        self.end_headers()
                        return
                    f.seek(start)
                    data = f.read(end - start + 1)
                    self.send_response(206)
                    self.send_header("Content-Type", mime)
                    self.send_header("Accept-Ranges", "bytes")
                    self.send_header("Content-Range", f"bytes {start}-{end}/{total}")
                    self.send_header("Content-Length", str(len(data)))
                    self.end_headers()
                    self.wfile.write(data)
                else:
                    data = f.read()
                    self.send_response(200)
                    self.send_header("Content-Type", mime)
                    self.send_header("Accept-Ranges", "bytes")
                    self.send_header("Content-Length", str(total))
                    self.end_headers()
                    self.wfile.write(data)

        def do_GET(self):
            parsed = urllib.parse.urlparse(self.path)
            qs = urllib.parse.parse_qs(parsed.query)
            if parsed.path == "/manifest.json":
                return self.send_json(200, {
                    "name": name,
                    "version": "1.0.0",
                    "description": "Self-hosted lossless bridge for Mooziac",
                    "endpoints": {"health": "/health", "resolve": "/resolve"},
                })
            if not self.check_auth():
                return self.send_json(401, {"error": "unauthorized"})
            if parsed.path == "/health":
                return self.send_json(200, {"ok": True, "name": name, "version": "1.0.0"})
            if parsed.path == "/resolve":
                title = qs.get("title", [""])[0]
                artist = qs.get("artist", [""])[0]
                dur = int((qs.get("duration", ["0"])[0] or "0"))
                host = self.headers.get("Host", f"127.0.0.1:{self.server.server_port}")
                scheme = self.headers.get("X-Forwarded-Proto", "http")
                result = backend.resolve(title, artist, dur, f"{scheme}://{host}")
                if not result:
                    return self.send_json(404, {"error": "not found"})
                return self.send_json(200, {k: v for k, v in result.items() if v is not None})
            if parsed.path == "/file" and local_root:
                target = os.path.realpath(qs.get("p", [""])[0])
                if not target.startswith(local_root + os.sep) or not os.path.isfile(target):
                    return self.send_json(403, {"error": "forbidden"})
                return self.send_file_range(target)
            self.send_json(404, {"error": "unknown endpoint"})

    return Handler


def main():
    p = argparse.ArgumentParser(description="Mooziac Self-Hosted Lossless Addon Bridge")
    p.add_argument("--port", type=int, default=8766)
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--name", default="My Lossless Library")
    p.add_argument("--token", default="", help="Optional Bearer token required by Mooziac")
    p.add_argument("--dir", default="", help="Local FLAC/ALAC/WAV folder")
    p.add_argument("--subsonic-url", default="")
    p.add_argument("--subsonic-user", default="")
    p.add_argument("--subsonic-pass", default="")
    p.add_argument("--jellyfin-url", default="")
    p.add_argument("--jellyfin-key", default="")
    args = p.parse_args()

    local_root = None
    if args.subsonic_url:
        backend = SubsonicBackend(args.subsonic_url, args.subsonic_user, args.subsonic_pass)
    elif args.jellyfin_url:
        backend = JellyfinBackend(args.jellyfin_url, args.jellyfin_key)
    elif args.dir:
        local_root = os.path.realpath(args.dir)
        backend = LocalFolderBackend(local_root)
    else:
        raise SystemExit("Provide one of --dir, --subsonic-url, or --jellyfin-url")

    srv = ThreadingHTTPServer((args.host, args.port), make_handler(args.name, backend, args.token, local_root))
    print(f"Mooziac bridge '{args.name}' listening on http://{args.host}:{args.port}/manifest.json", flush=True)
    srv.serve_forever()


if __name__ == "__main__":
    main()
