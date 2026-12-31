"""Verbindung zum Server, siehe server/src/protocol.ts und docs/SYNC.md. Ohne Bezug zu Home Assistant."""

import asyncio
import base64
import hmac
import json
import logging
import time
from collections.abc import AsyncGenerator, Callable, Iterable
from contextlib import asynccontextmanager
from dataclasses import dataclass
from typing import Any

import aiohttp

from .crypto import AccessKeys, DecryptionError, VaultKeys, answer_challenge
from .link import CODE_LENGTH, AccessLink, normalize
from .planner import Value, readable, slim

_LOGGER = logging.getLogger(__name__)

HELLO, PUSH, AUTH, ACCOUNT = 0x01, 0x02, 0x05, 0x06
CHANGES, SYNCED, ACK, VAULT_DELETED, CHALLENGE, AUTH_OK, ACCOUNT_OK = 0x81, 0x82, 0x83, 0x85, 0x86, 0x87, 0x88
ERROR = 0x8F
PROTOCOL_VERSION = 1

# Fehlercodes, nach denen es nur mit einem neuen Zugang weitergeht: Server-Schlüssel fehlt oder ist falsch, Zugang
# zurückgezogen, kein Zutritt zu diesem Bereich.
REFUSED = {8, 9, 11, 15}

ANSWER_TIMEOUT = 30
RETRY_DELAYS = (1, 5, 15, 30, 60)
# So lange muss eine Verbindung halten, damit der nächste Versuch wieder schnell folgt.
STABLE = 60
# Eine Nachricht des Servers hat etwa 1 MB, dazu höchstens ein Datensatz.
MAX_MESSAGE = 8 * 1024 * 1024
PUSH_RECORDS = 100
# So groß darf ein Datensatz verschlüsselt sein, abzüglich Nonce und Tag.
MAX_RECORD = 48 * 1024 - 28

# Diese Arten schreibt die Integration. Von den übrigen fehlen ihr Teile, die sie nicht braucht (`slim`).
WRITTEN = ("i", "e", "p", "y")


# Erhöhen, wenn die Integration Datensätze versteht, die sie bisher übergangen hat: Dann lädt sie alles neu.
FORMAT = 2


class TarnoLinkError(Exception):
    """Der Server ist nicht erreichbar oder antwortet mit einem Fehler."""


class AccessRefused(TarnoLinkError):
    """Der Zugang gilt nicht (mehr)."""


def _varint(value: int) -> bytes:
    out = bytearray()
    while value >= 0x80:
        out.append(value & 0x7F | 0x80)
        value >>= 7
    out.append(value)
    return bytes(out)


class _Reader:
    def __init__(self, data: bytes) -> None:
        self._data = data
        self._pos = 1

    @property
    def done(self) -> bool:
        return self._pos >= len(self._data)

    def bytes(self, length: int) -> bytes:
        end = self._pos + length
        if end > len(self._data):
            raise TarnoLinkError("Nachricht zu kurz")
        part = self._data[self._pos : end]
        self._pos = end
        return part

    def varint(self) -> int:
        value = shift = 0
        while True:
            byte = self.bytes(1)[0]
            value |= (byte & 0x7F) << shift
            if byte < 0x80:
                return value
            shift += 7


class _Connection:
    def __init__(self, ws: aiohttp.ClientWebSocketResponse) -> None:
        self._ws = ws

    async def send(self, op: int, *parts: bytes) -> None:
        await self._ws.send_bytes(bytes([op]) + b"".join(parts))

    async def receive(self, timeout: float | None = None) -> bytes:
        """Nächste Nachricht. Fehler des Servers werden zur Ausnahme."""
        message = await self._ws.receive(timeout)
        if message.type is not aiohttp.WSMsgType.BINARY or not message.data:
            raise TarnoLinkError("Verbindung getrennt")
        data: bytes = message.data
        if data[0] == ERROR:
            text = data[2:].decode(errors="replace")
            raise (AccessRefused if data[1:2] and data[1] in REFUSED else TarnoLinkError)(text)
        if data[0] == VAULT_DELETED:
            raise AccessRefused("Die Familie wurde gelöscht")
        return data

    async def expect(self, op: int) -> bytes:
        """Wartet auf eine bestimmte Nachricht."""
        async with asyncio.timeout(ANSWER_TIMEOUT):
            while (data := await self.receive())[0] != op:
                pass
            return data[1:]

    async def command(self, request: dict[str, Any]) -> dict[str, Any]:
        """Kontobefehl, siehe server/src/accounts.ts."""
        await self.send(ACCOUNT, json.dumps(request).encode())
        return json.loads(await self.expect(ACCOUNT_OK))


