"""Home Assistant, der echte Server und ein weiteres Gerät der Familie."""

import asyncio
import re
from datetime import timedelta
from typing import Any

import pytest
from homeassistant.components.homeassistant.exposed_entities import async_expose_entity
from homeassistant.components.todo.intent import async_setup_intents
from homeassistant.config_entries import SOURCE_REAUTH, ConfigEntryState
from homeassistant.core import Context, HomeAssistant
from homeassistant.exceptions import ServiceValidationError
from homeassistant.helpers import config_validation as cv, intent
from homeassistant.helpers.script import Script, async_validate_actions_config
from homeassistant.setup import async_setup_component
from homeassistant.util import dt as dt_util
from homeassistant.util.yaml import parse_yaml
from pytest_homeassistant_custom_component.common import MockConfigEntry, async_fire_time_changed
from pytest_homeassistant_custom_component.typing import WebSocketGenerator

from custom_components.tarno_link.client import Record
from custom_components.tarno_link.const import CONF_CODES, CONF_LINK, DOMAIN

from .conftest import FAMILY, PARENTS, ROOT, Family, Server, connect, eventually

TODO = "todo.tarno_link_haushalt"
CALENDAR = "calendar.tarno_link_family_calendar"


async def call(hass: HomeAssistant, action: str, entity: str, **data: Any) -> Any:
    """Führt eine Aktion aus wie eine Automation."""
    domain, service = action.split(".")
    return await hass.services.async_call(
        domain, service, {"entity_id": entity, **data}, blocking=True, return_response=service.startswith("get")
    )


async def items(hass: HomeAssistant, entity: str = TODO) -> list[dict[str, Any]]:
    """Einträge einer Liste, wie Automationen sie sehen."""
    return (await call(hass, "todo.get_items", entity))[entity]["items"]


async def test_setup_dialog(hass: HomeAssistant, family: Family) -> None:
    """Mit dem Link aus der App verbinden."""
    flow = await hass.config_entries.flow.async_init(DOMAIN, context={"source": "user"})
    for link, error in (
        ("https://tarno-link.de", {"link": "invalid_link"}),
        (f"{family.server.url}/#zugang=0000000000000000000000000", {"link": "access_refused"}),
        ("http://127.0.0.1:9/#zugang=0000000000000000000000000", {"base": "cannot_connect"}),
    ):
        flow = await hass.config_entries.flow.async_configure(flow["flow_id"], {CONF_LINK: link})
        assert flow["errors"] == error
    link = await family.add_access()
    flow = await hass.config_entries.flow.async_configure(flow["flow_id"], {CONF_LINK: link})
    assert flow["type"] == "create_entry"
    await eventually(hass, lambda: hass.states.get(TODO))
    # Ohne Listen nur für Eltern.
    assert not hass.states.get("todo.tarno_link_geheim")
    assert hass.states.get("calendar.tarno_link_mia") and hass.states.get("calendar.tarno_link_anna")

    # Zugang mit Elternlisten übernehmen, der alte wird zurückgegeben.
    entry = hass.config_entries.async_entries(DOMAIN)[0]
    flow = await hass.config_entries.flow.async_init(
        DOMAIN, context={"source": "reconfigure", "entry_id": entry.entry_id}
    )
    link = await family.add_access("SEC0ND0000000000000000000", True)
    flow = await hass.config_entries.flow.async_configure(flow["flow_id"], {CONF_LINK: link})
    assert flow["reason"] == "reconfigure_successful"
    await eventually(hass, lambda: hass.states.get("todo.tarno_link_geheim"))
    assert len((await family.command({"op": "accesses"}))["accesses"]) == 2
    assert not hass.config_entries.flow.async_progress()

    await call(hass, "todo.add_item", "todo.tarno_link_geheim", item="Geschenk")
    assert (await eventually(hass, lambda: family.all("i")))[0]["list"] == "e-geheim"
    assert not [name for name in family.family.records if name.startswith("i:")]

    # Entfernen gibt auch diesen zurück.
    await hass.config_entries.async_remove(entry.entry_id)
    assert len((await family.command({"op": "accesses"}))["accesses"]) == 1


