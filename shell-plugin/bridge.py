#!/usr/bin/env python3
"""Bridge between the MusicBee desktop widgets and the MusicBee Remote plugin
(mbrc, protocol 4, 127.0.0.1:3000).

stdout: one JSON line whenever something changes
  {"connected": true, "playing": true, "state": "Playing",
   "title": "...", "artist": "...", "album": "...", "cover": "/path.jpg",
   "pos": 61234, "total": 245000, "shuffle": "off", "repeat": "None",
   "volume": 70,                      MusicBee's own volume 0..100 (-1 unknown)
   "accent": "#e0a040",           the cover's main colour (rays, rings)
   "palette": ["#..", ...],       4 vivid colours of the cover (screen frame)
   "prev": [{"position": 11, "title": "...", "artist": "...", "cover": "/p.jpg",
             "accent": "#..."}, ...],
   "next": [...],                     prev/next: nearest first, up to 3 each
   "rows": [{..., "before": true}, ...], "browsing": false}
                                      rows: the 6 songs the list shows, top
                                      to bottom (never the playing one), with
                                      HIDDEN more above and below: 12 in all
  {"connected": false}
stdin: one command per line
  playpause | next | previous | shuffle | repeat | play <position> | seek <ms>
  volume <0..100>  set MusicBee's volume
  find <letter>   scroll the song list to the first artist starting with the
                  letter (again: the next such artist)
  browse <n>      scroll the song list n songs (+ later, - earlier); it goes
                  back to the playing song by itself after BROWSE_IDLE s

Covers: the playing track's comes from the plugin; the neighbours' are
extracted from their files with ffmpeg (embedded art, else cover/folder image
beside the file) into ~/.cache/mikhail.musicbee-desktop, in a background thread.
Exits when the shell (its parent) goes away or closes stdin.
"""
import base64, colorsys, hashlib, json, os, queue, select, socket, subprocess, sys, threading, time

HOST, PORT = "127.0.0.1", int(os.environ.get("MBRC_PORT", "3000"))
CLIENT_ID = "omarchy-desktop"
PREFIX = os.environ.get("MUSICBEE_PREFIX") or next(
    (p for p in map(os.path.expanduser, ("~/.local/share/wineprefixes/musicbee", "~/.wine"))
     if os.path.isdir(os.path.join(p, "dosdevices"))), os.path.expanduser("~/.wine"))
CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME", os.path.expanduser("~/.cache")), "mikhail.musicbee-desktop")
MAX_COVER_BYTES = 25_000_000
NEIGHBOURS = 3
PAGE = 200
ROWS = 6
HIDDEN = 3                        # hidden rows above and below, to slide in
BROWSE_IDLE = 60.0                # fallback; the widget asks to go back sooner
LIST_REFRESH = 20.0               # re-read the queue this often: MusicBee does not
                                  # always say when songs are added to it
COMMANDS = {"playpause": "playerplaypause", "next": "playernext", "previous": "playerprevious"}

parent = os.getppid()
os.makedirs(CACHE, exist_ok=True)


def clip(v, n=300):
    return str(v if v is not None else "")[:n]


def linux_path(win_path):
    """C:\\users\\me\\Music\\a.mp3 -> real path through the prefix's dosdevices."""
    if not isinstance(win_path, str) or len(win_path) < 3 or win_path[1:3] != ":\\":
        return ""
    drive = os.path.join(PREFIX, "dosdevices", win_path[0].lower() + ":")
    path = os.path.realpath(os.path.join(drive, win_path[3:].replace("\\", "/")))
    return path if os.path.isfile(path) else ""


FALLBACK = "#f5c451"
ACCENTS_FILE = os.path.join(CACHE, "accents.json")
try:
    with open(ACCENTS_FILE) as fh:
        _accents = {k: v for k, v in json.load(fh).items()
                    if isinstance(k, str) and isinstance(v, str) and os.path.exists(k)}
