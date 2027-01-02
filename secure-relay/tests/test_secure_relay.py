"""The secure chat relay: who may call it, and how sealed messages move.

The relay runs for real on a free port with a throwaway database. Kevin's
login check is stood in by a table of fake tokens, so no network is needed."""
import base64
import http.client
import json
import os
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

SERVICE_DIRECTORY = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, SERVICE_DIRECTORY)
TEMP_DIRECTORY = tempfile.mkdtemp()
os.environ["RELAY_DB"] = os.path.join(TEMP_DIRECTORY, "relay-test.db")

import http.server  # noqa: E402

import agents  # noqa: E402
import login  # noqa: E402
import mailbox  # noqa: E402
import relay  # noqa: E402
import sealed_files  # noqa: E402

ALEX = "alex@home.example"
SAM = "sam@home.example"
ROBIN = "robin@home.example"

FAKE_LOGINS = {
    "token-alex": (ALEX, "Alex"),
    "token-sam": (SAM, "Sam"),
    "token-robin": (ROBIN, "Robin"),
}


def fake_who_is(token):
    """Kevin's login check, from the table above."""
    return FAKE_LOGINS.get(token)


def sealed(text):
    """Stand-in sealed bytes, as the base64 the phone sends."""
    return base64.b64encode(text.encode()).decode()


class RelayTest(unittest.TestCase):
    """Starts a fresh relay and database for each test."""

    def setUp(self):
        if os.path.exists(mailbox.DB_PATH):
            os.remove(mailbox.DB_PATH)
        mailbox.init()
        login.who_is = fake_who_is
        login.OLD_ACCOUNT_DOMAINS = frozenset({"home.example"})
        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), relay.RelayHandler)
        self.server.daemon_threads = True
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.tokens = {}
        for kevin_token in FAKE_LOGINS:
            status, answer = self.call("POST", "/api/devices", kevin_token, {})
            self.assertEqual(status, 200)
            self.tokens[kevin_token] = answer["token"]

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()

    def call(self, method, path, token=None, body=None):
        """(status, JSON answer) for one request to the relay."""
        connection = http.client.HTTPConnection("127.0.0.1", self.server.server_address[1], timeout=10)
        headers = {}
        raw = None
        if token:
            relay_token = getattr(self, "tokens", {}).get(token, token)
            headers["Authorization"] = "Bearer " + relay_token
        if body is not None:
            raw = json.dumps(body).encode()
            headers["Content-Type"] = "application/json"
        connection.request(method, path, body=raw, headers=headers)
        response = connection.getresponse()
        answer = json.loads(response.read() or b"{}")
        connection.close()
        return response.status, answer

    def send_text(self, token, group, recipients, text, ephemeral=False):
        """Send one stand-in chat message."""
        body = {"kind": "message", "group": group, "to": recipients,
                "body": sealed(text), "ephemeral": ephemeral}
        return self.call("POST", "/api/messages", token, body)

    def inbox(self, token, after=0):
        """The decoded texts waiting for this token's account."""
        status, answer = self.call("GET", "/api/messages?after=%d" % after, token)
        self.assertEqual(status, 200)
        texts = []
        for message in answer["messages"]:
            texts.append(base64.b64decode(message["body"]).decode())
        return texts, answer["messages"]


