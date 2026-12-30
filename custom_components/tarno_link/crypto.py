"""Verschlüsselung wie in app/lib/sync/sync_crypto.dart, beschrieben in docs/SYNC.md."""

import base64
import hashlib
import hmac
import os

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.hashes import SHA256
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat

from .link import ALPHABET

NONCE_LENGTH = 12


class DecryptionError(Exception):
    """Falscher Schlüssel oder veränderte Daten."""


def _derive(secret: bytes, salt: bytes, info: bytes, length: int = 32) -> bytes:
    return HKDF(SHA256(), length, salt, info).derive(secret)


def _seal(key: AESGCM, plain: bytes, aad: bytes | None) -> bytes:
    nonce = os.urandom(NONCE_LENGTH)
    return nonce + key.encrypt(nonce, plain, aad)


def _open(key: AESGCM, data: bytes, aad: bytes | None) -> bytes:
    try:
        return key.decrypt(data[:NONCE_LENGTH], data[NONCE_LENGTH:], aad)
    except (InvalidTag, ValueError) as err:
        raise DecryptionError from err


class VaultKeys:
    """Schlüssel eines Vaults, abgeleitet aus seinem Sync-Code."""

    def __init__(self, code: str) -> None:
        """Leitet sie ab."""
        salt = b"tarno-link-sync-v1"
        self.vault_id = _derive(code.encode(), salt, b"vault")[:16]
        self._cipher = AESGCM(_derive(code.encode(), salt, b"enc"))
        self._mac = _derive(code.encode(), salt, b"mac")

    def record_key(self, name: str) -> bytes:
        """Schlüssel eines Datensatzes auf dem Server."""
        return hmac.digest(self._mac, name.encode(), hashlib.sha256)[:16]

    def seal(self, name: str, plain: bytes) -> tuple[bytes, bytes]:
        """Verschlüsselt einen Datensatz. Liefert auch seinen Schlüssel auf dem Server."""
        key = self.record_key(name)
        return key, _seal(self._cipher, plain, key)

    def open(self, key: bytes, data: bytes) -> bytes:
        """Entschlüsselt einen Datensatz."""
        return _open(self._cipher, data, key)


class AccessKeys:
    """Schlüssel eines Zugangs, abgeleitet aus dem Code im Link."""

    def __init__(self, code: str) -> None:
        """Leitet sie ab."""
        salt = b"tarno-link-access-v1"
        self.access_id = _derive(code.encode(), salt, b"id", 16)
        self._cipher = AESGCM(_derive(code.encode(), salt, b"box"))

    def open(self, box: str) -> bytes:
        """Öffnet, was der Server für den Zugang aufbewahrt."""
        return _open(self._cipher, base64.b64decode(box), None)


def _decode_server_key(text: str) -> bytes:
    number = 0
    for c in text:
        number = number << 5 | ALPHABET.index(c)
    # 52 Zeichen sind 260 Bit, die letzten vier sind 0.
    return (number >> 4).to_bytes(32)


def answer_challenge(server_key: str, nonce: bytes) -> tuple[bytes, bytes, bytes]:
    """Öffentlicher Schlüssel und MAC für AUTH, dazu der Nachweis, den der Server liefern muss."""
    server = _decode_server_key(server_key)
    ephemeral = X25519PrivateKey.generate()
    public = ephemeral.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)
    shared = ephemeral.exchange(X25519PublicKey.from_public_bytes(server))
    key = _derive(shared, b"tarno-link-auth-v1", nonce + public + server)
    client, proof = (hmac.digest(key, role + nonce, hashlib.sha256) for role in (b"client", b"server"))
    return public, client, proof
