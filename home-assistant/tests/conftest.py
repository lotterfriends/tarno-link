"""Startet für die Tests den echten Server und spielt ein weiteres Gerät der Familie."""

import asyncio
import base64
import json
import os
import socket
from collections.abc import AsyncGenerator
from pathlib import Path
from typing import Any

import aiohttp
import pytest
import pytest_socket
from homeassistant.core import HomeAssistant
from pytest_homeassistant_custom_component.common import MockConfigEntry

from custom_components.tarno_link.client import Vault, _Connection
from custom_components.tarno_link.const import CONF_CODES, CONF_LINK, DOMAIN
from custom_components.tarno_link.crypto import AccessKeys, VaultKeys, _seal
from custom_components.tarno_link.link import AccessLink

ROOT = Path(__file__).parents[2]
FAMILY = "0123456789ABCDEFGHJKMNPQR"
PARENTS = "PARENTS0000000000000000PP"
CODE = "ACCESS0000000000000000000"


def b64(data: bytes) -> str:
    """Base64 als Text."""
    return base64.b64encode(data).decode()


class Server:
    """Ein Server, der sich anhalten und wieder starten lässt."""

    def __init__(self, folder: Path) -> None:
        """Noch nicht gestartet."""
        with socket.socket() as probe:
            probe.bind(("127.0.0.1", 0))
            self.port = probe.getsockname()[1]
        self.url = f"http://127.0.0.1:{self.port}"
        self.environment = {
            "PATH": os.environ["PATH"],
            "PORT": str(self.port),
            "HOST": "127.0.0.1",
            "DB_TYPE": "sqlite",
            "DB_FILE": str(folder / "test.db"),
            "WEB_DIR": "off",
            "CONNECTS_PER_IP_PER_MINUTE": "0",
        }
        self._process: asyncio.subprocess.Process | None = None

    async def start(self) -> None:
        """Wartet, bis er antwortet."""
        self._process = await asyncio.create_subprocess_exec(
            os.environ.get("NODE", "node"),
            str(ROOT / "server/src/main.ts"),
            env=self.environment,
            stdout=asyncio.subprocess.DEVNULL,
        )
        async with aiohttp.ClientSession() as session:
            for _ in range(100):
                try:
                    async with session.get(f"{self.url}/health"):
                        return
                except aiohttp.ClientError:
                    await asyncio.sleep(0.1)
        pytest.fail("Der Server startet nicht")

    async def stop(self) -> None:
        """Hält ihn an, die Daten bleiben."""
        if self._process and self._process.returncode is None:
            self._process.terminate()
            await self._process.wait()


