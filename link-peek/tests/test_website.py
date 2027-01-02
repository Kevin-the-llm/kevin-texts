"""Tests for website.py. Run from link-peek/: python3 -m unittest discover -s tests
No test asks the internet: the websites are on this machine."""
import base64
import http.server
import os
import struct
import sys
import threading
import time
import unittest
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import website  # noqa: E402

PAGE = """<!doctype html><html><head><title>Plain title</title>
<meta property="og:title" content="Bake &amp; sale">
<meta property="og:description" content="Cakes
 and pies">
<meta property="og:image" content="/cake.png">
</head><body><title>Not this</title></body></html>"""


def png(width, height):
    """The first bytes of a PNG of this size, which is all the server reads."""
    return b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR" + struct.pack(
        ">II", width, height) + b"\x08\x06\x00\x00\x00" + b"\x00" * 4


CAKE = png(600, 300)


class Website(http.server.BaseHTTPRequestHandler):
    """A fake website. [pages]: path -> (status, headers, body)."""

    pages = {}
    asked = []

    def log_message(self, *a):
        pass

    def do_GET(self):
        Website.asked.append((self.path, dict(self.headers)))
        if self.path == "/slow":
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.end_headers()
            self.drip()
            return
        status, headers, body = Website.pages.get(self.path, (404, {}, b""))
        self.send_response(status)
        for name, value in headers.items():
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body)

    def drip(self):
        """Keep sending a little, so that no single read times out."""
        try:
            for _ in range(50):
                self.wfile.write(b"x")
                time.sleep(0.1)
        except OSError:
            pass


def html_page(words, content_type="text/html; charset=utf-8"):
    return 200, {"Content-Type": content_type}, words.encode()


class WebLinkTest(unittest.TestCase):
    def test_links_we_may_ask(self):
        for url in ("https://example.com", "http://example.com/a?b=c#d",
                    "https://example.com:443/", "https://b%C3%BCcher.example/"):
            self.assertTrue(website.is_web_link(url), url)

    def test_links_we_refuse(self):
        for url in ("ftp://example.com/", "file:///etc/passwd", "https://",
                    "https://me:pw@example.com/", "https://example.com:8443/",
                    "https://example.com:x/", "http://localhost/",
                    "https://[::1]/", "https://a..b/"):
            self.assertFalse(website.is_web_link(url), url)


class PublicAddressTest(unittest.TestCase):
    def look_up(self, *addresses):
        found = [(None, None, None, "", (address, 0)) for address in addresses]
        with mock.patch.object(website.socket, "getaddrinfo", return_value=found):
            return website.public_address("example.com")

    def test_public_address(self):
        self.assertEqual(self.look_up("93.184.216.34"), "93.184.216.34")

    def test_home_addresses_are_refused(self):
        for address in ("127.0.0.1", "10.0.0.1", "192.168.86.231", "172.16.0.1",
                        "169.254.169.254", "100.64.0.1", "0.0.0.0", "224.0.0.1"):
            with self.assertRaises(website.AskFailed, msg=address):
                self.look_up(address)

    def test_one_home_address_among_others_is_refused(self):
        with self.assertRaises(website.AskFailed):
            self.look_up("93.184.216.34", "192.168.1.1")

    def test_an_address_written_as_a_host_is_checked_too(self):
        for host in ("127.0.0.1", "127.1", "192.168.1.1"):
            with self.assertRaises(website.AskFailed, msg=host):
                website.public_address(host)


class WordsTest(unittest.TestCase):
    def test_hidden_signs_go_away(self):
        self.assertEqual(website.clean_words("a\u202eb\x00\n c", 20), "ab c")

    def test_long_words_are_cut(self):
        self.assertEqual(website.clean_words("abcdef", 4), "abc…")

    def test_charset_in_the_page(self):
        page = '<meta charset="windows-1252"><title>Café</title>'
        answer = website.WebAnswer("", body=page.encode("windows-1252"))
        self.assertIn("Café", website.page_words(answer))

    def test_unknown_charset_is_read_as_utf_8(self):
        answer = website.WebAnswer("", charset="punycode", body="Café".encode())
        self.assertEqual(website.page_words(answer), "Café")


class PictureSizeTest(unittest.TestCase):
    def test_sizes(self):
        jpeg = (b"\xff\xd8\xff\xe0\x00\x04ab\xff\xc0\x00\x11\x08"
                + struct.pack(">HH", 300, 600) + b"\x00" * 20)
        webp = b"RIFF\x00\x00\x00\x00WEBP"
        lossy = webp + b"VP8 " + b"\x00" * 10 + struct.pack("<HH", 600, 300)
        bits = (600 - 1) | ((300 - 1) << 14)
        lossless = webp + b"VP8L\x00\x00\x00\x00/" + struct.pack("<I", bits) + b"\x00" * 9
        extended = (webp + b"VP8X" + b"\x00" * 8 + (599).to_bytes(3, "little")
                    + (299).to_bytes(3, "little"))
        for data in (CAKE, jpeg, lossy, lossless, extended):
            self.assertEqual(website.picture_size(data), (600, 300), data[:16])

    def test_other_files_are_no_picture(self):
        for data in (b"", b"<svg>" + b" " * 40, b"GIF89a" + b"\x00" * 40,
                     b"\xff\xd8" + b"\x00" * 40):
            self.assertIsNone(website.picture_size(data))

    def test_a_huge_picture_is_refused(self):
        self.assertTrue(website.is_good_picture(CAKE))
        self.assertFalse(website.is_good_picture(png(30000, 30000)))