class Doors(RelayTest):
    def test_health_needs_no_login(self):
        status, _ = self.call("GET", "/healthz")
        self.assertEqual(status, 200)

    def test_every_other_door_needs_a_relay_token(self):
        for method, path in (("GET", "/api/me"), ("GET", "/api/messages"), ("POST", "/api/messages")):
            status, _ = self.call(method, path, "not-a-login", {})
            self.assertEqual(status, 401, path)
            status, _ = self.call(method, path, None, {})
            self.assertEqual(status, 401, path)

    def test_a_kevin_login_alone_does_not_open_the_doors(self):
        self.tokens.clear()
        status, _ = self.call("GET", "/api/me", "token-alex")
        self.assertEqual(status, 401)

    def test_signing_in_needs_a_kevin_login(self):
        status, _ = self.call("POST", "/api/devices", "not-a-login", {})
        self.assertEqual(status, 401)

    def test_a_new_phone_replaces_the_old_one(self):
        self.call("POST", "/api/key-packages", "token-sam", {"packages": [sealed("old")]})
        old_token = self.tokens["token-sam"]
        self.tokens.pop("token-sam")
        status, answer = self.call("POST", "/api/devices", "token-sam", {})
        self.assertEqual(status, 200)
        self.tokens["token-sam"] = answer["token"]
        _, me = self.call("GET", "/api/me", "token-sam")
        self.assertEqual(me["key_packages"], 0)
        self.tokens["old"] = old_token
        status, _ = self.call("GET", "/api/me", "old")
        self.assertEqual(status, 401)

    def test_signed_out_phone_is_refused(self):
        status, _ = self.call("POST", "/api/devices/sign-out", "token-alex", {})
        self.assertEqual(status, 200)
        status, _ = self.call("GET", "/api/me", "token-alex")
        self.assertEqual(status, 401)

    def _age_every_token(self, seconds):
        """Make every relay token look `seconds` older than it is."""
        with mailbox.connect() as connection:
            connection.execute("UPDATE devices SET added_at = added_at - ?", (seconds,))

    def test_a_token_ends_after_its_lifetime_even_when_used(self):
        self._age_every_token(mailbox.DEVICE_LIFETIME_SECONDS - 60)
        status, _ = self.call("GET", "/api/me", "token-alex")
        self.assertEqual(status, 200)
        self._age_every_token(120)
        status, _ = self.call("GET", "/api/me", "token-alex")
        self.assertEqual(status, 401)

    def test_me_says_when_the_token_ends(self):
        _, answer = self.call("GET", "/api/me", "token-alex")
        lifetime_left = answer["expires_at"] - time.time()
        self.assertGreater(lifetime_left, mailbox.DEVICE_LIFETIME_SECONDS - 60)
        self.assertLessEqual(lifetime_left, mailbox.DEVICE_LIFETIME_SECONDS)

    def test_clean_up_deletes_ended_tokens(self):
        self._age_every_token(mailbox.DEVICE_LIFETIME_SECONDS + 60)
        mailbox.drop_old()
        with mailbox.connect() as connection:
            left = connection.execute("SELECT COUNT(*) FROM devices").fetchone()[0]
        self.assertEqual(left, 0)

    def test_a_parent_can_cut_an_account_off(self):
        dropped = mailbox.drop_account_devices(ALEX)
        self.assertEqual(dropped, 1)
        status, _ = self.call("GET", "/api/me", "token-alex")
        self.assertEqual(status, 401)
        status, _ = self.call("GET", "/api/me", "token-sam")
        self.assertEqual(status, 200)

    def test_only_the_tokens_hash_is_stored(self):
        with mailbox.connect() as connection:
            stored = [row["token_hash"] for row in connection.execute("SELECT token_hash FROM devices")]
        for token in self.tokens.values():
            self.assertNotIn(token, stored)

    def test_me_names_the_caller(self):
        status, answer = self.call("GET", "/api/me", "token-alex")
        self.assertEqual(status, 200)
        self.assertEqual(answer["account"], ALEX)
        self.assertEqual(answer["name"], "Alex")

    def test_people_leaves_out_the_one_asking(self):
        _, answer = self.call("GET", "/api/people?term=", "token-alex")
        accounts = [person["account"] for person in answer["people"]]
        self.assertNotIn(ALEX, accounts)
        self.assertIn(SAM, accounts)

    def test_people_matches_names(self):
        _, answer = self.call("GET", "/api/people?term=SA", "token-alex")
        self.assertEqual(answer["people"], [{"account": SAM, "name": "Sam"}])


    def test_people_reads_a_percent_sign_as_itself(self):
        _, answer = self.call("GET", "/api/people?term=%25", "token-alex")
        self.assertEqual(answer["people"], [])
        _, answer = self.call("GET", "/api/people?term=_", "token-alex")
        self.assertEqual(answer["people"], [])


