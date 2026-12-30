"""Hält die Daten der Familie für die Entitäten bereit."""

import asyncio
from collections.abc import Callable
from datetime import datetime
from typing import Any

from homeassistant.config_entries import ConfigEntry
from homeassistant.core import CALLBACK_TYPE, HomeAssistant, callback
from homeassistant.exceptions import ConfigEntryAuthFailed, ConfigEntryNotReady, ServiceValidationError
from homeassistant.helpers import entity_registry as er
from homeassistant.helpers.aiohttp_client import async_get_clientsession
from homeassistant.helpers.device_registry import DeviceEntryType, DeviceInfo
from homeassistant.helpers.entity import Entity
from homeassistant.helpers.entity_platform import AddConfigEntryEntitiesCallback
from homeassistant.helpers.event import async_track_time_change
from homeassistant.helpers.storage import Store

from .client import AccessRefused, TarnoLinkError, Vault, fetch_codes, too_large
from .const import CONF_CODES, CONF_LINK, DOMAIN
from .link import parse_link
from .planner import Planner, Value

FIRST_SYNC_TIMEOUT = 60
SAVE_LATER = 30

type TarnoLinkConfigEntry = ConfigEntry[Hub]


def store_of(hass: HomeAssistant, entry: ConfigEntry) -> Store[dict[str, Any]]:
    """Kopie der Daten, damit ein Neustart ohne Server gelingt."""
    return Store(hass, 1, f"{DOMAIN}.{entry.entry_id}", private=True)


class Hub:
    """Daten der Familie und, wenn der Zugang es erlaubt, der Eltern."""

    def __init__(self, hass: HomeAssistant, entry: TarnoLinkConfigEntry) -> None:
        """Noch ohne Verbindung."""
        self._hass = hass
        self._entry = entry
        self._store = store_of(hass, entry)
        self._vaults: dict[str, Vault] = {}
        self._records: dict[str, Value] = {}
        self._tasks: list[asyncio.Task[None]] = []
        self._listeners: list[CALLBACK_TYPE] = []
        # Vorher wird nichts gespeichert: Halb Geladenes soll keinen Fehlstart überdauern.
        self._complete = False
        assert entry.unique_id
        self.family_id = entry.unique_id
        self.device_info = DeviceInfo(
            identifiers={(DOMAIN, self.family_id)}, name="Tarno Link", entry_type=DeviceEntryType.SERVICE
        )

    async def start(self) -> None:
        """Verbindet. Beim ersten Mal erst fertig, wenn alles da ist."""
        saved = await self._store.async_load() or {}
        codes: dict[str, str] = self._entry.data[CONF_CODES]
        link = parse_link(self._entry.data[CONF_LINK])
        session = async_get_clientsession(self._hass)
        self._vaults = {area: Vault(code, self._on_change, saved.get(area)) for area, code in codes.items()}
        self._complete = all(area in saved for area in codes)
        self._collect()
        for area, vault in self._vaults.items():
            self._tasks.append(
                self._entry.async_create_background_task(
                    self._hass, vault.run(session, link), f"{DOMAIN} {area}", eager_start=False
                )
            )
        if not self._complete:
            await self._first_sync()
            self._complete = True
            await self._store.async_save(self._state())
        for task in self._tasks:
            task.add_done_callback(self._on_stopped)
        self._entry.async_on_unload(async_track_time_change(self._hass, self._on_midnight, 0, 0, 0))

    async def _first_sync(self) -> None:
        synced = asyncio.gather(*(vault.synced.wait() for vault in self._vaults.values()))
        try:
            await asyncio.wait((synced, *self._tasks), timeout=FIRST_SYNC_TIMEOUT, return_when=asyncio.FIRST_COMPLETED)
            if synced.done():
                return
            for task in self._tasks:
                if task.done():
                    task.result()
            raise ConfigEntryNotReady(translation_domain=DOMAIN, translation_key="cannot_connect")
        except AccessRefused as err:
            await self._cancel()
            raise ConfigEntryAuthFailed(translation_domain=DOMAIN, translation_key="access_refused") from err
        except BaseException:
            await self._cancel()
            raise
        finally:
            synced.cancel()

    async def _cancel(self) -> None:
        for task in self._tasks:
            task.remove_done_callback(self._on_stopped)
            task.cancel()
        await asyncio.gather(*self._tasks, return_exceptions=True)

    async def stop(self) -> None:
        """Trennt und merkt sich den Stand."""
        await self._cancel()
        await self._store.async_save(self._state())

    @callback
    def _on_stopped(self, task: asyncio.Task[None]) -> None:
        if task.cancelled():
            return
        if isinstance(err := task.exception(), AccessRefused):
            self._entry.async_start_reauth(self._hass)
        elif err:
            raise err

    @callback
    def _on_midnight(self, _: datetime) -> None:
        # Pausen enden mit dem Tag.
        self._notify()

    @callback
    def _on_change(self, remote: bool) -> None:
        if self._complete:
            self._store.async_delay_save(self._state, SAVE_LATER)
        if remote:
            self._collect()
            self._notify()

    def _state(self) -> dict[str, Any]:
        return {area: vault.state() for area, vault in self._vaults.items()}

    def _collect(self) -> None:
        self._records = {
            name: record.value
            for vault in self._vaults.values()
            for name, record in vault.records.items()
            if record.value is not None
        }

    def _notify(self) -> None:
        for listener in list(self._listeners):
            listener()

    @callback
    def listen(self, listener: CALLBACK_TYPE) -> CALLBACK_TYPE:
        """Ruft `listener` nach jeder Änderung auf."""
        self._listeners.append(listener)
        return lambda: self._listeners.remove(listener)

    @property
    def planner(self) -> Planner:
        """Aktueller Stand. Änderungen daran gelten erst mit `apply`."""
        return Planner(self._records)

    @callback
    def apply(self, planner: Planner) -> None:
        """Übernimmt die Änderungen und schickt sie an alle Geräte, ohne Netz später."""
        if too_large(planner.changes.items()):
            raise ServiceValidationError(translation_domain=DOMAIN, translation_key="too_large")
        for vault in self._vaults.values():
            mine = {name: value for name, value in planner.changes.items() if self._vault_of(planner, name) is vault}
            if mine:
                vault.change(mine)
        # Eigene Änderungen, die noch nicht beim Server sind, sollen einen Absturz überstehen. `async_delay_save` kann
        # hinter einem früher geplanten Speichern zurückstehen.
        self._entry.async_create_task(self._hass, self._store.async_save(self._state()), f"{DOMAIN} save")
        self._collect()
        self._notify()

    def _vault_of(self, planner: Planner, name: str) -> Vault:
        """Vorhandenes bleibt, wo es ist. Neues gehört zu seiner Liste."""
        for vault in self._vaults.values():
            if name in vault.records:
                return vault
        list_id = (planner.changes[name] or {}).get("list", "")
        return self._vaults["parents" if list_id.startswith("e-") else "family"]