except (OSError, ValueError, AttributeError):
    _accents = {}


def accent(path):
    """The cover's main vivid colour as #rrggbb, made bright enough to glow on
    a dark desktop. Grey covers give a soft white; no cover gives gold."""
    if not path:
        return FALLBACK
    if path in _accents:
        return _accents[path]
    try:
        raw = subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-i", path, "-frames:v", "1",
                              "-vf", "scale=40:40", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
                             stdin=subprocess.DEVNULL, capture_output=True, timeout=10).stdout
    except (OSError, subprocess.TimeoutExpired):
        raw = b""
    if len(raw) < 300:
        return FALLBACK
    bins = [[0.0, 0.0, 0.0, 0.0] for _ in range(24)]   # weight, r, g, b per hue
    for i in range(0, len(raw) - 2, 3):
        r, g, b = raw[i] / 255, raw[i + 1] / 255, raw[i + 2] / 255
        h, s, v = colorsys.rgb_to_hsv(r, g, b)
        if s < 0.22 or v < 0.18:
            continue
        w = s * s * (0.4 + v)
        bn = bins[int(h * 24) % 24]
        bn[0] += w; bn[1] += r * w; bn[2] += g * w; bn[3] += b * w
    # a hue counts together with its neighbours, so a gradient isn't split up
    score = [bins[i - 1][0] * 0.5 + bins[i][0] + bins[(i + 1) % 24][0] * 0.5 for i in range(24)]
    best = max(range(24), key=lambda i: score[i])
    w = bins[best][0]
    if w < 0.6:                                      # almost no colour at all
        out = "#e9e6f0"
    else:
        h, s, v = colorsys.rgb_to_hsv(bins[best][1] / w, bins[best][2] / w, bins[best][3] / w)
        r, g, b = colorsys.hsv_to_rgb(h, min(0.9, max(0.5, s)), max(0.88, v))
        out = "#%02x%02x%02x" % (round(r * 255), round(g * 255), round(b * 255))
    if len(_accents) > 3000:
        _accents.clear()
    _accents[path] = out
    return out


_palettes = {}


def palette(path):
    """4 vivid colours of the cover as #rrggbb, its strongest hues first (a
    cover with fewer gets shades of them), for the screen frame."""
    if not path:
        return [FALLBACK, "#f08a3c", "#f5e08a", "#e0603c"]
    if path in _palettes:
        return _palettes[path]
    try:
        raw = subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-i", path, "-frames:v", "1",
                              "-vf", "scale=40:40", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
                             stdin=subprocess.DEVNULL, capture_output=True, timeout=10).stdout
    except (OSError, subprocess.TimeoutExpired):
        raw = b""
    bins = [[0.0, 0.0, 0.0, 0.0] for _ in range(24)]
    for i in range(0, len(raw) - 2, 3):
        r, g, b = raw[i] / 255, raw[i + 1] / 255, raw[i + 2] / 255
        h, sat, v = colorsys.rgb_to_hsv(r, g, b)
        if sat < 0.18 or v < 0.15:
            continue
        w = sat * sat * (0.4 + v)
        bn = bins[int(h * 24) % 24]
        bn[0] += w; bn[1] += r * w; bn[2] += g * w; bn[3] += b * w
    score = [bins[i - 1][0] * 0.5 + bins[i][0] + bins[(i + 1) % 24][0] * 0.5 for i in range(24)]
    hues = []                                        # (h, s) of distinct peaks
    for i in sorted(range(24), key=lambda i: -score[i]):
        w = bins[i][0]
        if w < 0.3 or score[i] < score[max(range(24), key=lambda j: score[j])] * 0.08:
            break
        if any(min(abs(i - j), 24 - abs(i - j)) < 3 for j, _ in hues):
            continue
        h, sat, _ = colorsys.rgb_to_hsv(bins[i][1] / w, bins[i][2] / w, bins[i][3] / w)
        hues.append((i, (h, sat)))
        if len(hues) == 4:
            break
    if not hues:                                     # a grey cover: soft whites and its accent
        base = colorsys.rgb_to_hsv(*(int(accent(path)[k:k + 2], 16) / 255 for k in (1, 3, 5)))
        hues = [(0, (base[0], base[1]))]
    cols = [hs for _, hs in hues]
    n = len(cols)
    for k in range(4 - n):                           # shades: the hue turned a little
        h, sat = cols[k % n]
        cols.append(((h + (0.06, -0.06, 0.12)[k]) % 1.0, sat))
    out = []
    for h, sat in cols:
        r, g, b = colorsys.hsv_to_rgb(h, min(0.9, max(0.55, sat)), 0.95)
        out.append("#%02x%02x%02x" % (round(r * 255), round(g * 255), round(b * 255)))
    if len(_palettes) > 500:
        _palettes.clear()
    _palettes[path] = out
    return out


