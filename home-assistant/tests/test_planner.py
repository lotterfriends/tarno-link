"""Regeln, die mit der App übereinstimmen müssen (app/test/item_repeat_test.dart, calendar_test.dart)."""

import json
from datetime import date, datetime
from pathlib import Path
from zoneinfo import ZoneInfo

import pytest

from custom_components.tarno_link.crypto import AccessKeys, VaultKeys, _decode_server_key
from custom_components.tarno_link.link import parse_link
from custom_components.tarno_link.planner import (
    Planner,
    UnsupportedRule,
    from_rule,
    next_due,
    occurrences,
    readable,
    to_rule,
)

NOW = datetime(2026, 12, 30, 12, tzinfo=ZoneInfo("Europe/Berlin"))


def test_versions_match() -> None:
    """HACS nimmt die Version des Releases, Home Assistant die aus dem Manifest."""
    root = Path(__file__).parents[2]
    version = json.loads((root / "custom_components/tarno_link/manifest.json").read_text())["version"]
    assert f"\nversion: {version}+" in (root / "app/pubspec.yaml").read_text()


def test_keys_match_the_app() -> None:
    """Prüfwerte aus docs/SYNC.md, dieselben prüft app/test/sync_test.dart."""
    keys = VaultKeys("0123456789ABCDEFGHJKMNPQR")
    assert keys.vault_id.hex() == "eee360db3a90b4b384dc294ac7a6d255"
    assert keys.record_key("l:supermarkt").hex() == "1fcd9343accddbae289cd6b0b1087bef"
    assert AccessKeys("0123456789ABCDEFGHJKMNPQR").access_id.hex() == "0c1e94e5c5e9660f4f2164cd3fdee8fe"


def test_link() -> None:
    """Der Link aus der App, auch mit Unterordner und Server-Schlüssel."""
    link = parse_link(" https://example.org/#zugang=01234-56789-ABCDE-FGHJK-MNPQR\n")
    assert (link.websocket, link.code) == ("wss://example.org/sync", "0123456789ABCDEFGHJKMNPQR")
    key = "0000-0000-0000-0000-0000-0000-0000-0000-0000-0000-0000-0000-000G"
    link = parse_link(f"http://example.org:81/app/#zugang=01234-56789-ABCDE-FGHJK-MNPQR&server={key}")
    assert link.websocket == "ws://example.org:81/app/sync"
    assert link.server_key and _decode_server_key(link.server_key) == bytes(31) + b"\x01"
    for bad in ("", "https://example.org", "https://example.org/#einladung=01234", "example.org/#zugang=1"):
        with pytest.raises(ValueError):
            parse_link(bad)


@pytest.mark.parametrize(
    ("repeat", "due", "today", "expected"),
    [
        ({"unit": "day", "every": 3}, date(2026, 12, 20), date(2026, 12, 30), date(2027, 1, 1)),
        ({"unit": "week", "every": 2, "days": [1, 3]}, date(2026, 12, 28), date(2026, 12, 28), date(2026, 12, 30)),
        ({"unit": "week", "every": 2, "days": [1, 3]}, date(2026, 12, 30), date(2026, 12, 30), date(2027, 1, 11)),
        ({"unit": "month", "every": 1, "day": 31}, date(2027, 1, 31), date(2027, 1, 31), date(2027, 2, 28)),
        ({"unit": "month", "every": 1, "day": 31}, date(2027, 2, 28), date(2027, 2, 28), date(2027, 3, 31)),
        ({"unit": "year", "every": 1, "day": 29}, date(2028, 2, 29), date(2028, 2, 29), date(2029, 2, 28)),
    ],
)
def test_next_due(repeat: dict, due: date, today: date, expected: date) -> None:
    """Nächster Termin eines wiederholten Eintrags."""
    assert next_due(repeat, due, today) == expected


def test_checking_a_repeated_item_and_back() -> None:
    """Abhaken legt den nächsten an, Aufhaken nimmt ihn zurück."""
    item = {
        "id": "a",
        "sort": 1,
        "list": "l",
        "text": "Müll",
        "due": "2026-12-29T18:00",
        "repeat": {"unit": "week", "every": 1, "days": [2]},
    }
    planner = Planner({"i:a": item})
    planner.set_done(item, True, NOW)
    done, following = planner.get("i", "a"), planner.get("i", "a~1")
    assert done and "repeat" not in done and done["next"] == "a~1" and done["doneBy"] == "home-assistant"
    assert following == item | {"id": "a~1", "due": "2027-01-05T18:00"}
    planner.set_done(done, False, NOW)
    assert planner.get("i", "a") == item and planner.get("i", "a~1") is None