async def test_lists(hass: HomeAssistant, family: Family) -> None:
    """Anlegen, ändern, abhaken und löschen, in beide Richtungen."""
    await connect(hass, await family.add_access())
    await call(hass, "todo.add_item", TODO, item="Wäsche aufhängen", description="60 Grad", due_date="2026-12-31")
    [item] = await eventually(hass, lambda: family.all("i"))
    assert item == {
        "id": item["id"],
        "sort": item["sort"],
        "list": "haushalt",
        "text": "Wäsche aufhängen",
        "due": "2026-12-31",
        "note": "60 Grad",
    }
    assert hass.states.get(TODO).state == "1"

    await call(hass, "todo.update_item", TODO, item="Wäsche aufhängen", status="completed")
    done = await eventually(hass, lambda: (i := family.all("i")[0]).get("done") and i)
    assert done["doneBy"] == "home-assistant" and done["doneAt"]
    assert hass.states.get(TODO).state == "0"

    family.put("i:x", list="haushalt", text="Müll", due="2026-12-31T07:00", links=["https://example.org"])
    await eventually(hass, lambda: hass.states.get(TODO).state == "1")
    due = "2026-12-31T07:00:00" + dt_util.parse_datetime("2026-12-31T07:00:00").astimezone(
        dt_util.get_default_time_zone()
    ).strftime("%z")
    assert due[:19] in [i["due"][:19] for i in await items(hass) if i["summary"] == "Müll"]
    # Was Home Assistant nicht kennt, bleibt beim Ändern erhalten.
    await call(hass, "todo.update_item", TODO, item="Müll", rename="Papiertonne", due_datetime="2027-01-02 08:30:00")
    changed = await eventually(hass, lambda: (i := family.get("i:x"))["text"] == "Papiertonne" and i)
    assert changed["due"] == "2027-01-02T08:30" and changed["links"]

    await call(hass, "todo.remove_item", TODO, item=["Papiertonne", "Wäsche aufhängen"])
    await eventually(hass, lambda: not family.all("i"))
    assert {p["text"] for p in family.all("p")} == {"Papiertonne", "Wäsche aufhängen"}

    family.put("l:neu", name="Schule", child="mia")
    await eventually(hass, lambda: hass.states.get("todo.tarno_link_schule_mia"))
    family.family.change({"l:neu": None})
    await eventually(hass, lambda: not hass.states.get("todo.tarno_link_schule_mia"))

    # Eine Merkliste ist keine To-do-Liste.
    family.put("l:ideen", name="Ideen")
    await eventually(hass, lambda: hass.states.get("todo.tarno_link_ideen"))
    family.put("l:ideen", name="Ideen", memo=True)
    await eventually(hass, lambda: not hass.states.get("todo.tarno_link_ideen"))

    with pytest.raises(ServiceValidationError):
        await call(hass, "todo.add_item", TODO, item="x", description="x" * 50_000)


async def test_repeated_and_paused(hass: HomeAssistant, family: Family) -> None:
    """Wiederholtes rückt weiter, Pausiertes ist nicht offen."""
    repeat = {"unit": "day", "every": 1}
    family.put("i:a", list="haushalt", text="Spülmaschine", due="2020-01-01", repeat=repeat)
    family.put("i:b", list="haushalt", text="Rasen", due="2020-01-01", repeat=repeat, pause={"from": "2020-01-01"})
    await connect(hass, await family.add_access())
    await eventually(hass, lambda: hass.states.get(TODO).state == "1")
    await call(hass, "todo.update_item", TODO, item="Spülmaschine", status="completed")
    following = await eventually(hass, lambda: family.get("i:a~1"))
    assert following["due"] == dt_util.now().date().isoformat()
    assert family.family.records["i:a~1"].modified == 0
    assert hass.states.get(TODO).state == "1"
    # Der offene ist gemeint, nicht der gleichnamige erledigte.
    await call(hass, "todo.update_item", TODO, item="Spülmaschine", status="completed")
    await eventually(hass, lambda: family.get("i:a~2"))


