"""Listen und Kalender von Tarno Link in Home Assistant."""

import logging

from homeassistant.const import Platform
from homeassistant.core import HomeAssistant
from homeassistant.helpers.aiohttp_client import async_get_clientsession

from .client import TarnoLinkError, remove_access
from .const import CONF_LINK
from .hub import Hub, TarnoLinkConfigEntry, store_of
from .link import parse_link

_LOGGER = logging.getLogger(__name__)

PLATFORMS = [Platform.CALENDAR, Platform.TODO]


async def async_setup_entry(hass: HomeAssistant, entry: TarnoLinkConfigEntry) -> bool:
    """Verbindet mit der Familie."""
    entry.runtime_data = hub = Hub(hass, entry)
    await hub.start()
    await hass.config_entries.async_forward_entry_setups(entry, PLATFORMS)
    return True


async def async_unload_entry(hass: HomeAssistant, entry: TarnoLinkConfigEntry) -> bool:
    """Trennt die Verbindung."""
    if not await hass.config_entries.async_unload_platforms(entry, PLATFORMS):
        return False
    await entry.runtime_data.stop()
    return True


async def async_remove_entry(hass: HomeAssistant, entry: TarnoLinkConfigEntry) -> None:
    """Gibt den Zugang zurück und entfernt die Kopie der Daten."""
    await store_of(hass, entry).async_remove()
    try:
        await remove_access(async_get_clientsession(hass), parse_link(entry.data[CONF_LINK]))
    except TarnoLinkError as err:
        _LOGGER.warning("Der Zugang ließ sich nicht zurückgeben, bitte in Tarno Link zurückziehen: %s", err)