def test_follow_up_starts_with_open_steps() -> None:
    steps = [{"id": "x", "text": "Filter", "done": True}, {"id": "y", "text": "Salz"}]
    item = {"id": "a", "sort": 1, "list": "l", "text": "Pflege", "due": "2026-12-30"}
    item |= {"repeat": {"unit": "week", "every": 1, "days": [3]}, "steps": steps}
    planner = Planner({"l:l": {"id": "l", "name": "Haus"}, "i:a": item})
    planner.set_done(item, True, NOW)
    assert planner.get("i", "a")["steps"] == steps
    assert planner.get("i", "a~1")["steps"] == [{"id": "x", "text": "Filter"}, {"id": "y", "text": "Salz"}]
    planner.set_done(planner.get("i", "a"), False, NOW)
    assert planner.get("i", "a") == item and planner.get("i", "a~1") is None


def test_changed_follow_up_stays() -> None:
    """Was jemand am nächsten Eintrag geändert hat, geht beim Aufhaken nicht verloren."""
    item = {"id": "a", "list": "l", "text": "x", "due": "2026-12-30", "repeat": {"unit": "day", "every": 1}}
    planner = Planner({"i:a": item})
    planner.set_done(item, True, NOW)
    planner.changes["i:a~1"] |= {"note": "neu"}
    planner.set_done(planner.get("i", "a"), False, NOW)
    assert planner.get("i", "a~1") and "repeat" not in planner.get("i", "a")


def test_deleting_remembers_and_drops_images() -> None:
    """Gelöschtes wird vorgeschlagen, seine Bilder verschwinden mit dem letzten Eintrag der Reihe."""
    records = {
        "i:a": {"id": "a", "sort": 5, "list": "l", "text": "Milch  1 l"},
        "i:a~1": {"id": "a~1", "sort": 5, "list": "l", "text": "Milch 1 l"},
        "b:x.0": {"id": "x.0", "list": "l", "item": "a"},
    }
    planner = Planner(records)
    planner.delete_item(records["i:a"])
    assert "b:x.0" not in planner.changes
    planner.delete_item(records["i:a~1"])
    assert planner.changes["b:x.0"] is None
    past = {"id": "l:milch 1 l", "sort": 5, "list": "l", "text": "Milch 1 l", "count": 2}
    assert planner.changes["p:l:milch 1 l"] == past


def test_moved_items() -> None:
    """Die Reihenfolge aus der App gilt, und der Platz verschwindet mit dem Eintrag."""
    records = {
        "i:a": {"id": "a", "sort": 1, "list": "l", "text": "A"},
        "i:b~1": {"id": "b~1", "sort": 2, "list": "l", "text": "B"},
        "y:b": {"id": "b", "sort": 0, "list": "l"},
    }
    assert readable("y:b", records["y:b"])
    planner = Planner(records)
    assert [item["text"] for item in planner.items("l")] == ["B", "A"]
    planner.delete_item(records["i:b~1"])
    assert planner.changes["y:b"] is None

    # Ein eigener Platz geht dem der Reihe vor.
    planner = Planner(records | {"y:b~1": {"id": "b~1", "sort": 3, "list": "l"}})
    assert [item["text"] for item in planner.items("l")] == ["A", "B"]
    planner.delete_item(records["i:b~1"])
    assert planner.changes["y:b~1"] is None


def test_occurrences() -> None:
    """Wiederholte Termine, auch mit Lücken und Ende."""
    event = {"id": "e", "title": "x", "start": "2026-10-31", "end": "2026-10-31", "repeat": "monthly"}
    days = [start for start, _ in occurrences(event, date(2026, 11, 1), date(2027, 2, 28))]
    assert days == [date(2026, 11, 30), date(2026, 12, 31), date(2027, 1, 31), date(2027, 2, 28)]
    event |= {"skip": ["2026-12-31"], "until": "2027-01-31"}
    assert len(list(occurrences(event, date(2026, 11, 1), date(2027, 2, 28)))) == 2
    late = {"id": "e", "title": "x", "start": "2020-01-01T22:00", "end": "2020-01-02T02:00", "repeat": "daily"}
    found = list(occurrences(late, date(2026, 12, 30), date(2026, 12, 30)))
    assert found[0] == (datetime(2026, 12, 29, 22), datetime(2026, 12, 30, 2)) and len(found) == 2


@pytest.mark.parametrize(
    ("interval", "start", "last", "expected"),
    [
        ({"unit": "day", "every": 2}, "2027-01-01", "2027-01-06", ["01-01", "01-03", "01-05"]),
        ({"unit": "week", "every": 5}, "2027-01-04", "2027-03-20", ["01-04", "02-08", "03-15"]),
        ({"unit": "month", "every": 3}, "2027-01-31", "2027-08-01", ["01-31", "04-30", "07-31"]),
        (
            {"unit": "week", "every": 2, "days": [1, 3]},
            *("2027-01-06", "2027-02-01"),
            ["01-06", "01-18", "01-20", "02-01"],
        ),
        ({"unit": "week", "every": 1, "days": [1, 3]}, "2027-01-05", "2027-01-11", ["01-05", "01-06", "01-11"]),
        ({"unit": "moon", "every": 1}, "2027-01-05", "2027-01-11", ["01-05"]),
    ],
)
def test_custom_intervals(interval: dict, start: str, last: str, expected: list[str]) -> None:
    """Eigene Abstände, wie in der App."""
    event = {"id": "e", "title": "x", "start": start, "end": start, "interval": interval}
    assert readable("e:e", event)
    found = [begin for begin, _ in occurrences(event, date(2027, 1, 1), date.fromisoformat(last))]
    assert [f"{begin:%m-%d}" for begin in found] == expected
    # Weit nach dem Beginn fehlt nichts.
    late = [begin for begin, _ in occurrences(event, date(2036, 1, 1), date(2037, 1, 1))]
    every = [begin for begin, _ in occurrences(event, date(2027, 1, 1), date(2037, 1, 1))]
    assert late == [begin for begin in every if begin >= date(2036, 1, 1)]