class KeyPackages(RelayTest):
    def test_a_key_package_is_given_out_once(self):
        self.call("POST", "/api/key-packages", "token-sam", {"packages": [sealed("kp1")]})
        status, answer = self.call("POST", "/api/key-packages/claim", "token-alex", {"account": SAM})
        self.assertEqual(status, 200)
        self.assertEqual(base64.b64decode(answer["package"]), b"kp1")
        status, _ = self.call("POST", "/api/key-packages/claim", "token-alex", {"account": SAM})
        self.assertEqual(status, 404)

    def claim_from_sam(self, token):
        """One claim of Sam's key packages; gives the status."""
        status, _ = self.call("POST", "/api/key-packages/claim", token, {"account": SAM})
        return status

    def test_one_person_cannot_use_up_anothers_key_packages(self):
        packages = []
        for number in range(mailbox.MAX_CLAIMS_OF_ONE_PERSON_IN_WINDOW + 2):
            packages.append(sealed("kp%d" % number))
        self.call("POST", "/api/key-packages", "token-sam", {"packages": packages})
        for _ in range(mailbox.MAX_CLAIMS_OF_ONE_PERSON_IN_WINDOW):
            self.assertEqual(self.claim_from_sam("token-alex"), 200)
        self.assertEqual(self.claim_from_sam("token-alex"), 429)
        self.assertEqual(self.claim_from_sam("token-robin"), 200)

    def test_claims_are_allowed_again_after_an_hour(self):
        self.call("POST", "/api/key-packages", "token-sam", {"packages": [sealed("kp")]})
        long_ago = time.time() - mailbox.CLAIM_WINDOW_SECONDS - 1
        with mailbox.connect() as connection:
            for _ in range(mailbox.MAX_CLAIMS_OF_ONE_PERSON_IN_WINDOW):
                connection.execute(
                    "INSERT INTO claims (claimer, account, claimed_at) VALUES (?, ?, ?)",
                    (ALEX, SAM, long_ago),
                )
        self.assertEqual(self.claim_from_sam("token-alex"), 200)
        mailbox.drop_old()
        with mailbox.connect() as connection:
            kept = connection.execute("SELECT count(*) AS claims FROM claims").fetchone()["claims"]
        self.assertEqual(kept, 1)

    def test_all_claims_in_an_hour_are_capped_too(self):
        self.call("POST", "/api/key-packages", "token-sam", {"packages": [sealed("kp")]})
        with mailbox.connect() as connection:
            for number in range(mailbox.MAX_CLAIMS_IN_WINDOW):
                connection.execute(
                    "INSERT INTO claims (claimer, account, claimed_at) VALUES (?, ?, ?)",
                    (ALEX, "person%d@example.com" % number, time.time()),
                )
        self.assertEqual(self.claim_from_sam("token-alex"), 429)

    def test_me_counts_what_is_left(self):
        self.call("POST", "/api/key-packages", "token-sam", {"packages": [sealed("a"), sealed("b")]})
        _, answer = self.call("GET", "/api/me", "token-sam")
        self.assertEqual(answer["key_packages"], 2)

    def test_not_base64_is_refused(self):
        status, _ = self.call("POST", "/api/key-packages", "token-sam", {"packages": ["%%%"]})
        self.assertEqual(status, 400)


class Messages(RelayTest):
    def test_a_message_reaches_only_its_recipients(self):
        status, _ = self.send_text("token-alex", "g1", [SAM], "hi sam")
        self.assertEqual(status, 200)
        self.assertEqual(self.inbox("token-sam")[0], ["hi sam"])
        self.assertEqual(self.inbox("token-robin")[0], [])
        self.assertEqual(self.inbox("token-alex")[0], [])

    def test_unknown_recipients_are_refused(self):
        status, _ = self.send_text("token-alex", "g1", ["stranger"], "hi")
        self.assertEqual(status, 400)

    def test_done_forgets_delivered_messages(self):
        self.send_text("token-alex", "g1", [SAM], "one")
        self.send_text("token-alex", "g1", [SAM], "two")
        _, messages = self.inbox("token-sam")
        status, _ = self.call("POST", "/api/messages/done", "token-sam", {"up_to": messages[0]["id"]})
        self.assertEqual(status, 200)
        self.assertEqual(self.inbox("token-sam")[0], ["two"])

    def test_after_skips_what_the_phone_has(self):
        self.send_text("token-alex", "g1", [SAM], "one")
        self.send_text("token-alex", "g1", [SAM], "two")
        _, messages = self.inbox("token-sam")
        self.assertEqual(self.inbox("token-sam", after=messages[0]["id"])[0], ["two"])

    def test_an_old_typing_note_is_not_delivered(self):
        self.send_text("token-alex", "g1", [SAM], "typing", ephemeral=True)
        real_time = time.time
        try:
            time.time = lambda: real_time() + mailbox.EPHEMERAL_SECONDS + 1
            self.assertEqual(self.inbox("token-sam")[0], [])
        finally:
            time.time = real_time

    def test_many_old_typing_notes_do_not_hide_a_real_message(self):
        real_time = time.time
        try:
            time.time = lambda: real_time() - mailbox.EPHEMERAL_SECONDS - 1
            for _ in range(250):
                self.send_text("token-alex", "g1", [SAM], "typing", ephemeral=True)
        finally:
            time.time = real_time
        self.send_text("token-alex", "g1", [SAM], "real message")
        self.assertEqual(self.inbox("token-sam")[0], ["real message"])

    def test_clean_up_deletes_old_typing_notes(self):
        real_time = time.time
        try:
            time.time = lambda: real_time() - mailbox.EPHEMERAL_SECONDS - 1
            self.send_text("token-alex", "g1", [SAM], "typing", ephemeral=True)
        finally:
            time.time = real_time
        mailbox.drop_old()
        with mailbox.connect() as connection:
            left = connection.execute("SELECT count(*) AS left FROM inbox").fetchone()["left"]
        self.assertEqual(left, 0)

    def test_a_waiting_phone_wakes_when_a_message_lands(self):
        results = {}

        def wait_for_mail():
            results["answer"] = self.call("GET", "/api/messages?after=0&wait=10", "token-sam")

        waiter = threading.Thread(target=wait_for_mail)
        started = time.monotonic()
        waiter.start()
        time.sleep(0.3)
        self.send_text("token-alex", "g1", [SAM], "wake up")
        waiter.join(timeout=10)
        self.assertLess(time.monotonic() - started, 5)
        status, answer = results["answer"]
        self.assertEqual(status, 200)
        self.assertEqual(len(answer["messages"]), 1)