@asynccontextmanager
async def _connect(session: aiohttp.ClientSession, link: AccessLink) -> AsyncGenerator[tuple[_Connection, dict]]:
    """Verbindet und meldet den Zugang an. Liefert auch die Antwort darauf."""
    keys = AccessKeys(link.code)
    try:
        async with session.ws_connect(
            link.websocket,
            heartbeat=50,
            max_msg_size=MAX_MESSAGE,
            timeout=aiohttp.ClientWSTimeout(ws_close=5),
        ) as ws:
            connection = _Connection(ws)
            if link.server_key:
                public, mac, proof = answer_challenge(link.server_key, await connection.expect(CHALLENGE))
                await connection.send(AUTH, public, mac)
                if not hmac.compare_digest(await connection.expect(AUTH_OK), proof):
                    raise AccessRefused("Der Server kennt seinen Schlüssel nicht")
            yield connection, await connection.command({"op": "access", "access": _base64(keys.access_id)})
    except TimeoutError as err:
        raise TarnoLinkError("Zeitüberschreitung") from err
    except (aiohttp.ClientError, OSError, ValueError) as err:
        raise TarnoLinkError(f"{type(err).__name__}: {err}") from err


def _base64(data: bytes) -> str:
    return base64.b64encode(data).decode()


async def fetch_codes(session: aiohttp.ClientSession, link: AccessLink) -> dict[str, str]:
    """Die Sync-Codes, die der Zugang öffnet: `family` und je nach Zugang `parents`."""
    async with _connect(session, link) as (_, answer):
        try:
            box = json.loads(AccessKeys(link.code).open(answer["box"]))
            codes = {"family": normalize(box["code"], CODE_LENGTH)}
            if parents := box.get("parents"):
                codes["parents"] = normalize(parents, CODE_LENGTH)
        except (DecryptionError, KeyError, TypeError, AttributeError) as err:
            raise TarnoLinkError("Der Zugang ist unlesbar") from err
        return codes


async def remove_access(session: aiohttp.ClientSession, link: AccessLink) -> None:
    """Gibt den Zugang zurück."""
    try:
        async with asyncio.timeout(ANSWER_TIMEOUT), _connect(session, link) as (connection, _):
            await connection.command({"op": "access-remove"})
    except AccessRefused:
        pass
    except TimeoutError as err:
        raise TarnoLinkError("Zeitüberschreitung") from err


@dataclass
class Record:
    """Stand eines Datensatzes. Ohne Inhalt ist er gelöscht."""

    modified: int
    value: Value | None
    # Der Server hat ihn noch nicht bestätigt.
    pending: bool = False


def _text(value: Value | None) -> str:
    return "" if value is None else json.dumps(value, ensure_ascii=False, separators=(",", ":"))


class _Restart(Exception):
    """Der Server hat den Vault neu angelegt, alles noch einmal abgleichen."""