async def test_voice(hass: HomeAssistant, family: Family) -> None:
    """Abhaken per Sprache lässt Notiz und Wiederholung heil."""
    repeat = {"unit": "day", "every": 1}
    family.put("i:a", list="haushalt", text="Filter", due="2020-01-01", repeat=repeat, note="oben")
    await connect(hass, await family.add_access())
    assert await async_setup_component(hass, "homeassistant", {})
    await async_setup_intents(hass)
    async_expose_entity(hass, "conversation", TODO, True)
    slots = {"item": {"value": "Filter"}, "name": {"value": "Tarno Link Haushalt"}}
    await intent.async_handle(hass, "test", "HassListCompleteItem", slots, assistant="conversation")
    assert (await eventually(hass, lambda: family.get("i:a~1")))["note"] == "oben"


async def test_older_change_loses_everywhere(hass: HomeAssistant, family: Family) -> None:
    """Kommt ein älterer Stand nach, schickt Home Assistant den neueren sofort noch einmal."""
    family.put("i:a", list="haushalt", text="Alt")
    entry = await connect(hass, await family.add_access())
    await call(hass, "todo.update_item", TODO, item="Alt", rename="Neu")
    await eventually(hass, lambda: family.get("i:a")["text"] == "Neu")
    newest = family.family.records["i:a"].modified
    vault = entry.runtime_data._vaults["family"]
    await eventually(hass, lambda: not vault.records["i:a"].pending)
    family.family.records["i:a"] = Record(newest - 1, {"id": "a", "sort": 1, "list": "haushalt", "text": "Alt"}, True)
    family.family._changed.set()
    await eventually(hass, lambda: family.get("i:a")["text"] == "Neu")


async def test_failed_start_leaves_nothing(
    hass: HomeAssistant, family: Family, hass_storage: dict[str, Any], monkeypatch: pytest.MonkeyPatch
) -> None:
    """Bricht der erste Abgleich ab, bleiben keine Daten zurück."""
    monkeypatch.setattr("custom_components.tarno_link.hub.FIRST_SYNC_TIMEOUT", 0.3)
    monkeypatch.setattr("custom_components.tarno_link.hub.SAVE_LATER", 0)
    entry = MockConfigEntry(
        domain=DOMAIN,
        unique_id="x",
        # Den Bereich der Eltern gibt der Server diesem Zugang nicht.
        data={CONF_LINK: await family.add_access(), CONF_CODES: {"family": FAMILY, "parents": PARENTS}},
    )
    entry.add_to_hass(hass)
    assert not await hass.config_entries.async_setup(entry.entry_id)
    await asyncio.sleep(0.3)
    await hass.async_block_till_done()
    assert f"{DOMAIN}.{entry.entry_id}" not in hass_storage


async def test_unexpected_error_is_retried(
    hass: HomeAssistant, family: Family, monkeypatch: pytest.MonkeyPatch, caplog: pytest.LogCaptureFixture
) -> None:
    """Ein Fehler, mit dem niemand rechnet, beendet den Abgleich nicht."""
    entry = await connect(hass, await family.add_access())
    vault = entry.runtime_data._vaults["family"]
    receive = vault._receive

    async def broken(_: bytes) -> None:
        monkeypatch.setattr(vault, "_receive", receive)
        raise RuntimeError("kaputt")

    monkeypatch.setattr(vault, "_receive", broken)
    family.put("i:a", list="haushalt", text="Trotzdem")
    await eventually(hass, lambda: hass.states.get(TODO).state == "1")
    assert "kaputt" in caplog.text
    caplog.clear()


