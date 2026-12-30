"""Verbindet Home Assistant mit einer Familie."""

import logging
from collections.abc import Mapping
from typing import Any, override

import probatio
from homeassistant.config_entries import SOURCE_REAUTH, SOURCE_RECONFIGURE, ConfigEntry, ConfigFlow, ConfigFlowResult
from homeassistant.helpers.aiohttp_client import async_get_clientsession
from homeassistant.helpers.selector import TextSelector, TextSelectorConfig, TextSelectorType

from .client import AccessRefused, TarnoLinkError, remove_access
from .const import CONF_CODES, CONF_LINK, DOMAIN
from .crypto import VaultKeys
from .hub import fetch_family
from .link import parse_link

_LOGGER = logging.getLogger(__name__)

SCHEMA = probatio.Schema(
    {probatio.Required(CONF_LINK): TextSelector(TextSelectorConfig(type=TextSelectorType.PASSWORD))}
)


class TarnoLinkConfigFlow(ConfigFlow, domain=DOMAIN):
    """Fragt nach dem Link, den ein Elternteil in Tarno Link erzeugt."""

    VERSION = 1

    @override
    async def async_step_user(self, user_input: dict[str, Any] | None = None) -> ConfigFlowResult:
        """Neue Verbindung."""
        return await self._ask("user", user_input)

    async def async_step_reauth(self, entry_data: Mapping[str, Any]) -> ConfigFlowResult:
        """Der Zugang wurde zurückgezogen."""
        return await self.async_step_reauth_confirm()

    async def async_step_reauth_confirm(self, user_input: dict[str, Any] | None = None) -> ConfigFlowResult:
        """Fragt nach einem neuen."""
        return await self._ask("reauth_confirm", user_input, self._get_reauth_entry)

    async def async_step_reconfigure(self, user_input: dict[str, Any] | None = None) -> ConfigFlowResult:
        """Anderer Zugang, zum Beispiel mit Listen nur für Eltern."""
        return await self._ask("reconfigure", user_input, self._get_reconfigure_entry)

    async def _ask(self, step_id: str, user_input: dict[str, Any] | None, get_entry: Any = None) -> ConfigFlowResult:
        errors = {}
        if user_input is not None:
            link = user_input[CONF_LINK].strip()
            try:
                codes = await fetch_family(self.hass, link)
            except ValueError:
                errors = {CONF_LINK: "invalid_link"}
            except AccessRefused:
                errors = {CONF_LINK: "access_refused"}
            except TarnoLinkError as err:
                _LOGGER.debug("Verbindung fehlgeschlagen: %s", err)
                errors = {"base": "cannot_connect"}
            else:
                return await self._finish({CONF_LINK: link, CONF_CODES: codes}, get_entry and get_entry())
        return self.async_show_form(step_id=step_id, data_schema=SCHEMA, errors=errors)

    async def _finish(self, data: dict[str, Any], entry: ConfigEntry | None) -> ConfigFlowResult:
        await self.async_set_unique_id(VaultKeys(data[CONF_CODES]["family"]).vault_id.hex())
        if self.source not in (SOURCE_REAUTH, SOURCE_RECONFIGURE) or not entry:
            self._abort_if_unique_id_configured()
            return self.async_create_entry(title="Tarno Link", data=data)
        self._abort_if_unique_id_mismatch(reason="other_family")
        before = entry.data[CONF_LINK]
        if parse_link(before).code != parse_link(data[CONF_LINK]).code:
            # Sonst meldet die laufende Verbindung den zurückgegebenen Zugang als ungültig.
            await self.hass.config_entries.async_unload(entry.entry_id)
            try:
                await remove_access(async_get_clientsession(self.hass), parse_link(before))
            except TarnoLinkError as err:
                _LOGGER.warning("Der bisherige Zugang ließ sich nicht zurückgeben: %s", err)
        return self.async_update_reload_and_abort(entry, data=data)