class Vault:
    """Hält einen Vault mit dem Server gleich, auch über Ausfälle hinweg."""

    def __init__(self, code: str, on_change: Callable[[bool], None], state: dict[str, Any] | None = None) -> None:
        """`on_change` meldet jede Änderung am Stand, mit True, wenn sich Inhalte vom Server geändert haben."""
        state = state or {}
        self._keys = VaultKeys(code)
        self._on_change = on_change
        self._seq: int = state.get("seq", 0) if state.get("format") == FORMAT else 0
        self._epoch: int | None = state.get("epoch")
        self._clock: int = state.get("clock", 0)
        self.records = {name: Record(*record) for name, record in state.get("records", {}).items()}
        self.synced = asyncio.Event()
        self._changed = asyncio.Event()

    def state(self) -> dict[str, Any]:
        """Was über einen Neustart hinweg bleiben muss."""
        return {
            "format": FORMAT,
            "seq": self._seq,
            "epoch": self._epoch,
            "clock": self._clock,
            "records": {name: [r.modified, r.value, r.pending] for name, r in self.records.items()},
        }

    def change(self, changes: dict[str, Value | None]) -> None:
        """Ändert Datensätze. Sie werden gesendet, sobald der Server erreichbar ist."""
        for name, value in changes.items():
            # Durch Wiederholung Entstandenes darf nicht überschreiben, was ein anderes Gerät schon abgehakt hat.
            follow_up = name.startswith("i:") and "~" in name and name not in self.records
            if not follow_up:
                self._clock = max(int(time.time() * 1000), self._clock + 1)
            self.records[name] = Record(0 if follow_up else self._clock, value, True)
        self._changed.set()

    async def run(self, session: aiohttp.ClientSession, link: AccessLink) -> None:
        """Gleicht ab, bis der Zugang nicht mehr gilt (AccessRefused)."""
        failures = 0
        while True:
            self.synced.clear()
            started = time.monotonic()
            try:
                await self._follow(session, link)
            except _Restart:
                continue
            except AccessRefused:
                raise
            # Auch Unerwartetes darf den Abgleich nicht für immer beenden.
            except Exception as err:
                if not isinstance(err, TarnoLinkError):
                    _LOGGER.exception("Unerwarteter Fehler beim Abgleich")
                if time.monotonic() - started > STABLE:
                    failures = 0
                delay = RETRY_DELAYS[min(failures, len(RETRY_DELAYS) - 1)]
                failures += 1
                # Einmal je Ausfall, nicht schon beim Neustart des Servers.
                log = _LOGGER.warning if failures == len(RETRY_DELAYS) else _LOGGER.debug
                log("Keine Verbindung zu Tarno Link, neuer Versuch in %s s: %s", delay, err)
                await asyncio.sleep(delay)

    async def _follow(self, session: aiohttp.ClientSession, link: AccessLink) -> None:
        async with _connect(session, link) as (connection, _):
            await connection.send(HELLO, bytes([PROTOCOL_VERSION]), self._keys.vault_id, _varint(self._seq))
            while (data := await connection.receive(ANSWER_TIMEOUT))[0] != SYNCED:
                if data[0] == CHANGES:
                    await self._receive(data)
            reader = _Reader(data)
            # Letzte Nummer und Uhrzeit des Servers.
            reader.varint()
            reader.varint()
            epoch = reader.varint()
            if self._epoch not in (None, epoch):
                self._epoch, self._seq = epoch, 0
                for name, record in self.records.items():
                    record.pending |= name.startswith(WRITTEN)
                raise _Restart
            self._epoch = epoch
            self.synced.set()
            self._on_change(False)

            acks: asyncio.Queue[_Reader] = asyncio.Queue()
            sender = asyncio.create_task(self._send(connection, acks))
            receiver = asyncio.create_task(self._listen(connection, acks))
            try:
                done, _ = await asyncio.wait((sender, receiver), return_when=asyncio.FIRST_COMPLETED)
                for task in done:
                    task.result()
            finally:
                sender.cancel()
                receiver.cancel()
                await asyncio.gather(sender, receiver, return_exceptions=True)

    async def _listen(self, connection: _Connection, acks: asyncio.Queue[_Reader]) -> None:
        while True:
            data = await connection.receive()
            if data[0] == CHANGES:
                await self._receive(data)
            elif data[0] == ACK:
                acks.put_nowait(_Reader(data))

    async def _send(self, connection: _Connection, acks: asyncio.Queue[_Reader]) -> None:
        number = 0
        while True:
            self._changed.clear()
            names = [name for name, record in self.records.items() if record.pending]
            if not names:
                await self._changed.wait()
                continue
            # Löschungen für sich: Ein voller Speicher lehnt sonst auch sie ab.
            names = [name for name in names if self.records[name].value is None] or names
            sent = {name: self.records[name].modified for name in names[:PUSH_RECORDS]}
            parts = []
            for name in sent:
                key, sealed = self._keys.seal(name, payload(name, self.records[name]))
                parts += [key, _varint(len(sealed)), sealed]
            number += 1
            await connection.send(PUSH, _varint(number), _varint(len(sent)), *parts)
            async with asyncio.timeout(ANSWER_TIMEOUT):
                ack = await acks.get()
            if ack.varint() != number:
                raise TarnoLinkError("Unerwartete Bestätigung")
            # Alles davor hat der Server schon zugestellt.
            self._seq = max(self._seq, ack.varint() + len(sent) - 1)
            for name, modified in sent.items():
                if self.records[name].modified == modified:
                    self.records[name].pending = False
            self._on_change(False)

    async def _receive(self, data: bytes) -> None:
        # Der erste Abgleich bringt viele große Nachrichten.
        decode = self._decode
        seq, records = await asyncio.to_thread(decode, data) if len(data) > 50_000 else decode(data)
        changed = [self._merge(*record) for record in records]
        self._seq = max(self._seq, seq)
        self._on_change(any(changed))

    def _decode(self, data: bytes) -> tuple[int, list[tuple[str, int, Value | None]]]:
        reader = _Reader(data)
        records = []
        seq = 0
        for _ in range(reader.varint()):
            seq = reader.varint()
            key = reader.bytes(16)
            sealed = reader.bytes(reader.varint())
            try:
                content = json.loads(self._keys.open(key, sealed))
                name, modified, value = content["k"], int(content["m"]), content.get("v")
                if self._keys.record_key(name) != key:
                    raise ValueError("name")
                if value is None or readable(name, value):
                    records.append((name, modified, slim(name, value)))
            except (DecryptionError, ValueError, KeyError, TypeError, AttributeError, OverflowError) as err:
                _LOGGER.warning("Ein Datensatz ist unlesbar und wird übergangen: %r", err)
        return seq, records

    def _merge(self, name: str, modified: int, value: Value | None) -> bool:
        """Der neueste Stand gewinnt, bei Gleichstand der größere Text. Wie `applyRemote` in der App."""
        self._clock = max(self._clock, modified)
        if local := self.records.get(name):
            older = modified < local.modified
            if modified == local.modified:
                if value == local.value:
                    local.pending = False
                    return False
                older = _text(value) < _text(local.value)
            if older:
                if name.startswith(WRITTEN):
                    local.pending = True
                    self._changed.set()
                return False
        self.records[name] = Record(modified, value)
        return True


def payload(name: str, record: Record) -> bytes:
    """Klartext eines Datensatzes."""
    content: dict[str, Any] = {"k": name, "m": record.modified}
    if record.value is not None:
        content["v"] = record.value
    return json.dumps(content, ensure_ascii=False, separators=(",", ":")).encode()


def too_large(changes: Iterable[tuple[str, Value | None]]) -> bool:
    """Passt eine der Änderungen nicht in einen Datensatz?"""
    return any(len(payload(name, Record(10**13, value))) > MAX_RECORD for name, value in changes)
