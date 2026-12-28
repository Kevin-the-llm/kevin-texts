"""agents.py -- the server's own agents, as members of secure chat.

A server can run agents that look after it: the builder repairs it, and the
security agent reads security news for it. An agent has no Kevin login, so it
signs in with a secret of its own. Only the people listed for an agent can see
it or start a chat with it.
"""
import hmac
import os
import re
import time

MIN_SECRET_LENGTH = 32

# How an agent is doing: answering on the graphics card, answering more
# slowly on the processor, or not running.
STATUSES = ("gpu", "cpu", "off")
# An agent says it again every few seconds. Silence means it stopped.
STATUS_SECONDS = 45


def emails_from(text):
    """The emails in a list split by commas or spaces, lowercased."""
    return frozenset(re.split(r"[,\s]+", (text or "").lower())) - {""}


class Agent:
    """One agent: who may see it, and how it is doing."""

    def __init__(self, account, settings_prefix, default_name):
        self.account = account
        self.settings_prefix = settings_prefix
        self.secret = os.environ.get(settings_prefix + "_SECRET", "").strip()
        self.name = os.environ.get(settings_prefix + "_NAME", "").strip() or default_name
        self.people = emails_from(os.environ.get(settings_prefix + "_PEOPLE", ""))
        # The last status and when it came, replaced as one value so readers never see a mix.
        self.last_status = ("off", 0.0)

    def set_status(self, status):
        """Note what the agent says about itself."""
        self.last_status = (status, time.monotonic())

    def status_now(self):
        """One of STATUSES. "off" when the agent has been silent too long."""
        status, said_at = self.last_status
        if time.monotonic() - said_at > STATUS_SECONDS:
            return "off"
        return status

    def is_on(self):
        """True when this server has this agent."""
        return bool(self.secret)

    def is_secret(self, token):
        """True when `token` is this agent's own secret."""
        if not self.is_on():
            return False
        return hmac.compare_digest(token.encode(), self.secret.encode())

    def may_chat(self, email):
        """True when the person with this email may chat with this agent."""
        return self.is_on() and email in self.people


# No Kevin login can give these accounts: they are not email addresses, and
# the short accounts from before 0.2.0 have no colon.
BUILDER = Agent("builder:agent", "RELAY_BUILDER", "Builder")
SECURITY = Agent("security:agent", "RELAY_SECURITY", "Security")
ALL_AGENTS = (BUILDER, SECURITY)


def with_account(account):
    """The agent with this account, or None when it is a person's."""
    for agent in ALL_AGENTS:
        if agent.account == account:
            return agent
    return None


def with_secret(token):
    """The agent that signs in with this secret, or None."""
    for agent in ALL_AGENTS:
        if agent.is_secret(token):
            return agent
    return None


def check_settings():
    """Stop the relay when a secret is short enough to guess, or opens two agents."""
    seen_secrets = set()
    for agent in ALL_AGENTS:
        if not agent.is_on():
            continue
        if len(agent.secret) < MIN_SECRET_LENGTH:
            raise SystemExit("%s_SECRET must have at least %d characters" % (agent.settings_prefix, MIN_SECRET_LENGTH))
        if agent.secret in seen_secrets:
            raise SystemExit("%s_SECRET must differ from the other agents' secrets" % agent.settings_prefix)
        seen_secrets.add(agent.secret)