class WaitingLimit(RelayTest):
    def test_an_account_with_too_much_waiting_must_wait(self):
        real_limit = relay.MAX_WAITING_BYTES
        self.addCleanup(setattr, relay, "MAX_WAITING_BYTES", real_limit)
        relay.MAX_WAITING_BYTES = 10
        status, _ = self.send_text("token-alex", "g1", [SAM], "more than ten bytes")
        self.assertEqual(status, 200)
        status, _ = self.send_text("token-alex", "g1", [SAM], "one more")
        self.assertEqual(status, 429)
        # Sam's own sends are not held back by what Alex left waiting.
        status, _ = self.send_text("token-sam", "g1", [ALEX], "hi")
        self.assertEqual(status, 200)


class FetchLimit(RelayTest):
    def test_a_full_inbox_comes_in_parts(self):
        real_limit = mailbox.MAX_FETCH_BYTES
        self.addCleanup(setattr, mailbox, "MAX_FETCH_BYTES", real_limit)
        mailbox.MAX_FETCH_BYTES = 10
        for text in ("six by", "six in", "six on"):
            self.send_text("token-alex", "g1", [SAM], text)
        first_part = self.inbox("token-sam")[1]
        self.assertEqual(len(first_part), 1)
        after_id = first_part[0]["id"]
        _, answer = self.call("GET", "/api/messages?after=%d" % after_id, "token-sam")
        self.assertEqual(len(answer["messages"]), 1)

    def test_one_message_over_the_limit_still_comes(self):
        real_limit = mailbox.MAX_FETCH_BYTES
        self.addCleanup(setattr, mailbox, "MAX_FETCH_BYTES", real_limit)
        mailbox.MAX_FETCH_BYTES = 3
        self.send_text("token-alex", "g1", [SAM], "longer than three")
        self.assertEqual(len(self.inbox("token-sam")[1]), 1)


