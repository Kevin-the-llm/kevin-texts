"""Reads the preview of a website: its title, a few words and its picture.

The link comes from a text, so anyone can choose it. That is why:
  - only public internet addresses are asked, never the home network. The name
    is looked up once and that same address is used, at every "go to" step;
  - only the normal web ports (80 and 443) are used, and no login in a link;
  - a website gets a limited time and a limited number of bytes;
  - a picture is passed on only if it is a JPEG, PNG or WebP of a fair size.

No cookie, login or name of the person goes to the website.
"""
import base64
import html.parser
import http.client
import ipaddress
import socket
import ssl
import struct
import threading
import time
import urllib.parse

MAX_WEB_STEPS = 5
MAX_PAGE_BYTES = 1024 * 1024
MAX_PICTURE_BYTES = 1024 * 1024
MAX_PICTURE_PIXELS = 12_000_000
MAX_TITLE = 120
MAX_DESCRIPTION = 200
# For the whole preview: every "go to" step, the page and the picture.
MAX_SECONDS = 20
# For one silent moment of a website.
SILENT_SECONDS = 6
CHUNK_BYTES = 64 * 1024

WEB_PORTS = {"http": 80, "https": 443}
REDIRECT_CODES = (301, 302, 303, 307, 308)
PAGE_TYPES = ("text/html", "application/xhtml+xml")
# Some Python text codecs are slow on purpose-made bytes, so only real ones.
CHARSETS = ("utf-8", "iso-8859-1", "iso-8859-2", "iso-8859-15", "windows-1250",
            "windows-1251", "windows-1252", "koi8-r", "shift_jis", "euc-jp",
            "euc-kr", "gb2312", "gbk", "gb18030", "big5")
WEB_HEADERS = {
    "User-Agent": "Mozilla/5.0 (compatible; LinkPreview/1.0)",
    "Accept": "text/html,application/xhtml+xml,image/jpeg,image/png,image/webp",
    # Nothing packed: a small packed answer could unpack to a huge one.
    "Accept-Encoding": "identity",
    "Connection": "close",
}

NO_PREVIEW = {"found": False}

_tls = ssl.create_default_context()
# Each fetch can hold a few MB, and the container has little memory.
_fetch_slots = threading.BoundedSemaphore(4)


class AskFailed(Exception):
    """There was no real answer (no network, a timeout, a 5xx). Not kept."""


class WebAnswer:
    """What one website said: where to go next, or a body."""

    def __init__(self, url, next_url=None, content_type="", charset=None, body=b""):
        self.url = url
        self.next_url = next_url
        self.content_type = content_type
        self.charset = charset
        self.body = body


def ascii_host(host):
    """The host as the web's name system writes it, or "" if it can't be one."""
    try:
        # The app writes letters of other alphabets in a host as %XX.
        return urllib.parse.unquote(host, errors="strict").encode("idna").decode()
    except UnicodeError:
        return ""


def is_web_link(url):
    """True for a link to a website we may ask, as far as its words tell.
    Whether the address is public is checked when connecting."""
    try:
        parts = urllib.parse.urlsplit(url)
        port = parts.port
    except ValueError:
        return False
    if parts.scheme not in WEB_PORTS or "@" in parts.netloc:
        return False
    if port is not None and port != WEB_PORTS[parts.scheme]:
        return False
    return "." in ascii_host(parts.hostname or "")


def is_public(address):
    """True for an address on the internet, not at home or on this machine."""
    parsed = ipaddress.ip_address(address)
    return parsed.is_global and not parsed.is_multicast


def public_address(host):
    """The IPv4 address of a host. Raises AskFailed if the host has none, or
    if any of its addresses is not public."""
    try:
        found = socket.getaddrinfo(host, None, socket.AF_INET, socket.SOCK_STREAM)
    except (OSError, UnicodeError):
        raise AskFailed() from None
    addresses = [entry[4][0] for entry in found]
    if not addresses:
        raise AskFailed()
    for address in addresses:
        if not is_public(address):
            raise AskFailed()
    return addresses[0]