async def fetch_family(hass: HomeAssistant, link_text: str) -> dict[str, str]:
    """Prüft einen Zugang und liefert seine Sync-Codes. ValueError, wenn der Link keiner ist."""
    link = parse_link(link_text)
    try:
        async with asyncio.timeout(30):
            return await fetch_codes(async_get_clientsession(hass), link)
    except TimeoutError as err:
        raise TarnoLinkError("Zeitüberschreitung") from err


class TarnoLinkEntity(Entity):
    """Zeigt einen Teil der Daten und aktualisiert sich mit ihnen."""

    _attr_has_entity_name = True
    _attr_should_poll = False

    def __init__(self, hub: Hub, unique_id: str) -> None:
        """Liest den aktuellen Stand."""
        self._hub = hub
        self._attr_unique_id = unique_id
        self._attr_device_info = hub.device_info
        self.refresh()

    def refresh(self) -> None:
        """Liest den Stand neu. Den Eintrag selbst kann es schon nicht mehr geben."""

    async def async_added_to_hass(self) -> None:
        """Folgt den Änderungen."""

        @callback
        def update() -> None:
            self.refresh()
            self.async_write_ha_state()

        self.async_on_remove(self._hub.listen(update))


@callback
def follow_entities(
    hass: HomeAssistant,
    entry: TarnoLinkConfigEntry,
    async_add_entities: AddConfigEntryEntitiesCallback,
    platform: str,
    current: Callable[[], dict[str, Callable[[], Entity]]],
) -> None:
    """Legt für jede ID aus `current` eine Entität an und entfernt sie, sobald die ID fehlt."""
    known: set[str] = set()

    @callback
    def update() -> None:
        wanted = current()
        registry = er.async_get(hass)
        for entity in er.async_entries_for_config_entry(registry, entry.entry_id):
            if entity.domain == platform and entity.unique_id not in wanted:
                registry.async_remove(entity.entity_id)
        new = [create() for unique_id, create in wanted.items() if unique_id not in known]
        known.clear()
        known.update(wanted)
        if new:
            async_add_entities(new)

    update()
    entry.async_on_unload(entry.runtime_data.listen(update))