class Commits(RelayTest):
    def commit(self, token, epoch, recipients, welcome_to=None):
        """Send a stand-in chat change at `epoch`."""
        body = {"kind": "commit", "group": "g1", "epoch": epoch,
                "body": sealed("commit"), "to": recipients}
        if welcome_to:
            body["welcome"] = sealed("welcome")
            body["welcome_to"] = welcome_to
        return self.call("POST", "/api/messages", token, body)

    def test_a_new_chat_welcomes_its_members(self):
        status, answer = self.commit("token-alex", 0, [], welcome_to=[SAM, ROBIN])
        self.assertEqual(status, 200)
        self.assertEqual(answer["epoch"], 1)
        self.assertEqual(self.inbox("token-sam")[1][0]["kind"], "welcome")
        self.assertEqual(self.inbox("token-robin")[1][0]["kind"], "welcome")

    def test_two_changes_at_the_same_epoch_cannot_both_land(self):
        self.commit("token-alex", 0, [], welcome_to=[SAM])
        status, _ = self.commit("token-alex", 1, [SAM])
        self.assertEqual(status, 200)
        status, _ = self.commit("token-sam", 1, [ALEX])
        self.assertEqual(status, 409)
        status, _ = self.commit("token-sam", 2, [ALEX])
        self.assertEqual(status, 200)

    def test_someone_outside_the_chat_cannot_change_it(self):
        self.commit("token-alex", 0, [], welcome_to=[SAM])
        status, _ = self.commit("token-robin", 1, [ALEX, SAM])
        self.assertEqual(status, 403)
        self.assertEqual(self.inbox("token-alex")[0], [])
        status, _ = self.commit("token-sam", 1, [ALEX])
        self.assertEqual(status, 200)

    def test_a_welcomed_person_may_change_the_chat(self):
        self.commit("token-alex", 0, [], welcome_to=[SAM])
        self.commit("token-sam", 1, [ALEX], welcome_to=[ROBIN])
        status, _ = self.commit("token-robin", 2, [ALEX, SAM])
        self.assertEqual(status, 200)

    def test_a_chat_from_before_learns_its_members_at_the_next_change(self):
        with mailbox.connect() as connection:
            connection.execute("INSERT INTO groups (group_id, epoch) VALUES ('g1', 4)")
        status, _ = self.commit("token-alex", 4, [SAM])
        self.assertEqual(status, 200)
        status, _ = self.commit("token-robin", 5, [ALEX, SAM])
        self.assertEqual(status, 403)

    def test_a_stale_change_is_told_the_chats_epoch(self):
        self.commit("token-alex", 0, [], welcome_to=[SAM])
        self.commit("token-alex", 1, [SAM])
        status, answer = self.commit("token-sam", 1, [ALEX])
        self.assertEqual((status, answer["epoch"]), (409, 2))

    def test_a_change_must_go_to_every_member(self):
        self.commit("token-alex", 0, [], welcome_to=[SAM, ROBIN])
        status, _ = self.commit("token-sam", 1, [ALEX])
        self.assertEqual(status, 400)
        status, _ = self.commit("token-sam", 1, [])
        self.assertEqual(status, 400)
        # The refused changes did not move the chat on.
        status, _ = self.commit("token-sam", 1, [ALEX, ROBIN])
        self.assertEqual(status, 200)

    def test_someone_removed_is_out_of_the_chat(self):
        self.commit("token-alex", 0, [], welcome_to=[SAM, ROBIN])
        body = {"kind": "commit", "group": "g1", "epoch": 1, "body": sealed("commit"),
                "to": [SAM, ROBIN], "removed": [ROBIN]}
        status, _ = self.call("POST", "/api/messages", "token-alex", body)
        self.assertEqual(status, 200)
        status, _ = self.commit("token-robin", 2, [ALEX, SAM])
        self.assertEqual(status, 403)
        status, _ = self.send_text("token-robin", "g1", [ALEX], "still here?")
        self.assertEqual(status, 403)
        status, _ = self.commit("token-sam", 2, [ALEX])
        self.assertEqual(status, 200)

    def test_only_members_send_into_a_chat_and_only_to_members(self):
        self.commit("token-alex", 0, [], welcome_to=[SAM])
        status, _ = self.send_text("token-robin", "g1", [SAM], "junk")
        self.assertEqual(status, 403)
        status, _ = self.send_text("token-alex", "g1", [SAM, ROBIN], "to an outsider")
        self.assertEqual(status, 403)
        status, _ = self.send_text("token-alex", "g1", [SAM], "hello")
        self.assertEqual(status, 200)
        self.assertEqual(self.inbox("token-robin")[0], [])

    def test_a_refused_change_queues_nothing(self):
        self.commit("token-alex", 0, [], welcome_to=[SAM])
        self.commit("token-alex", 1, [SAM])
        before = len(self.inbox("token-alex")[0])
        self.commit("token-sam", 1, [ALEX])
        self.assertEqual(len(self.inbox("token-alex")[0]), before)



class AccountsAreWholeEmails(RelayTest):
    def sign_in(self, kevin_token, email, name):
        """Sign one more fake person in. Gives the account the relay answers with."""
        FAKE_LOGINS[kevin_token] = (email, name)
        self.addCleanup(FAKE_LOGINS.pop, kevin_token, None)
        status, answer = self.call("POST", "/api/devices", kevin_token, {})
        self.assertEqual(status, 200)
        return answer["account"]

    def add_person_from_before(self, account, name):
        """A person row as a relay before 0.2.0 wrote it: no email."""
        with mailbox.connect() as connection:
            connection.execute(
                "INSERT INTO people (account, name, seen_at) VALUES (?, ?, 0)", (account, name)
            )

    def test_the_same_name_at_two_domains_is_two_accounts(self):
        other = self.sign_in("token-other-alex", "alex@elsewhere.example", "Other Alex")
        self.assertEqual(other, "alex@elsewhere.example")
        status, answer = self.call("GET", "/api/me", "token-alex")
        self.assertEqual(answer["account"], ALEX)

    def test_someone_from_before_keeps_their_short_account(self):
        self.add_person_from_before("pat", "Pat")
        self.assertEqual(self.sign_in("token-pat", "pat@home.example", "Pat"), "pat")
        self.assertEqual(self.sign_in("token-pat", "pat@home.example", "Pat"), "pat")

    def test_a_short_account_never_goes_to_another_domain(self):
        self.add_person_from_before("pat", "Pat")
        other = self.sign_in("token-other-pat", "pat@elsewhere.example", "Other Pat")
        self.assertEqual(other, "pat@elsewhere.example")
        self.assertEqual(self.sign_in("token-pat", "pat@home.example", "Pat"), "pat")

    def test_with_no_home_domain_no_short_account_is_handed_out(self):
        self.addCleanup(setattr, login, "OLD_ACCOUNT_DOMAINS", login.OLD_ACCOUNT_DOMAINS)
        login.OLD_ACCOUNT_DOMAINS = frozenset()
        self.add_person_from_before("pat", "Pat")
        self.assertEqual(self.sign_in("token-pat", "pat@home.example", "Pat"), "pat@home.example")

    def test_a_short_account_goes_to_one_email_only(self):
        self.add_person_from_before("pat", "Pat")
        self.sign_in("token-pat", "pat@home.example", "Pat")
        other = self.sign_in("token-other-pat", "pat@elsewhere.example", "Other Pat")
        self.assertEqual(other, "pat@elsewhere.example")

    def test_an_old_database_gets_the_email_column(self):
        with mailbox.connect() as connection:
            connection.execute("DROP INDEX people_by_email")
            connection.execute("ALTER TABLE people DROP COLUMN email")
        mailbox.init()
        self.assertEqual(self.sign_in("token-pat", "pat@home.example", "Pat"), "pat@home.example")