class PreviewTest(unittest.TestCase):
    """The real fetch against a fake website on this machine."""

    def setUp(self):
        Website.asked = []
        Website.pages = {
            "/": html_page(PAGE),
            "/cake.png": (200, {"Content-Type": "image/png"}, CAKE),
        }
        self.http = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Website)
        threading.Thread(target=self.http.serve_forever, daemon=True).start()
        port = self.http.server_address[1]
        self.patch(website.WEB_PORTS, http=port)
        self.addCleanup(self.http.server_close)
        self.addCleanup(self.http.shutdown)
        resolver = mock.patch.object(website, "public_address", self.address_of)
        resolver.start()
        self.addCleanup(resolver.stop)

    def patch(self, values, **changes):
        patcher = mock.patch.dict(values, changes)
        patcher.start()
        self.addCleanup(patcher.stop)

    def address_of(self, host):
        """Every name is this machine, except one that is at home."""
        if host == "home.example":
            raise website.AskFailed()
        return "127.0.0.1"

    def paths(self):
        return [path for path, _ in Website.asked]

    def test_title_words_and_picture(self):
        preview = website.website_preview("http://shop.example/")
        self.assertEqual(preview, {
            "found": True,
            "title": "Bake & sale",
            "description": "Cakes and pies",
            "picture": base64.b64encode(CAKE).decode(),
        })
        self.assertEqual(self.paths(), ["/", "/cake.png"])
        headers = Website.asked[0][1]
        self.assertEqual(headers["Host"], "shop.example")
        self.assertNotIn("Cookie", headers)
        self.assertNotIn("Authorization", headers)

    def test_a_plain_title_is_enough(self):
        Website.pages["/"] = html_page("<title>Hello</title><p>Words")
        preview = website.website_preview("http://shop.example")
        self.assertEqual((preview["title"], preview["picture"]), ("Hello", ""))

    def test_no_title_is_no_preview(self):
        Website.pages["/"] = html_page("<p>Words")
        self.assertEqual(website.website_preview("http://shop.example/"),
                         website.NO_PREVIEW)

    def test_follows_to_the_end(self):
        Website.pages["/go"] = (302, {"Location": "http://other.example/"}, b"")
        preview = website.website_preview("http://shop.example/go")
        self.assertEqual(preview["title"], "Bake & sale")

    def test_a_step_to_a_home_address_is_refused(self):
        Website.pages["/go"] = (302, {"Location": "http://home.example/"}, b"")
        with self.assertRaises(website.AskFailed):
            website.website_preview("http://shop.example/go")
        self.assertEqual(self.paths(), ["/go"])

    def test_a_picture_at_a_home_address_is_left_out(self):
        page = PAGE.replace("/cake.png", "http://home.example/cake.png")
        Website.pages["/"] = html_page(page)
        preview = website.website_preview("http://shop.example/")
        self.assertEqual((preview["title"], preview["picture"]), ("Bake & sale", ""))

    def test_stops_after_some_steps(self):
        Website.pages["/go"] = (302, {"Location": "/go"}, b"")
        self.assertEqual(website.website_preview("http://shop.example/go"),
                         website.NO_PREVIEW)
        self.assertEqual(len(Website.asked), website.MAX_WEB_STEPS)

    def test_other_files_and_missing_pages_have_no_preview(self):
        Website.pages["/file"] = html_page(PAGE, "application/pdf")
        Website.pages["/packed"] = (
            200, {"Content-Type": "text/html", "Content-Encoding": "gzip"}, b"x")
        for path in ("/file", "/packed", "/missing"):
            self.assertEqual(website.website_preview("http://shop.example" + path),
                             website.NO_PREVIEW, path)

    def test_a_broken_website_is_a_failed_ask(self):
        Website.pages["/"] = (503, {}, b"")
        with self.assertRaises(website.AskFailed):
            website.website_preview("http://shop.example/")

    def test_a_big_picture_is_left_out(self):
        big = CAKE + b"\x00" * website.MAX_PICTURE_BYTES
        Website.pages["/cake.png"] = (200, {"Content-Type": "image/png"}, big)
        self.assertEqual(website.website_preview("http://shop.example/")["picture"], "")

    def test_reads_only_the_start_of_an_endless_page(self):
        words = "<title>Long</title>" + "x" * (3 * website.MAX_PAGE_BYTES)
        Website.pages["/"] = html_page(words)
        self.assertEqual(website.website_preview("http://shop.example/")["title"], "Long")

    def test_a_dripping_website_is_cut_off(self):
        started = time.monotonic()
        with mock.patch.object(website, "MAX_SECONDS", 0.5):
            with self.assertRaises(website.AskFailed):
                website.website_preview("http://shop.example/slow")
        self.assertLess(time.monotonic() - started, 3)


if __name__ == "__main__":
    unittest.main()
