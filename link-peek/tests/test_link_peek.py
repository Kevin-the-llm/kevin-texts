"""Tests for server.py. Run from link-peek/: python3 -m unittest discover -s tests
No test asks Google: every "go to" step is a fake."""
import http.server
import json
import os
import sys
import threading
import unittest
from unittest import mock
import urllib.error
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import server  # noqa: E402

SHORT = "https://maps.app.goo.gl/AbCdEfGhIjKlMnOp7?g_st=ac"
PLACE = ("https://www.google.com/maps/place/Sam's+Books+And+Games,+613+S+Main+St,"
         "+Springfield,+IL+62701/data=!4m2!3m1!1s0x1111111111111111:0x2222222222222222")


def fake_steps(answers):
    """A fake "go to" step that gives each answer in turn and keeps the asks."""
    asked = []

    def step(url):
        asked.append(url)
        return answers.pop(0) if answers else None

    return step, asked


class ShortLinkTest(unittest.TestCase):
    def test_short_links_we_may_ask_about(self):
        self.assertTrue(server.is_short_link(SHORT))
        self.assertTrue(server.is_short_link("https://goo.gl/maps/AbC"))

    def test_other_links_are_refused(self):
        for url in ("http://maps.app.goo.gl/AbC",
                    "https://maps.app.goo.gl/",
                    "https://goo.gl/AbC",
                    "https://evil.example/maps.app.goo.gl/AbC",
                    "https://maps.app.goo.gl.evil.example/AbC",
                    "https://x@maps.app.goo.gl/AbC",
                    "https://maps.app.goo.gl:8443/AbC",
                    "https://maps.app.goo.gl:x/AbC",
                    "https://10.0.0.1/maps"):
            self.assertFalse(server.is_short_link(url), url)


class PlaceTest(unittest.TestCase):
    def test_name_and_address(self):
        place = server.place_from(PLACE)
        self.assertEqual(place["name"], "Sam's Books And Games")
        self.assertEqual(place["address"], "613 S Main St, Springfield, IL 62701")
        self.assertIsNone(place["lat"])

    def test_address_with_no_name(self):
        place = server.place_from(
            "https://www.google.com/maps/place/613+S+Main+St,+Springfield,+IL/")
        self.assertEqual(place["name"], "613 S Main St, Springfield, IL")
        self.assertEqual(place["address"], "")

    def test_spot_from_data_and_at(self):
        place = server.place_from(
            "https://www.google.com/maps/place/Park/@39.8,-89.6,17z/data=!3d39.81!4d-89.61")
        self.assertEqual((place["lat"], place["lng"]), (39.81, -89.61))
        place = server.place_from("https://www.google.com/maps/@39.8,-89.6,17z")
        self.assertEqual((place["lat"], place["lng"]), (39.8, -89.6))

    def test_query_form(self):
        place = server.place_from("https://maps.google.com/?q=City+Hall,+Springfield")
        self.assertEqual(place["name"], "City Hall")

    def test_no_place(self):
        self.assertIsNone(server.place_from("https://www.google.com/maps"))


class PeekTest(unittest.TestCase):
    def test_follows_to_the_place(self):
        step, asked = fake_steps([PLACE])
        self.assertEqual(server.peek(SHORT, step)["name"], "Sam's Books And Games")
        self.assertEqual(asked, [SHORT])

    def test_stops_when_it_leaves_google(self):
        step, asked = fake_steps(["https://evil.example/x", PLACE])
        self.assertEqual(server.peek(SHORT, step), {"found": False})
        self.assertEqual(len(asked), 1)

    def test_stops_after_three_steps(self):
        hops = ["https://maps.app.goo.gl/b", "https://maps.app.goo.gl/c",
                "https://maps.app.goo.gl/d", PLACE]
        step, asked = fake_steps(hops)
        self.assertEqual(server.peek(SHORT, step), {"found": False})
        self.assertEqual(len(asked), 3)

    def test_never_asks_for_other_links(self):
        step, asked = fake_steps([PLACE])
        self.assertEqual(server.peek("https://evil.example/", step), {"found": False})
        self.assertEqual(asked, [])

    def test_name_starting_with_a_number(self):
        place = server.place_from(
            "https://www.google.com/maps/place/7-Eleven,+123+Main+St,+Springfield/")
        self.assertEqual(place["name"], "7-Eleven")
        self.assertEqual(place["address"], "123 Main St, Springfield")

    def test_failed_ask_is_not_kept(self):
        server._answers.clear()

        def broken(url):
            raise server.AskFailed()

        self.assertEqual(server.answer_for(SHORT, broken), {"found": False})
        step, asked = fake_steps([PLACE])
        self.assertTrue(server.answer_for(SHORT, step)["found"])
        self.assertEqual(asked, [SHORT])

    def test_answer_is_kept(self):
        server._answers.clear()
        step, asked = fake_steps([PLACE, PLACE])
        server.answer_for(SHORT, step, now=1000)
        server.answer_for(SHORT, step, now=2000)
        self.assertEqual(len(asked), 1)
        self.assertNotIn(SHORT, server._answers)


class Google(http.server.BaseHTTPRequestHandler):
    """A fake Google: HEAD /go answers 302 to PLACE, /down a 503, /page a 200."""

    seen = []

    def log_message(self, *a):
        pass

    def do_HEAD(self):
        Google.seen.append(self.command)
        if self.path == "/go":
            self.send_response(302)
            self.send_header("Location", PLACE)
        elif self.path == "/down":
            self.send_response(503)
        else:
            self.send_response(200)
        self.end_headers()