def save_accents():
    try:
        tmp = ACCENTS_FILE + ".tmp"
        with open(tmp, "w") as fh:
            json.dump(dict(_accents), fh)
        os.replace(tmp, ACCENTS_FILE)
    except OSError:
        pass


class Covers:
    """Extracts neighbour covers in one worker thread; calls back when done."""

    def __init__(self, on_ready):
        self.on_ready = on_ready
        self.jobs = queue.Queue()
        self.pending = set()
        self.lock = threading.Lock()
        threading.Thread(target=self.work, daemon=True).start()

    def target(self, win_path):
        return os.path.join(CACHE, "nb-%s.jpg" % hashlib.sha1(win_path.encode()).hexdigest()[:20])

    def get(self, win_path):
        """Cached cover path, or "" (and queue an extraction) when not there yet."""
        if not win_path:
            return ""
        art = self.target(win_path)
        # a cached cover (or "none") older than the song's file is stale: the
        # tags were edited since (new artwork, or a read that failed while
        # MusicBee was writing the file), so read it again
        src = linux_path(win_path)
        try:
            changed = os.path.getmtime(src) if src else 0
        except OSError:
            changed = 0
        for cached in (art, art + ".none"):
            try:
                if os.path.getmtime(cached) < changed:
                    os.remove(cached)
            except OSError:
                pass
        if os.path.exists(art):
            return art
        if os.path.exists(art + ".none"):
            return ""
        with self.lock:
            if art not in self.pending:
                self.pending.add(art)
                self.jobs.put((win_path, art))
        return ""

    def ffmpeg(self, src, art, video_stream):
        tmp = art + ".tmp.jpg"
        args = ["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", src]
        if video_stream:
            args += ["-an", "-map", "0:v:0"]
        args += ["-frames:v", "1", "-vf", "scale=256:256:force_original_aspect_ratio=increase,crop=256:256", tmp]
        try:
            ok = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL, timeout=20).returncode == 0
        except (OSError, subprocess.TimeoutExpired):
            ok = False
        if ok and os.path.getsize(tmp) > 0:
            os.replace(tmp, art)
            return True
        try:
            os.remove(tmp)
        except OSError:
            pass
        return False

    def accent(self, art):
        """The cover's colour if known, else gold for now (and work it out in
        the worker): ffmpeg takes ~50 ms, too slow for the main loop while
        the list is being scrolled."""
        if not art:
            return FALLBACK
        if art in _accents:
            return _accents[art]
        with self.lock:
            if ("accent", art) not in self.pending:
                self.pending.add(("accent", art))
                self.jobs.put((None, art))
        return FALLBACK

    def work(self):
        while True:
            win_path, art = self.jobs.get()
            if win_path is None:              # an accent job
                accent(art)
                with self.lock:
                    self.pending.discard(("accent", art))
                    idle = self.jobs.empty()
                if idle:
                    save_accents()
                self.on_ready()
                continue
            src = linux_path(win_path)
            done = bool(src) and self.ffmpeg(src, art, True)
            if not done and src:
                folder = os.path.dirname(src)
                for name in ("cover.jpg", "cover.png", "folder.jpg", "folder.png", "Cover.jpg", "Folder.jpg", "front.jpg"):
                    p = os.path.join(folder, name)
                    if os.path.isfile(p) and self.ffmpeg(p, art, False):
                        done = True
                        break
            if not done:
                open(art + ".none", "w").close()
            if done:
                accent(art)                   # work out its colour here, not in the main loop
                if self.jobs.empty():
                    save_accents()
            with self.lock:
                self.pending.discard(art)
            self.on_ready()