class PublicConnection(http.client.HTTPConnection):
    """A connection to a public address only, which can be cut off."""

    def __init__(self, scheme, host):
        port = WEB_PORTS[scheme]
        super().__init__(host, port, timeout=SILENT_SECONDS)
        # Keeps the port out of the Host header.
        self.default_port = port
        self.is_secure = scheme == "https"
        self.is_cut = False
        self._open_socket = None

    def connect(self):
        """Connect to the address that was checked, not to the name: a second
        look-up of the name could give a home address."""
        address = public_address(self.host)
        plain_socket = socket.create_connection((address, self.port), self.timeout)
        self._open_socket = plain_socket
        if self.is_secure:
            self._open_socket = _tls.wrap_socket(
                plain_socket, server_hostname=self.host, do_handshake_on_connect=False)
        self.sock = self._open_socket
        # The time can run out before there is a socket to cut.
        if self.is_cut:
            raise TimeoutError()
        if self.is_secure:
            self.sock.do_handshake()

    def cut_off(self):
        """End the connection from another thread, when the time is up."""
        self.is_cut = True
        if self._open_socket is None:
            return
        try:
            # The plain shutdown: TLS's own one is not safe during a read.
            socket.socket.shutdown(self._open_socket, socket.SHUT_RDWR)
        except OSError:
            pass


def request_path(parts):
    """The path and query of a link, with other letters written as %XX."""
    path = urllib.parse.quote(parts.path or "/", safe="/%:@!$&'()*+,;=~")
    if not parts.query:
        return path
    return path + "?" + urllib.parse.quote(parts.query, safe="/?%:@!$&'()*+,;=~[]")


def ask_once(url, deadline, read_body):
    """Ask one website one time. None: it has nothing to show."""
    seconds_left = deadline - time.monotonic()
    if seconds_left <= 0:
        raise AskFailed()
    parts = urllib.parse.urlsplit(url)
    connection = PublicConnection(parts.scheme, ascii_host(parts.hostname or ""))
    timer = threading.Timer(seconds_left, connection.cut_off)
    timer.daemon = True
    timer.start()
    try:
        connection.request("GET", request_path(parts), headers=WEB_HEADERS)
        with connection.getresponse() as response:
            answer = read_answer(url, response, read_body)
    except (OSError, http.client.HTTPException, ValueError):
        raise AskFailed() from None
    finally:
        timer.cancel()
        connection.close()
    # A cut body can look like a whole one.
    if connection.is_cut:
        raise AskFailed()
    return answer


def read_answer(url, response, read_body):
    """Turn a website's response into a WebAnswer, or None."""
    if response.status in REDIRECT_CODES:
        target = response.headers.get("Location", "")
        if not target:
            return None
        return WebAnswer(url, next_url=urllib.parse.urljoin(url, target))
    if response.status >= 500:
        raise AskFailed()
    if response.status != 200:
        return None
    if response.headers.get("Content-Encoding", "identity").lower() != "identity":
        return None
    return WebAnswer(
        url,
        content_type=response.headers.get_content_type(),
        charset=response.headers.get_content_charset(),
        body=read_body(response),
    )


def fetch(url, deadline, read_body):
    """Follow a link to its end and give the last answer, or None."""
    for _ in range(MAX_WEB_STEPS):
        if not is_web_link(url):
            return None
        answer = ask_once(url, deadline, read_body)
        if answer is None or answer.next_url is None:
            return answer
        url = answer.next_url
    return None


def read_page_head(response):
    """The start of a page, up to the end of its <head>."""
    if response.headers.get_content_type() not in PAGE_TYPES:
        return b""
    page = b""
    while len(page) < MAX_PAGE_BYTES:
        chunk = response.read(CHUNK_BYTES)
        if not chunk:
            break
        # The end mark can lie across two chunks.
        search_from = max(0, len(page) - len(b"</head>"))
        page += chunk
        head_end = page.lower().find(b"</head>", search_from)
        if head_end >= 0:
            return page[:head_end]
    return page


def read_picture(response):
    """The bytes of a picture, or nothing if it is too big."""
    data = response.read(MAX_PICTURE_BYTES + 1)
    if len(data) > MAX_PICTURE_BYTES:
        return b""
    return data


class HeadReader(html.parser.HTMLParser):
    """Collects the title and the preview tags of a page."""

    def __init__(self):
        super().__init__()
        self.tags = {}
        self.title = ""
        self._is_in_title = False

    def handle_starttag(self, tag, attrs):
        if tag == "title" and not self.title:
            self._is_in_title = True
        if tag == "meta":
            self._keep_meta(dict(attrs))

    def handle_endtag(self, tag):
        if tag == "title":
            self._is_in_title = False

    def handle_data(self, data):
        if self._is_in_title:
            self.title += data

    def _keep_meta(self, attributes):
        """Keep the first value of each tag."""
        name = (attributes.get("property") or attributes.get("name") or "").lower()
        content = (attributes.get("content") or "").strip()
        if name and content and name not in self.tags:
            self.tags[name] = content

    def first(self, *names):
        """The value of the first of these tags that the page has, or ""."""
        for name in names:
            if name in self.tags:
                return self.tags[name]
        return ""