class Builder(RelayTest):
    """The server's builder signs in with a secret, and Alex may chat with it."""

    SECRET = "a-long-builder-secret-for-the-tests"

    def setUp(self):
        super().setUp()
        self.change_setting("secret", self.SECRET)
        self.change_setting("people", frozenset({ALEX}))
        self.change_setting("last_status", ("off", 0.0))

    def change_setting(self, name, value, agent=agents.BUILDER):
        """Set one of an agent's settings for this test only."""
        self.addCleanup(setattr, agent, name, getattr(agent, name))
        setattr(agent, name, value)

    def sign_in_builder(self):
        """Sign the builder in, with one key package. Gives its relay token."""
        status, answer = self.call("POST", "/api/devices", self.SECRET, {})
        self.assertEqual(status, 200)
        self.assertEqual(answer["account"], agents.BUILDER.account)
        self.tokens[self.SECRET] = answer["token"]
        self.call("POST", "/api/key-packages", self.SECRET, {"packages": [sealed("builder-key")]})

    def claim(self, token, account):
        """The status of taking one of `account`'s key packages."""
        status, _ = self.call("POST", "/api/key-packages/claim", token, {"account": account})
        return status

    def builder_shown_to(self, token):
        """The builder in this person's answer from /api/me."""
        _, answer = self.call("GET", "/api/me", token)
        return answer["builder"]

    def test_its_own_people_see_it_once_it_is_signed_in(self):
        self.assertIsNone(self.builder_shown_to("token-alex"))
        self.sign_in_builder()
        self.assertEqual(self.builder_shown_to("token-alex"),
                         {"account": agents.BUILDER.account, "name": "Builder", "status": "off"})

    def say_status(self, token, status):
        """The relay's answer to a status."""
        answer_status, _ = self.call("POST", "/api/builder/status", token, {"status": status})
        return answer_status

    def test_its_status_reaches_its_people(self):
        self.sign_in_builder()
        for status in ("gpu", "cpu", "off"):
            self.assertEqual(self.say_status(self.SECRET, status), 200)
            self.assertEqual(self.builder_shown_to("token-alex")["status"], status)

    def test_a_silent_builder_is_off(self):
        self.sign_in_builder()
        self.say_status(self.SECRET, "gpu")
        with mock.patch.object(agents, "STATUS_SECONDS", -1):
            self.assertEqual(self.builder_shown_to("token-alex")["status"], "off")

    def test_only_the_builder_sets_a_known_status(self):
        self.sign_in_builder()
        self.assertEqual(self.say_status("token-alex", "gpu"), 403)
        self.assertEqual(self.say_status(self.SECRET, "purple"), 400)

    def test_nobody_else_sees_it(self):
        self.sign_in_builder()
        self.assertIsNone(self.builder_shown_to("token-sam"))
        _, answer = self.call("GET", "/api/people?term=builder", "token-sam")
        self.assertEqual(answer["people"], [])

    def test_only_its_own_people_start_a_chat_with_it(self):
        self.sign_in_builder()
        self.assertEqual(self.claim("token-sam", agents.BUILDER.account), 403)
        self.assertEqual(self.claim("token-alex", agents.BUILDER.account), 200)

    def test_someone_with_a_short_account_is_known_by_email(self):
        with mailbox.connect() as connection:
            connection.execute("INSERT INTO people (account, name, seen_at) VALUES ('pat', 'Pat', 0)")
        self.change_setting("people", frozenset({"pat@home.example"}))
        FAKE_LOGINS["token-pat"] = ("pat@home.example", "Pat")
        self.addCleanup(FAKE_LOGINS.pop, "token-pat")
        _, answer = self.call("POST", "/api/devices", "token-pat", {})
        self.tokens["token-pat"] = answer["token"]
        self.sign_in_builder()
        self.assertEqual(answer["account"], "pat")
        self.assertEqual(self.claim("token-pat", agents.BUILDER.account), 200)

    def test_it_never_starts_a_chat(self):
        self.sign_in_builder()
        self.call("POST", "/api/key-packages", "token-alex", {"packages": [sealed("alex-key")]})
        self.assertEqual(self.claim(self.SECRET, ALEX), 403)

    def test_a_wrong_secret_does_not_sign_in(self):
        status, _ = self.call("POST", "/api/devices", self.SECRET + "x", {})
        self.assertEqual(status, 401)

    def test_without_a_secret_there_is_no_builder(self):
        self.sign_in_builder()
        self.change_setting("secret", "")
        self.assertIsNone(self.builder_shown_to("token-alex"))
        self.assertEqual(self.claim("token-alex", agents.BUILDER.account), 403)
        self.assertFalse(agents.BUILDER.is_secret(""))

    def test_a_short_secret_stops_the_relay(self):
        self.change_setting("secret", "too-short")
        with self.assertRaises(SystemExit):
            agents.check_settings()

    def test_the_people_setting_ignores_case_and_spaces(self):
        self.assertEqual(agents.emails_from(" Alex@Home.Example, sam@home.example ,"), {ALEX, SAM})
        self.assertEqual(agents.emails_from(""), frozenset())