class Family:
    """Ein Elternteil mit der App."""

    def __init__(self, server: Server, session: aiohttp.ClientSession) -> None:
        """Noch ohne Konto."""
        self.server = server
        self._session = session
        self._token = ""
        self._access = AccessLink(f"ws://127.0.0.1:{server.port}/sync", "PHONE00000000000000000000")
        self.family = Vault(FAMILY, lambda _: None)
        self.parents = Vault(PARENTS, lambda _: None)
        self._tasks: list[asyncio.Task[None]] = []

    async def command(self, request: dict[str, Any]) -> dict[str, Any]:
        """Kontobefehl des Elternteils."""
        async with self._session.ws_connect(self._access.websocket) as ws:
            connection = _Connection(ws)
            if self._token:
                await connection.command({"op": "session", "token": self._token})
            return await connection.command(request)

    async def found(self) -> None:
        """Gründet die Familie."""
        answer = await self.command(
            {
                "op": "register",
                "user": "anna",
                "auth": b64(bytes(32)),
                "vault": b64(VaultKeys(FAMILY).vault_id),
                "box": "QUFB",
            }
        )
        self._token = answer["token"]
        await self.command({"op": "parents", "vault": b64(VaultKeys(PARENTS).vault_id), "box": "QUFB"})
        # Das andere Gerät verbindet sich hier ebenfalls über einen Zugang, für den Server macht das keinen Unterschied.
        await self.add_access(self._access.code, True)
        for vault in (self.family, self.parents):
            self._tasks.append(asyncio.create_task(vault.run(self._session, self._access)))
            await asyncio.wait_for(vault.synced.wait(), 5)

    async def add_access(self, code: str = CODE, parents: bool = False) -> str:
        """Richtet einen Zugang ein und liefert den Link."""
        keys = AccessKeys(code)
        content = {"code": FAMILY} | ({"parents": PARENTS} if parents else {})
        await self.command(
            {
                "op": "access-add",
                "access": b64(keys.access_id),
                "parents": parents,
                "box": b64(_seal(keys._cipher, json.dumps(content).encode(), None)),
            }
        )
        return f"{self.server.url}/#zugang={code}"

    async def remove_accesses(self) -> None:
        """Zieht alle bis auf den eigenen zurück."""
        for access in (await self.command({"op": "accesses"}))["accesses"][1:]:
            await self.command({"op": "access-remove", "id": access["id"]})

    def put(self, name: str, /, **value: Any) -> None:
        """Legt etwas an oder ändert es."""
        vault = self.parents if "e-" in (name[2:4], value.get("list", "")[:2]) else self.family
        vault.change({name: {"id": name[2:], "sort": 1, **value}})

    def get(self, name: str) -> dict[str, Any] | None:
        """Stand auf diesem Gerät."""
        record = self.family.records.get(name) or self.parents.records.get(name)
        return record and record.value

    def all(self, kind: str) -> list[dict[str, Any]]:
        """Alle einer Art."""
        records = {**self.family.records, **self.parents.records}
        return [r.value for name, r in records.items() if name.startswith(kind) and r.value]

    async def close(self) -> None:
        """Trennt die Verbindungen."""
        for task in self._tasks:
            task.cancel()
        await asyncio.gather(*self._tasks, return_exceptions=True)


@pytest.fixture(autouse=True)
def _custom_integrations(enable_custom_integrations: None) -> None:
    """Lässt Home Assistant custom_components finden."""


@pytest.fixture
def expected_lingering_timers() -> bool:
    """Aiohttp stellt seinen Herzschlag nach dem Trennen manchmal noch einmal, er läuft dann ins Leere."""
    return True


@pytest.fixture
async def server(tmp_path: Path, socket_enabled: None) -> AsyncGenerator[Server]:
    """Ein Server mit leerer Datenbank."""
    pytest_socket.socket_allow_hosts(["127.0.0.1"])
    server = Server(tmp_path)
    await server.start()
    yield server
    await server.stop()


@pytest.fixture
async def family(server: Server) -> AsyncGenerator[Family]:
    """Eine Familie mit zwei Listen."""
    async with aiohttp.ClientSession() as session:
        family = Family(server, session)
        await family.found()
        family.put("l:haushalt", name="Haushalt", icon="home")
        family.put("l:e-geheim", name="Geheim", icon="list")
        family.put("k:mia", name="Mia", color=1, photo="x" * 1000)
        family.put("m:anna", name="Anna")
        yield family
        await family.close()


async def connect(hass: HomeAssistant, link: str, parents: bool = False) -> MockConfigEntry:
    """Richtet die Integration ohne Dialog ein."""
    codes = {"family": FAMILY} | ({"parents": PARENTS} if parents else {})
    entry = MockConfigEntry(
        domain=DOMAIN, unique_id=VaultKeys(FAMILY).vault_id.hex(), data={CONF_LINK: link, CONF_CODES: codes}
    )
    entry.add_to_hass(hass)
    assert await hass.config_entries.async_setup(entry.entry_id)
    await hass.async_block_till_done()
    return entry


async def eventually(hass: HomeAssistant, check: Any) -> Any:
    """Wartet, bis `check` etwas Wahres liefert."""
    for _ in range(100):
        await hass.async_block_till_done()
        if result := check():
            return result
        await asyncio.sleep(0.05)
    pytest.fail("Nicht rechtzeitig passiert")