class NextStepTest(unittest.TestCase):
    """The real step against a fake server: HEAD only, the redirect is read
    and not followed."""

    def setUp(self):
        Google.seen = []
        self.http = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Google)
        self.base = "http://127.0.0.1:%d" % self.http.server_address[1]
        threading.Thread(target=self.http.serve_forever, daemon=True).start()

    def tearDown(self):
        self.http.shutdown()
        self.http.server_close()

    def test_reads_the_redirect_and_does_not_follow_it(self):
        self.assertEqual(server.next_step(self.base + "/go"), PLACE)
        self.assertEqual(Google.seen, ["HEAD"])

    def test_a_page_is_no_place(self):
        self.assertIsNone(server.next_step(self.base + "/page"))

    def test_a_server_error_is_a_failed_ask(self):
        with self.assertRaises(server.AskFailed):
            server.next_step(self.base + "/down")

    def test_no_server_is_a_failed_ask(self):
        self.tearDown()
        with self.assertRaises(server.AskFailed):
            server.next_step(self.base + "/go")
        self.setUp()


class ApiTest(unittest.TestCase):
    def setUp(self):
        server.CHAT_URL = "http://chat.invalid"
        server._logins.clear()
        server._counts.clear()
        server._answers.clear()
        server._previews.clear()
        server._ask_chat = lambda t: "mom@example.com" if t == "good" else None
        self.real_step = server.next_step
        server.next_step = lambda url: PLACE
        self.http = server.http.server.ThreadingHTTPServer(("127.0.0.1", 0), server.Api)
        self.base = "http://127.0.0.1:%d" % self.http.server_address[1]
        threading.Thread(target=self.http.serve_forever, daemon=True).start()

    def tearDown(self):
        server.next_step = self.real_step
        self.http.shutdown()
        self.http.server_close()

    def call(self, body, token="good"):
        headers = {"Authorization": "Bearer " + token} if token else {}
        req = urllib.request.Request(self.base + "/api/link/peek", method="POST",
                                     data=json.dumps(body).encode(), headers=headers)
        try:
            # test: calls the local test server.
            # nosemgrep: python.lang.security.audit.dynamic-urllib-use-detected.dynamic-urllib-use-detected
            with urllib.request.urlopen(req) as r:
                return r.status, json.load(r)
        except urllib.error.HTTPError as e:
            return e.code, json.load(e)

    def test_needs_a_login(self):
        self.assertEqual(self.call({"url": SHORT}, token="")[0], 401)
        self.assertEqual(self.call({"url": SHORT}, token="bad")[0], 401)

    def test_deep_json_is_refused(self):
        headers = {"Authorization": "Bearer good"}
        req = urllib.request.Request(self.base + "/api/link/peek", method="POST",
                                     data=b"[" * 4000, headers=headers)
        with self.assertRaises(urllib.error.HTTPError) as answer:
            # test: calls the local test server.
            # nosemgrep: python.lang.security.audit.dynamic-urllib-use-detected.dynamic-urllib-use-detected
            urllib.request.urlopen(req)
        self.assertEqual(answer.exception.code, 400)

    def test_refuses_other_links(self):
        for url in ("ftp://example.com/", "https://example.com:8443/", "words"):
            self.assertEqual(self.call({"url": url})[0], 400, url)

    def test_gives_a_website_preview_once(self):
        asked = []

        def fake_preview(url):
            asked.append(url)
            return {"found": True, "title": "Bake sale", "description": "", "picture": ""}

        with mock.patch.object(server.website, "website_preview", fake_preview):
            for _ in range(2):
                code, body = self.call({"url": "https://shop.example/"})
                self.assertEqual((code, body["title"]), (200, "Bake sale"))
        self.assertEqual(asked, ["https://shop.example/"])

    def test_a_failed_website_is_not_kept(self):
        with mock.patch.object(server.website, "website_preview",
                               side_effect=server.AskFailed):
            code, body = self.call({"url": "https://shop.example/"})
        self.assertEqual((code, body), (200, {"found": False}))
        self.assertEqual(server._previews, {})

    def test_websites_do_not_use_up_the_places(self):
        with mock.patch.object(server, "MAX_PER_DAY", 1):
            self.assertFalse(server.over_limit("mom@example.com", "website"))
            self.assertTrue(server.over_limit("mom@example.com", "website"))
            self.assertFalse(server.over_limit("mom@example.com", "place"))

    def test_old_previews_make_room(self):
        preview = {"found": True, "picture": "x" * 1000}
        with mock.patch.object(server, "MAX_KEPT_PREVIEW_BYTES", 7000):
            with mock.patch.object(server.website, "website_preview",
                                   return_value=preview):
                for number in range(5):
                    server.preview_for("https://shop.example/%d" % number)
        self.assertEqual(len(server._previews), 2)

    def test_gives_the_place(self):
        code, body = self.call({"url": SHORT})
        self.assertEqual(code, 200)
        self.assertEqual(body["name"], "Sam's Books And Games")

    def test_daily_limit(self):
        server.MAX_PER_DAY, old = 2, server.MAX_PER_DAY
        server._answers[server.hashlib.sha256(SHORT.encode()).hexdigest()] = (
            {"found": False}, server.time.time())
        try:
            codes = [self.call({"url": SHORT})[0] for _ in range(3)]
        finally:
            server.MAX_PER_DAY = old
        self.assertEqual(codes, [200, 200, 429])


if __name__ == "__main__":
    unittest.main()