def test_rules() -> None:
    """RRULE hin und zurück."""
    start = datetime(2026, 12, 30, 15)
    for rule in (
        *("FREQ=DAILY", "FREQ=WEEKLY;INTERVAL=2;UNTIL=20270131T235959", "FREQ=YEARLY"),
        *("FREQ=DAILY;INTERVAL=2", "FREQ=WEEKLY;INTERVAL=5", "FREQ=MONTHLY;INTERVAL=3", "FREQ=WEEKLY;BYDAY=MO,WE"),
    ):
        content = from_rule(rule, start, NOW.tzinfo)
        assert to_rule({"start": "2026-12-30T15:00"} | content) == rule
    assert from_rule("FREQ=WEEKLY;BYDAY=WE;COUNT=3", start, NOW.tzinfo) == {"repeat": "weekly", "until": "2027-01-13"}
    content = from_rule("FREQ=WEEKLY;BYDAY=WE,MO;COUNT=4;WKST=SU", start, NOW.tzinfo)
    assert content == {"interval": {"unit": "week", "every": 1, "days": [1, 3]}, "until": "2027-01-11"}
    # Beginn an einem anderen Wochentag: Was die App so anlegt, muss sich auch ändern lassen.
    assert from_rule("FREQ=WEEKLY;BYDAY=MO,TH", start, NOW.tzinfo) == {
        "interval": {"unit": "week", "every": 1, "days": [1, 4]}
    }
    # Ende in UTC: 00:30 Uhr am 31. gehört noch dazu, eine Stunde vorher nicht mehr.
    for hour, last in (("23", "2026-12-31"), ("22", "2026-12-30")):
        rule = f"FREQ=DAILY;UNTIL=20261230T{hour}3000Z"
        assert from_rule(rule, datetime(2026, 12, 1, 0, 30), NOW.tzinfo)["until"] == last
    for rule in (
        *("FREQ=WEEKLY;BYDAY=MO", "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE;WKST=SU"),
        *("FREQ=DAILY;INTERVAL=100", "FREQ=MONTHLY;BYDAY=1MO", "FREQ=HOURLY"),
    ):
        with pytest.raises(UnsupportedRule):
            from_rule(rule, start, NOW.tzinfo)


def test_unreadable() -> None:
    """Unbekannte Arten zählen nicht, Ungültiges fällt auf."""
    assert not readable("r:x", {"id": "x"})
    item = {"id": "x", "list": "l", "text": "a", "due": "2026-12-30"}
    assert readable("i:x", item | {"repeat": {"unit": "day", "every": 1}})
    # Wie in der App gilt eine unbekannte Wiederholung als keine.
    unknown = item | {"repeat": {"unit": "moon"}}
    assert readable("i:x", unknown)
    planner = Planner({"i:x": unknown})
    planner.set_done(unknown, True, NOW)
    assert list(planner.changes) == ["i:x"]
    with pytest.raises(OverflowError):
        readable("i:x", item | {"due": "9999-12-31", "repeat": {"unit": "day", "every": 1}})
    for bad in ({"due": "morgen"}, {"id": "y"}, {"text": None}):
        with pytest.raises((ValueError, KeyError, TypeError)):
            readable("i:x", item | bad)


def test_birthdays() -> None:
    """Wie `birthdays` in der App: jede Person einmal, ein verknüpftes Konto zählt als das Kind."""
    planner = Planner(
        {
            "k:mia": {"id": "mia", "name": "Mia", "birthday": "2024-02-29"},
            "m:a": {"id": "a", "name": "Anna", "birthday": "1990-07-01"},
            "m:m": {"id": "m", "name": "Konto", "child": "mia", "childRole": True, "birthday": "2000-01-01"},
            "m:x": {"id": "x", "name": "Weg", "removed": True, "birthday": "2000-01-01"},
            "m:o": {"id": "o", "name": "Ohne"},
        }
    )
    assert sorted(event["id"] for event in planner.birthdays()) == ["birthday:a", "birthday:mia"]
    [mia] = planner.birthdays("mia")
    found = [start for start, _ in occurrences(mia, date(2023, 1, 1), date(2026, 12, 31))]
    assert found == [date(2024, 2, 29), date(2025, 2, 28), date(2026, 2, 28)]
    with pytest.raises(ValueError):
        readable("k:mia", {"id": "mia", "name": "Mia", "birthday": "gestern"})