class TwoAgents(Builder):
    """A server with the builder and the security agent. The builder's own tests hold here too."""

    SECURITY_SECRET = "a-long-security-secret-for-the-tests"

    def setUp(self):
        super().setUp()
        self.change_setting("secret", self.SECURITY_SECRET, agents.SECURITY)
        self.change_setting("people", frozenset({ALEX, SAM}), agents.SECURITY)
        self.change_setting("last_status", ("off", 0.0), agents.SECURITY)

    def sign_in_security(self):
        """Sign the security agent in, with one key package."""
        _, answer = self.call("POST", "/api/devices", self.SECURITY_SECRET, {})
        self.assertEqual(answer["account"], agents.SECURITY.account)
        self.tokens[self.SECURITY_SECRET] = answer["token"]
        self.call("POST", "/api/key-packages", self.SECURITY_SECRET, {"packages": [sealed("security-key")]})

    def accounts_shown_to(self, token):
        """The accounts of the agents in this person's answer from /api/me."""
        _, answer = self.call("GET", "/api/me", token)
        accounts = []
        for agent in answer["agents"]:
            accounts.append(agent["account"])
        return accounts

    def test_each_agent_has_its_own_people(self):
        self.sign_in_builder()
        self.sign_in_security()
        self.assertEqual(self.accounts_shown_to("token-alex"), ["builder:agent", "security:agent"])
        self.assertEqual(self.accounts_shown_to("token-sam"), ["security:agent"])
        self.assertIsNone(self.builder_shown_to("token-sam"))
        self.assertEqual(self.claim("token-sam", "builder:agent"), 403)
        self.assertEqual(self.claim("token-sam", "security:agent"), 200)

    def test_each_agent_has_its_own_status(self):
        self.sign_in_builder()
        self.sign_in_security()
        self.say_status(self.SECURITY_SECRET, "cpu")
        _, answer = self.call("GET", "/api/me", "token-alex")
        self.assertEqual(answer["builder"]["status"], "off")
        self.assertEqual(answer["agents"][1], {"account": "security:agent", "name": "Security", "status": "cpu"})

    def test_agents_never_add_each_other(self):
        self.sign_in_builder()
        self.sign_in_security()
        self.assertEqual(self.claim(self.SECRET, "security:agent"), 403)
        self.assertEqual(self.claim(self.SECURITY_SECRET, "builder:agent"), 403)

    def test_one_secret_for_two_agents_stops_the_relay(self):
        agents.check_settings()
        self.change_setting("secret", self.SECRET, agents.SECURITY)
        with self.assertRaises(SystemExit):
            agents.check_settings()