def page_words(answer):
    """The page as text, in its own alphabet."""
    charset = answer.charset or charset_in(answer.body)
    if charset not in CHARSETS:
        charset = "utf-8"
    return answer.body.decode(charset, errors="replace")


def charset_in(body):
    """The charset a page names in its first bytes, or ""."""
    start = body[:2048].decode("ascii", errors="replace").lower()
    _, found, after = start.partition("charset=")
    if not found:
        return ""
    words = after.lstrip("\"' ")
    for end_mark in "\"' />;":
        words = words.split(end_mark, 1)[0]
    return words


def clean_words(words, longest):
    """One line with no hidden signs, such as those that turn text around."""
    visible = ""
    for letter in words[:longest * 10]:
        if letter.isspace():
            visible += " "
        elif letter.isprintable():
            visible += letter
    line = " ".join(visible.split())
    if len(line) > longest:
        return line[:longest - 1].rstrip() + "…"
    return line


def jpeg_size(data):
    """The width and height in a JPEG, or None."""
    at = 2
    while at + 9 <= len(data) and data[at] == 0xFF:
        marker = data[at + 1]
        if marker == 0xFF:
            at += 1
            continue
        # C0 to CF hold the size, except for these three.
        if 0xC0 <= marker <= 0xCF and marker not in (0xC4, 0xC8, 0xCC):
            height, width = struct.unpack(">HH", data[at + 5:at + 9])
            return width, height
        at += 2 + int.from_bytes(data[at + 2:at + 4], "big")
    return None


def webp_size(data):
    """The width and height in a WebP, or None."""
    kind = data[12:16]
    if kind == b"VP8X":
        width = int.from_bytes(data[24:27], "little") + 1
        height = int.from_bytes(data[27:30], "little") + 1
        return width, height
    if kind == b"VP8 ":
        width, height = struct.unpack("<HH", data[26:30])
        return width & 0x3FFF, height & 0x3FFF
    if kind == b"VP8L":
        bits = int.from_bytes(data[21:25], "little")
        return (bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1
    return None


def picture_size(data):
    """The width and height in a picture's first bytes, or None for a file
    that is not a JPEG, PNG or WebP."""
    if len(data) < 30:
        return None
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        return struct.unpack(">II", data[16:24])
    if data.startswith(b"\xff\xd8"):
        return jpeg_size(data)
    if data.startswith(b"RIFF") and data[8:12] == b"WEBP":
        return webp_size(data)
    return None


def is_good_picture(data):
    """False for a picture whose size could fill the phone's memory."""
    size = picture_size(data)
    if size is None:
        return False
    width, height = size
    return 0 < width * height <= MAX_PICTURE_PIXELS


def picture_of(page_url, picture_link, deadline):
    """The page's picture as base64, or "". A preview works without one."""
    if not picture_link:
        return ""
    try:
        picture_url = urllib.parse.urljoin(page_url, picture_link)
        answer = fetch(picture_url, deadline, read_picture)
    except (AskFailed, ValueError):
        return ""
    if answer is None or not is_good_picture(answer.body):
        return ""
    return base64.b64encode(answer.body).decode()


def website_preview(url):
    """The title, words and picture of the website behind a link."""
    with _fetch_slots:
        deadline = time.monotonic() + MAX_SECONDS
        answer = fetch(url, deadline, read_page_head)
        if answer is None or answer.content_type not in PAGE_TYPES:
            return NO_PREVIEW
        page = HeadReader()
        page.feed(page_words(answer))
        title = clean_words(
            page.first("og:title", "twitter:title") or page.title, MAX_TITLE)
        if not title:
            return NO_PREVIEW
        picture_link = page.first(
            "og:image:secure_url", "og:image", "og:image:url", "twitter:image")
        return {
            "found": True,
            "title": title,
            "description": clean_words(
                page.first("og:description", "twitter:description", "description"),
                MAX_DESCRIPTION),
            "picture": picture_of(answer.url, picture_link, deadline),
        }