async def test_offline(hass: HomeAssistant, family: Family, server: Server) -> None:
    """Ohne Server geht nichts verloren, auch nicht über einen Neustart von Home Assistant hinweg."""
    entry = await connect(hass, await family.add_access())
    await server.stop()
    await call(hass, "todo.add_item", TODO, item="Waschmaschine leeren")
    assert await hass.config_entries.async_reload(entry.entry_id)
    await call(hass, "todo.add_item", TODO, item="Trockner leeren")
    assert hass.states.get(TODO).state == "2"
    await server.start()
    await eventually(hass, lambda: len(family.all("i")) == 2)


async def test_revoked(hass: HomeAssistant, family: Family) -> None:
    """Zieht ein Elternteil den Zugang zurück, fragt Home Assistant nach einem neuen."""
    entry = await connect(hass, await family.add_access())
    await family.remove_accesses()
    [flow] = await eventually(hass, lambda: hass.config_entries.flow.async_progress())
    assert flow["context"]["source"] == SOURCE_REAUTH
    await call(hass, "todo.add_item", TODO, item="Wartet")
    link = await family.add_access("SEC0ND0000000000000000000")
    result = await hass.config_entries.flow.async_configure(flow["flow_id"], {CONF_LINK: link})
    assert result["reason"] == "reauth_successful"
    await eventually(hass, lambda: family.all("i"))
    assert entry.state is ConfigEntryState.LOADED


async def test_calendar(hass: HomeAssistant, family: Family, hass_ws_client: WebSocketGenerator) -> None:
    """Termine anlegen, ansehen, einzelne Wiederholungen ändern und löschen."""
    await connect(hass, await family.add_access())
    now = dt_util.now().replace(second=0, microsecond=0)
    start = now - timedelta(minutes=5)
    await call(
        hass,
        "calendar.create_event",
        "calendar.tarno_link_mia",
        summary="Turnen",
        start_date_time=start.isoformat(),
        end_date_time=(now + timedelta(hours=1)).isoformat(),
        location="Halle",
    )
    [event] = await eventually(hass, lambda: family.all("e"))
    assert event["children"] == ["mia"] and event["location"] == "Halle"
    assert event["by"] == "home-assistant"
    assert event["start"] == start.strftime("%Y-%m-%dT%H:%M")
    assert hass.states.get("calendar.tarno_link_mia").state == "on"
    assert hass.states.get(CALENDAR).attributes["message"] == "Turnen"
    assert hass.states.get("calendar.tarno_link_anna").state == "off"

    family.family.change({f"e:{event['id']}": None})
    family.put("e:w", title="Müll", start="2027-01-04", end="2027-01-04", repeat="weekly")
    await eventually(hass, lambda: hass.states.get(CALENDAR).attributes.get("message") == "Müll")

    async def days() -> list[tuple[str, str]]:
        found = await call(
            hass,
            "calendar.get_events",
            CALENDAR,
            start_date_time="2027-01-01 00:00:00",
            end_date_time="2027-02-01 00:00:00",
        )
        return [(e["start"], e["end"]) for e in found[CALENDAR]["events"]]

    assert await days() == [
        ("2027-01-04", "2027-01-05"),
        ("2027-01-11", "2027-01-12"),
        ("2027-01-18", "2027-01-19"),
        ("2027-01-25", "2027-01-26"),
    ]
    client = await hass_ws_client(hass)

    async def send(kind: str, **data: Any) -> dict[str, Any]:
        await client.send_json_auto_id({"type": f"calendar/event/{kind}", "entity_id": CALENDAR, **data})
        return await client.receive_json()

    assert (await send("delete", uid="w", recurrence_id="20270111", recurrence_range=""))["success"]
    moved = {"summary": "Müll", "dtstart": "2027-01-19", "dtend": "2027-01-20", "rrule": "FREQ=WEEKLY"}
    assert (await send("update", uid="w", recurrence_id="20270118", recurrence_range="", event=moved))["success"]
    assert [first for first, _ in await days()] == ["2027-01-04", "2027-01-19", "2027-01-25"]
    assert (await send("delete", uid="w", recurrence_id="20270125", recurrence_range="THISANDFUTURE"))["success"]
    assert [first for first, _ in await days()] == ["2027-01-04", "2027-01-19"]
    await eventually(hass, lambda: (family.get("e:w") or {}).get("until") == "2027-01-24")

    # Gelöschte Tage bleiben auch nach dem Aufteilen der Reihe gelöscht.
    family.put("e:t", title="Sport", start="2027-01-05", end="2027-01-05", repeat="weekly", skip=["2027-01-26"])
    await eventually(hass, lambda: hass.states.get(CALENDAR).attributes["message"] == "Müll" and family.get("e:t"))
    await asyncio.sleep(0.2)
    later = {"summary": "Turnen", "dtstart": "2027-01-12", "dtend": "2027-01-13", "rrule": "FREQ=WEEKLY"}
    assert (await send("update", uid="t", recurrence_id="20270112", recurrence_range="THISANDFUTURE", event=later))[
        "success"
    ]
    assert "2027-01-26" not in [first for first, _ in await days()]

    rule = {**moved, "rrule": "FREQ=MONTHLY;BYDAY=3TU"}
    assert not (await send("create", event=rule))["success"]