class EmailKeys(unittest.TestCase):
    def test_the_whole_address_is_the_key(self):
        self.assertEqual(login.email_key(" Alex@Home.Example "), "alex@home.example")

    def test_what_is_not_an_address_is_no_key(self):
        for text in ("", "alex", "@", "alex@", "a b@home.example", "a@b@c"):
            self.assertEqual(login.email_key(text), "", text)

    def test_the_old_key_was_the_local_part(self):
        self.assertEqual(login.old_account_key("Sam.Lee@home.example"), "sam-lee")


class Pictures(RelayTest):
    """Alex and Sam share a chat. Robin is not in it."""

    def setUp(self):
        super().setUp()
        self.call("POST", "/api/messages", "token-alex", {
            "kind": "commit", "group": "g1", "epoch": 0, "body": sealed("start"),
            "welcome": sealed("welcome"), "welcome_to": [SAM]})

    def leave_picture(self, token="token-alex", recipients=(SAM,), body=None):
        """Leave one stand-in sealed picture for the chat."""
        return self.call("POST", "/api/files", token, {
            "group": "g1", "to": list(recipients), "body": body or sealed("picture")})

    def files_left(self):
        """How many files the relay still holds."""
        with mailbox.connect() as connection:
            return connection.execute("SELECT COUNT(*) FROM files").fetchone()[0]

    def test_a_picture_reaches_the_other_phone_and_is_then_forgotten(self):
        status, left = self.leave_picture()
        self.assertEqual(status, 200)
        status, answer = self.call("GET", "/api/files/" + left["id"], "token-sam")
        self.assertEqual(status, 200)
        self.assertEqual(answer["body"], sealed("picture"))
        status, _ = self.call("POST", "/api/files/done", "token-sam", {"id": left["id"]})
        self.assertEqual(status, 200)
        self.assertEqual(self.files_left(), 0)
        status, _ = self.call("GET", "/api/files/" + left["id"], "token-sam")
        self.assertEqual(status, 404)

    def test_only_a_recipient_can_fetch_or_finish_a_picture(self):
        _, left = self.leave_picture()
        status, _ = self.call("GET", "/api/files/" + left["id"], "token-robin")
        self.assertEqual(status, 404)
        self.call("POST", "/api/files/done", "token-robin", {"id": left["id"]})
        self.assertEqual(self.files_left(), 1)

    def test_a_picture_waits_for_every_recipient(self):
        self.call("POST", "/api/messages", "token-alex", {
            "kind": "commit", "group": "g1", "epoch": 1, "body": sealed("add"), "to": [SAM],
            "welcome": sealed("welcome"), "welcome_to": [ROBIN]})
        _, left = self.leave_picture(recipients=(SAM, ROBIN))
        self.call("POST", "/api/files/done", "token-sam", {"id": left["id"]})
        status, _ = self.call("GET", "/api/files/" + left["id"], "token-robin")
        self.assertEqual(status, 200)

    def test_pictures_stay_inside_the_chat(self):
        status, _ = self.leave_picture(token="token-robin")
        self.assertEqual(status, 403)
        status, _ = self.leave_picture(recipients=(ROBIN,))
        self.assertEqual(status, 403)
        self.assertEqual(self.files_left(), 0)

    def test_the_biggest_picture_fits_and_a_bigger_one_does_not(self):
        biggest = base64.b64encode(b"x" * sealed_files.MAX_FILE_BYTES).decode()
        status, _ = self.leave_picture(body=biggest)
        self.assertEqual(status, 200)
        too_big = base64.b64encode(b"x" * (sealed_files.MAX_FILE_BYTES + 1)).decode()
        status, _ = self.leave_picture(body=too_big)
        self.assertEqual(status, 400)

    def test_one_account_cannot_fill_the_disk(self):
        with mock.patch.object(sealed_files, "MAX_WAITING_BYTES", 10):
            first, _ = self.leave_picture()
            second, _ = self.leave_picture()
        self.assertEqual((first, second), (200, 413))

    def test_a_picture_nobody_fetched_goes_after_a_month(self):
        self.leave_picture()
        with mailbox.connect() as connection:
            connection.execute("UPDATE files SET added_at = added_at - ?", (mailbox.KEEP_SECONDS + 1,))
        sealed_files.drop_old()
        self.assertEqual(self.files_left(), 0)
        with mailbox.connect() as connection:
            waiting = connection.execute("SELECT COUNT(*) FROM file_recipients").fetchone()[0]
        self.assertEqual(waiting, 0)

    def test_the_relay_says_that_it_takes_pictures(self):
        _, me = self.call("GET", "/api/me", "token-alex")
        self.assertTrue(me["takes_pictures"])


if __name__ == "__main__":
    unittest.main()
