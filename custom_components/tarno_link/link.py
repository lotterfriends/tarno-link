"""Der Link, mit dem ein Elternteil Home Assistant verbindet (`accessLink` in app/lib/accounts.dart)."""

from dataclasses import dataclass
from urllib.parse import parse_qs, urlsplit, urlunsplit

ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
CODE_LENGTH = 25
SERVER_KEY_LENGTH = 52


@dataclass(frozen=True)
class AccessLink:
    """Adresse des Servers und Code des Zugangs."""

    websocket: str
    code: str
    server_key: str | None = None


def normalize(text: str, length: int) -> str:
    """Bringt einen Code in die Form, aus der die Schlüssel entstehen."""
    text = "".join(c for c in text.upper() if c not in " -_.\t\r\n").translate(str.maketrans("OIL", "011"))
    if len(text) != length or any(c not in ALPHABET for c in text):
        raise ValueError("code")
    return text


def parse_link(text: str) -> AccessLink:
    """Liest den Link. ValueError, wenn es keiner ist."""
    url = urlsplit(text.strip())
    scheme = {"https": "wss", "http": "ws"}.get(url.scheme)
    fields = parse_qs(url.fragment)
    if not scheme or not url.hostname or "zugang" not in fields:
        raise ValueError("link")
    key = fields.get("server")
    return AccessLink(
        urlunsplit((scheme, url.netloc, f"{url.path.rstrip('/')}/sync", "", "")),
        normalize(fields["zugang"][0], CODE_LENGTH),
        normalize(key[0], SERVER_KEY_LENGTH) if key else None,
    )