async def test_birthdays(hass: HomeAssistant, family: Family, hass_ws_client: WebSocketGenerator) -> None:
    """Geburtstage stehen im Kalender und lassen sich dort nicht ändern."""
    family.put("k:mia", name="Mia", color=0, birthday="2021-05-05")
    await connect(hass, await family.add_access())
    entity = "calendar.tarno_link_mia"
    await eventually(hass, lambda: hass.states.get(entity).attributes.get("message", "").startswith("Mia wird "))
    for calendar in (entity, CALENDAR):
        found = await call(
            hass,
            "calendar.get_events",
            calendar,
            start_date_time="2027-01-01 00:00:00",
            end_date_time="2028-12-31 00:00:00",
        )
        events = [(e["start"], e["end"], e["summary"]) for e in found[calendar]["events"]]
        assert events == [("2027-05-05", "2027-05-06", "Mia wird 6"), ("2028-05-05", "2028-05-06", "Mia wird 7")]
    client = await hass_ws_client(hass)
    await client.send_json_auto_id({"type": "calendar/event/delete", "entity_id": CALENDAR, "uid": "birthday:mia"})
    assert not (await client.receive_json())["success"]
    assert family.get("k:mia")


async def test_examples_in_the_readme(hass: HomeAssistant, family: Family) -> None:
    """Die Automationen aus dem README laufen so, wie sie dort stehen."""
    await connect(hass, await family.add_access())
    await eventually(hass, lambda: hass.states.get(TODO))
    washing, rubbish = re.findall(r"```yaml\n(.*?)```", (ROOT / "README.md").read_text(), re.DOTALL)
    hass.states.async_set("sensor.waschmaschine_leistung", "2000")
    assert await async_setup_component(
        hass, "automation", {"automation": [parse_yaml(washing), parse_yaml(rubbish)]}
    )
    assert len(hass.states.async_entity_ids("automation")) == 2
    assert not [s for s in hass.states.async_all("automation") if s.state != "on"]
    hass.states.async_set("sensor.waschmaschine_leistung", "2")
    await hass.async_block_till_done()
    async_fire_time_changed(hass, dt_util.utcnow() + timedelta(minutes=6))
    [item] = await eventually(hass, lambda: family.all("i"))
    assert (item["text"], item["due"]) == ("Wäsche aufhängen", dt_util.now().date().isoformat())

    actions = await async_validate_actions_config(hass, cv.SCRIPT_SCHEMA(parse_yaml(rubbish)["actions"]))
    script = Script(hass, actions, "Müll", "automation")
    await script.async_run({"trigger": {"calendar_event": {"summary": "Biotonne"}}}, Context())
    await eventually(hass, lambda: "Biotonne rausbringen" in {i["text"] for i in family.all("i")})