class Bridge:
    def __init__(self):
        self.sock = None
        self.buf = b""
        self.handshook = False
        self.next_try = 0.0
        self.next_poll = 0.0
        self.state = {}
        self.items = {}            # position -> {title, artist, path}
        self.list_total = 0
        self.loading = None        # the queue being read in, swapped in when complete
        self.next_list = 0.0
        self.last_out = None
        self.shift = 0             # how far the list is scrolled from the playing song
        self.browse_until = 0.0
        self.order = None          # sorted list positions (cache)
        self.inbuf = b""
        self.wake_r, self.wake_w = os.pipe()
        self.covers = Covers(lambda: os.write(self.wake_w, b"."))

    # ---------------------------------------------------------------- output
    def neighbours(self):
        path = self.state.get("path", "")
        if not path or not self.items:
            return [], []
        cur = next((p for p, it in self.items.items() if it["path"] == path), None)
        if cur is None:
            return [], []

        def pick(positions):
            out = []
            for p in positions:
                it = self.items.get(p)
                if it:
                    art = self.covers.get(it["path"])
                    out.append({"position": p, "title": it["title"], "artist": it["artist"],
                                "cover": art, "accent": self.covers.accent(art)})
            return out
        return (pick(range(cur - 1, cur - 1 - NEIGHBOURS, -1)),
                pick(range(cur + 1, cur + 1 + NEIGHBOURS)))

    def current(self):
        path = self.state.get("path", "")
        if not path:
            return None
        return next((p for p, it in self.items.items() if it["path"] == path), None)

    def window(self, cur):
        """List positions of the shown rows: ROWS songs of the queue without the
        playing one, centred on it and moved by self.shift (kept in range)."""
        if self.order is None:
            self.order = sorted(self.items)
        others = [p for p in self.order if p != cur]
        if not others:
            return []
        below = sum(1 for p in others if p < cur)          # songs before the playing one
        home = below - ROWS // 2
        lo, hi = min(0, home), max(home, len(others) - ROWS)
        start = max(lo, min(hi, home + self.shift))
        self.shift = start - home                           # don't scroll past either end
        # plus HIDDEN songs above and below, which slide in when the list
        # moves; past either end of the queue a row is empty (None)
        return [others[i] if 0 <= i < len(others) else None
                for i in range(start - HIDDEN, start + ROWS + HIDDEN)]

    @staticmethod
    def artist_key(artist):
        """The artist's name for matching a typed letter: lower case, without
        leading quotes, dots and spaces."""
        a = str(artist or "").strip().lower()
        i = 0
        while i < len(a) and not a[i].isalnum():
            i += 1
        return a[i:]

    def find(self, letter):
        """Scroll the list so the first song by an artist starting with letter
        is the top row. Pressing it again goes on to the next artist with that
        letter, and round to the first after the last."""
        letter = letter.lower()
        cur = self.current()
        if cur is None or not letter.isalnum():
            return
        if self.order is None:
            self.order = sorted(self.items)
        others = [p for p in self.order if p != cur]
        if not others:
            return
        keys = [self.artist_key(self.items[p]["artist"]) for p in others]
        home = sum(1 for p in others if p < cur) - ROWS // 2
        top = max(0, min(len(others) - 1, home + self.shift))
        start = 0
        if keys[top].startswith(letter):
            # already on such an artist: the next one with the same letter
            start = top + 1
            while start < len(keys) and keys[start] == keys[top]:
                start += 1
        for i in list(range(start, len(keys))) + list(range(0, start)):
            if keys[i].startswith(letter):
                self.shift = i - home
                return

    def rows(self):
        cur = self.current()
        if cur is None:
            return []
        out = []
        for p in self.window(cur):
            it = self.items.get(p) if p is not None else None
            if not it:
                out.append(None)
                continue
            art = self.covers.get(it["path"])
            out.append({"position": p, "title": it["title"], "artist": it["artist"],
                        "cover": art, "accent": self.covers.accent(art), "before": p < cur})
        return out

    def emit(self):
        if self.sock is None or not self.handshook:
            out = {"connected": False}
        else:
            s = self.state
            prev, nxt = self.neighbours()
            out = {"connected": True,
                   "state": s.get("state", "Stopped"),
                   "playing": s.get("state") == "Playing",
                   "title": s.get("title", ""), "artist": s.get("artist", ""),
                   "album": s.get("album", ""), "cover": s.get("cover", ""),
                   "accent": accent(s.get("cover", "")),
                   "palette": palette(s.get("cover", "")),
                   "pos": s.get("pos", 0), "total": s.get("total", 0),
                   "shuffle": s.get("shuffle", "off"), "repeat": s.get("repeat", "None"),
                   "volume": s.get("volume", -1),
                   "prev": prev, "next": nxt,
                   "rows": self.rows(), "browsing": self.shift != 0}
        line = json.dumps(out, ensure_ascii=False)
        if line != self.last_out:
            self.last_out = line
            sys.stdout.write(line + "\n")
            sys.stdout.flush()

    # --------------------------------------------------------------- network
    def send(self, context, data):
        try:
            self.sock.sendall((json.dumps({"context": context, "data": data}) + "\r\n").encode())
            return True
        except OSError:
            self.drop()
            return False

    def connect(self):
        try:
            s = socket.create_connection((HOST, PORT), timeout=2)
        except OSError:
            self.next_try = time.monotonic() + 2
            self.emit()
            return
        s.setblocking(False)
        self.sock, self.buf, self.handshook, self.state = s, b"", False, {}
        self.items, self.list_total, self.loading = {}, 0, None
        self.send("player", "Android")
        self.send("protocol", {"protocol_version": 4, "no_broadcast": False, "client_id": CLIENT_ID})

    def drop(self):
        if self.sock is not None:
            try:
                self.sock.close()
            except OSError:
                pass
        self.sock, self.handshook = None, False
        self.next_try = time.monotonic() + 2
        self.emit()

    def fetch_list(self):
        """Read the whole queue again. The old one stays shown until the new
        one is complete, so a refresh never empties the list for a moment."""
        self.loading = {}
        self.next_list = time.monotonic() + LIST_REFRESH
        self.send("nowplayinglist", {"offset": 0, "limit": PAGE})

    # -------------------------------------------------------------- messages
    def save_cover(self, data):
        if not isinstance(data, dict):
            return
        status = data.get("status")
        if status == 1:                       # ready, but not included: ask for it
            self.send("nowplayingcover", None)
            return
        if status != 200 or not isinstance(data.get("cover"), str):
            self.state["cover"] = ""
            return
        b64 = data["cover"]
        if len(b64) > MAX_COVER_BYTES * 4 // 3:
            self.state["cover"] = ""
            return
        try:
            raw = base64.b64decode(b64, validate=False)
        except ValueError:
            self.state["cover"] = ""
            return
        if raw[:3] == b"\xff\xd8\xff":
            ext = "jpg"
        elif raw[:8] == b"\x89PNG\r\n\x1a\n":
            ext = "png"
        else:
            self.state["cover"] = ""
            return
        path = os.path.join(CACHE, "np-%s.%s" % (hashlib.sha1(raw).hexdigest()[:20], ext))
        if not os.path.exists(path):
            tmp = path + ".tmp"
            with open(tmp, "wb") as fh:
                fh.write(raw)
            os.replace(tmp, path)
        self.state["cover"] = path

    def take_page(self, data):
        if not isinstance(data, dict) or not isinstance(data.get("data"), list):
            return
        total, offset = data.get("total"), data.get("offset")
        if not isinstance(total, int) or not isinstance(offset, int):
            return
        if self.loading is None:
            return                            # a stray page from an older read
        self.list_total = min(total, 100_000)
        for it in data["data"][:PAGE]:
            if isinstance(it, dict) and isinstance(it.get("position"), int):
                self.loading[it["position"]] = {"title": clip(it.get("title")), "artist": clip(it.get("artist")),
                                                "path": clip(it.get("path"), 1000)}
        nxt = offset + PAGE
        if nxt < self.list_total and data["data"]:
            self.send("nowplayinglist", {"offset": nxt, "limit": PAGE})
            return
        if self.loading != self.items:        # complete: show it
            self.items, self.order = self.loading, None
        self.loading = None

    def handle(self, msg):
        ctx, data = msg.get("context"), msg.get("data")
        st = self.state
        if ctx == "protocol":
            self.handshook = True
            self.send("init", None)           # pushes track, status, cover
            self.send("playervolume", None)   # and the volume
            self.fetch_list()
            self.next_poll = time.monotonic()
        elif ctx == "ping":
            self.send("pong", "")
        elif ctx == "nowplayingtrack" and isinstance(data, dict):
            st.update(artist=clip(data.get("artist")), title=clip(data.get("title")),
                      album=clip(data.get("album")), path=clip(data.get("path"), 1000), pos=0)
            self.shift = 0                    # a new song: the list shows its neighbours again
            self.next_poll = time.monotonic()
            if self.loading is None:          # and the queue may have grown meanwhile
                self.fetch_list()
        elif ctx == "playerstate" and isinstance(data, str):
            st["state"] = data
        elif ctx == "playerstatus" and isinstance(data, dict):
            if isinstance(data.get("playerstate"), str):
                st["state"] = data["playerstate"]
            if isinstance(data.get("playershuffle"), str):
                st["shuffle"] = data["playershuffle"]
            if isinstance(data.get("playerrepeat"), str):
                st["repeat"] = data["playerrepeat"]
            vol = self.as_volume(data.get("playervolume"))
            if vol is not None:
                st["volume"] = vol
        elif ctx == "playervolume":
            vol = self.as_volume(data)
            if vol is None:
                return
            st["volume"] = vol
        elif ctx == "playershuffle" and isinstance(data, (str, bool)):
            st["shuffle"] = data if isinstance(data, str) else ("shuffle" if data else "off")
        elif ctx == "playerrepeat" and isinstance(data, str):
            st["repeat"] = data
        elif ctx == "nowplayingcover":
            self.save_cover(data)
        elif ctx == "nowplayingposition" and isinstance(data, dict):
            cur, tot = data.get("current"), data.get("total")
            if isinstance(cur, (int, float)) and isinstance(tot, (int, float)):
                st["pos"], st["total"] = int(cur), int(tot)
        elif ctx == "nowplayinglist":
            self.take_page(data)
        elif ctx == "nowplayinglistchanged":
            self.fetch_list()
        else:
            return
        self.emit()

    @staticmethod
    def as_volume(v):
        try:
            v = int(float(v))
        except (TypeError, ValueError):
            return None
        return max(0, min(100, v))

    def read_socket(self):
        try:
            chunk = self.sock.recv(1 << 20)
        except BlockingIOError:
            return
        except OSError:
            chunk = b""
        if not chunk:
            self.drop()
            return
        self.buf += chunk
        if len(self.buf) > MAX_COVER_BYTES * 2:
            self.buf = b""
        while b"\n" in self.buf:
            raw, self.buf = self.buf.split(b"\n", 1)
            raw = raw.strip()
            if not raw:
                continue
            try:
                msg = json.loads(raw.decode("utf-8", "replace"))
            except ValueError:
                continue
            if isinstance(msg, dict):
                self.handle(msg)
                if self.sock is None:
                    return

    def command(self, line):
        parts = line.split()
        if not parts or self.sock is None or not self.handshook:
            return
        cmd = parts[0]
        if cmd in COMMANDS and len(parts) == 1:
            self.send(COMMANDS[cmd], None)
        elif cmd == "shuffle" and len(parts) == 1:
            self.send("playershuffle", "toggle")
        elif cmd == "repeat" and len(parts) == 1:
            self.send("playerrepeat", "toggle")
        elif cmd == "seek" and len(parts) == 2 and parts[1].isdigit():
            ms = int(parts[1])
            if self.send("nowplayingposition", ms):
                self.state["pos"] = ms
                self.next_poll = time.monotonic() + 0.4   # read back the real spot soon
                self.emit()
        elif cmd == "browse" and len(parts) == 2 and parts[1].lstrip("+-").isdigit():
            n = max(-50, min(50, int(parts[1])))
            self.shift = 0 if n == 0 else self.shift + n
            self.browse_until = time.monotonic() + BROWSE_IDLE   # emitted after the batch
        elif cmd == "find" and len(parts) == 2 and len(parts[1]) == 1:
            self.find(parts[1])
            self.browse_until = time.monotonic() + BROWSE_IDLE
        elif cmd == "volume" and len(parts) == 2 and parts[1].isdigit():
            vol = max(0, min(100, int(parts[1])))
            if self.send("playervolume", vol):
                self.state["volume"] = vol
                self.emit()
        elif cmd == "play" and len(parts) == 2 and parts[1].isdigit():
            self.send("nowplayinglistplay", int(parts[1]))

    # ------------------------------------------------------------------ loop
    def run(self):
        self.emit()
        while os.getppid() == parent:
            now = time.monotonic()
            if self.sock is None and now >= self.next_try:
                self.connect()
            if self.shift and now >= self.browse_until:
                self.shift = 0                # back to the playing song
                self.emit()
            # (a read that never finished is given up after another round)
            if self.sock is not None and self.handshook and not self.shift \
                    and now >= self.next_list + (0 if self.loading is None else LIST_REFRESH):
                self.fetch_list()             # not while browsing: rows would jump
            if self.sock is not None and self.handshook and now >= self.next_poll:
                self.send("nowplayingposition", None)
                self.next_poll = now + 1.0
            rlist = [sys.stdin, self.wake_r] + ([self.sock] if self.sock is not None else [])
            ready, _, _ = select.select(rlist, [], [], 0.25)
            if self.wake_r in ready:
                os.read(self.wake_r, 4096)
                self.emit()                   # a neighbour cover just arrived
            if sys.stdin in ready:
                # Read the pipe ourselves: sys.stdin.readline() would buffer a
                # burst of commands (fast scrolling) and leave all but the
                # first waiting, unseen by select, until more input came.
                chunk = os.read(sys.stdin.fileno(), 65536)
                if not chunk:
                    return
                self.inbuf += chunk
                *lines, self.inbuf = self.inbuf.split(b"\n")
                if len(self.inbuf) > 4096:
                    self.inbuf = b""
                for line in lines:
                    self.command(line.decode("utf-8", "replace"))
                self.emit()                   # once for the whole burst
            if self.sock is not None and self.sock in ready:
                self.read_socket()


if __name__ == "__main__":
    try:
        Bridge().run()
    except KeyboardInterrupt:
        pass
