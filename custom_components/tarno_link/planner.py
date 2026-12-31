"""Die Daten der Familie und ihre Regeln, beschrieben in docs/SYNC.md. Entspricht `AppData` in app/lib/models.dart.

Ein Datensatz heißt `<Art>:<ID>`. Zeiten sind Ortszeiten ohne Zeitzone: `date`, wenn sie ganztägig sind, sonst
`datetime`.
"""

import calendar
import re
import secrets
import time
from collections.abc import Iterator, Mapping
from datetime import UTC, date, datetime, timedelta, tzinfo
from itertools import count, islice
from typing import Any

type Value = dict[str, Any]
type Wall = date | datetime

# Steht statt eines Kontos an allem, was Home Assistant abgehakt oder eingetragen hat (app/lib/activity.dart).
BY = "home-assistant"

# So beginnt die ID eines Geburtstags (app/lib/calendar.dart).
BIRTHDAY = "birthday:"

# Längeres schlägt die App nicht vor (`PastItem.maxLength`).
MAX_SUGGESTION = 100

ITEM_FIELDS = (
    *("id", "sort", "list", "text", "done", "doneBy", "guest", "doneAt", "due", "repeat", "pause", "next", "note"),
    *("links", "store", "price", "until", "tag", "people", "steps"),
)

# Arten, die gebraucht werden, mit den Feldern, die sie nie weglassen. Von Bildern zählt nur, wozu sie gehören.
KINDS = {
    "l": ("id", "name"),
    "i": ("id", "list", "text"),
    "p": ("id", "list", "text"),
    "e": ("id", "title", "start", "end"),
    "k": ("id", "name"),
    "m": ("id", "name"),
    "b": ("id", "list", "item"),
    "y": ("id", "list"),
}


class UnsupportedRule(ValueError):
    """Tarno Link kennt diese Wiederholung nicht."""


def readable(name: str, value: Any) -> bool:
    """Wird der Datensatz gebraucht? ValueError oder Ähnliches, wenn sein Inhalt ungültig ist."""
    kind, _, record_id = name.partition(":")
    if kind not in KINDS:
        return False
    if any(not isinstance(value[field], str) for field in KINDS[kind]) or value["id"] != record_id:
        raise ValueError(name)
    if kind == "i" and "due" in value:
        parse_wall(value["due"])
        if _repeats(value):
            next_due(value["repeat"], parse_wall(value["due"]), date.min)
        if "pause" in value:
            is_paused(value, date.min)
    if kind in "km" and "birthday" in value:
        parse_day(value["birthday"])
    if kind == "e":
        next(event_starts(value))
        if "until" in value:
            parse_day(value["until"])
    return True


def slim(name: str, value: Value | None) -> Value | None:
    """Ohne Bilder, die niemand braucht. Betrifft nur Arten, die die Integration nie schreibt."""
    if value and name[0] in "kmb":
        return {key: content for key, content in value.items() if key not in ("photo", "data")}
    return value


# ---------------------------------------------------------------------------
# Zeiten


def parse_wall(text: str) -> Wall:
    """Liest `yyyy-MM-dd` oder `yyyy-MM-ddTHH:mm`."""
    if not re.fullmatch(r"\d{4}-\d\d-\d\d(T\d\d:\d\d)?", text):
        raise ValueError(text)
    return datetime.fromisoformat(text) if "T" in text else date.fromisoformat(text)


def parse_day(text: str) -> date:
    """Liest einen Tag."""
    return day_of(parse_wall(text))


def format_wall(value: Wall) -> str:
    """Gegenstück zu `parse_wall`."""
    return value.strftime("%Y-%m-%dT%H:%M") if isinstance(value, datetime) else value.isoformat()


def day_of(value: Wall) -> date:
    """Der Tag, ohne Uhrzeit."""
    return value.date() if isinstance(value, datetime) else value


def _in_month[T: Wall](value: T, months: int, day: int) -> T:
    """So viele Monate später. Gibt es den Tag dort nicht, gilt der letzte."""
    year, month = divmod(value.year * 12 + value.month - 1 + months, 12)
    return value.replace(year=year, month=month + 1, day=min(day, calendar.monthrange(year, month + 1)[1]))


# ---------------------------------------------------------------------------
# Wiederholte Listeneinträge (app/lib/item_repeat.dart)


UNITS = ("day", "week", "month", "year")
MAX_EVERY = 99


def _repeats(item: Value) -> bool:
    """Wiederholt sich der Eintrag? Eine Einheit aus einer neueren App-Version zählt wie dort nicht."""
    return "repeat" in item and item["repeat"].get("unit") in UNITS


def _every(repeat: Value) -> int:
    return min(MAX_EVERY, max(1, int(repeat.get("every", 1))))


def _after[T: Wall](repeat: Value, due: T) -> T:
    every = _every(repeat)
    match repeat["unit"]:
        case "day":
            return due + timedelta(days=every)
        case "week":
            days = sorted(repeat.get("days") or [due.isoweekday()])
            later = next((day for day in days if day > due.isoweekday()), days[0] + 7 * every)
            return due + timedelta(days=later - due.isoweekday())
        case "month" | "year" as unit:
            day = min(31, max(1, repeat.get("day") or due.day))
            return _in_month(due, every * (12 if unit == "year" else 1), day)
    raise ValueError(repeat["unit"])


def next_due[T: Wall](repeat: Value, due: T, today: date) -> T:
    """Der Termin nach `due`, aber keiner vor heute."""
    due = _after(repeat, due)
    while day_of(due) < today:
        due = _after(repeat, due)
    return due


def _starting_at(repeat: Value, due: Wall) -> Value:
    """Angepasst an einen von Hand gewählten Termin."""
    repeat = dict(repeat)
    if repeat["unit"] == "week" and len(repeat.get("days", ())) < 2:
        repeat["days"] = [due.isoweekday()]
    elif repeat["unit"] in ("month", "year"):
        repeat["day"] = due.day
    return repeat


def is_paused(item: Value, today: date) -> bool:
    """Ruht die Wiederholung heute?"""
    if not (pause := item.get("pause")):
        return False
    return "until" not in pause or parse_day(pause["until"]) > today


# ---------------------------------------------------------------------------
# Listen


def new_id() -> str:
    """Neue ID, wie `newId` in der App."""
    return "".join(secrets.choice("0123456789abcdefghjkmnpqrstvwxyz") for _ in range(16))


def _now_ms() -> int:
    return int(time.time() * 1000)


def _ordered(item: Value) -> Value:
    """In der Reihenfolge der App: Bei gleichem Zeitstempel vergleichen die Geräte den Text."""
    known = {field: item[field] for field in ITEM_FIELDS if field in item}
    return known | item


def _without(value: Value, *fields: str) -> Value:
    return {key: content for key, content in value.items() if key not in fields}


def _series(item_id: str) -> str:
    return item_id.partition("~")[0]


class Planner:
    """Alle Datensätze zum Lesen. Änderungen sammeln sich in `changes` und gelten hier sofort."""

    def __init__(self, records: Mapping[str, Value]) -> None:
        """`records` bleibt unverändert."""
        self._records = records
        self.changes: dict[str, Value | None] = {}

    def get(self, kind: str, record_id: str | None) -> Value | None:
        """Ein Eintrag, None, wenn es ihn nicht gibt."""
        name = f"{kind}:{record_id}"
        return self.changes[name] if name in self.changes else self._records.get(name)

    def all(self, kind: str) -> list[Value]:
        """Alle einer Art, in der Reihenfolge der App."""
        names = {name: None for name in (*self._records, *self.changes) if name.startswith(f"{kind}:")}
        found = [value for name in names if (value := self.get(kind, name[2:])) is not None]
        return sorted(found, key=lambda value: (value.get("sort", 0), value["id"]))

    def _put(self, kind: str, value: Value) -> None:
        self.changes[f"{kind}:{value['id']}"] = value

    def _remove(self, kind: str, record_id: str) -> None:
        self.changes[f"{kind}:{record_id}"] = None

    # Personen

    def people(self) -> list[tuple[str, str]]:
        """Art (`k` oder `m`) und ID aller, die Termine haben können."""
        members = [m for m in self.all("m") if not m.get("removed")]
        return [
            *(("m", m["id"]) for m in members if not m.get("childRole")),
            *(("k", child["id"]) for child in self.all("k")),
            *(("m", m["id"]) for m in members if m.get("childRole") and not self.get("k", m.get("child"))),
        ]

    def person(self, record_id: str | None) -> Value | None:
        """Gehört ein Konto zu einem Kind, ist es das Kind."""
        member = self.get("m", record_id)
        linked = self.get("k", member.get("child")) if member else None
        return linked or self.get("k", record_id) or member

    # Listeneinträge

    def items(self, list_id: str) -> list[Value]:
        """Einträge einer Liste, wie angelegt oder zuletzt verschoben (`y`)."""

        def place(item: Value) -> tuple[int, str]:
            moved = self.get("y", item["id"]) or self.get("y", _series(item["id"])) or item
            return moved.get("sort", 0), item["id"]

        return sorted((item for item in self.all("i") if item["list"] == list_id), key=place)

    def add_item(self, list_id: str, text: str, due: Wall | None, note: str | None) -> None:
        """Neuer Eintrag."""
        item: Value = {"id": new_id(), "sort": _now_ms(), "list": list_id, "text": text}
        if due:
            item["due"] = format_wall(due)
        if note:
            item["note"] = note
        self._put("i", item)

    def edit_item(self, item: Value, text: str, due: Wall | None, note: str | None) -> Value:
        """Ändert Text, Termin und Notiz."""
        changed = _without(item, "note") | {"text": text} | ({"note": note} if note else {})
        if due is None:
            changed = _without(changed, "due", "repeat", "pause")
        elif format_wall(due) != item.get("due"):
            changed = _without(changed, "pause") | {"due": format_wall(due)}
            if _repeats(item):
                changed["repeat"] = _starting_at(item["repeat"], due)
        if changed != item:
            self._put("i", _ordered(changed))
        return changed

    def set_done(self, item: Value, done: bool, now: datetime) -> None:
        """Hakt ab oder wieder auf. `now` ist die Uhrzeit mit Zeitzone. Wie `AppData.setDone`."""
        if bool(item.get("done")) == done:
            return
        changed = _without(item, "done", "doneBy", "guest", "doneAt", "pause", "next")
        if not done:
            following = self.get("i", item.get("next"))
            if following and self._untouched(item, following, now):
                self._remove("i", following["id"])
                changed["repeat"] = following["repeat"]
            self._put("i", _ordered(changed))
            return
        repeat = _repeats(changed)
        changed.pop("repeat", None)
        changed |= {"done": True, "doneBy": BY, "doneAt": int(now.timestamp() * 1000)}
        if repeat and "due" in item:
            series, _, number = item["id"].partition("~")
            count = int(number) + 1 if number.isdecimal() else 1
            while (self.get("i", f"{series}~{count}") or {}).get("done"):
                count += 1
            changed["next"] = f"{series}~{count}"
            if not self.get("i", changed["next"]):
                self._put("i", self._following(item, changed["next"], now.date()))
        self._put("i", _ordered(changed))

    @staticmethod
    def _following(item: Value, item_id: str, today: date) -> Value:
        due = next_due(item["repeat"], parse_wall(item["due"]), today)
        following = _without(item, "pause", "until") | {"id": item_id, "due": format_wall(due)}
        if "steps" in item:
            following["steps"] = [_without(step, "done") for step in item["steps"]]
        return following

    def _untouched(self, item: Value, following: Value, now: datetime) -> bool:
        """Ist der nächste Eintrag noch so, wie er beim Abhaken entstanden ist?"""
        if following.get("done") or not _repeats(following) or "due" not in item or "doneAt" not in item:
            return False
        before = _without(item, "done", "doneBy", "guest", "doneAt", "pause", "next") | {"repeat": following["repeat"]}
        checked = datetime.fromtimestamp(item["doneAt"] / 1000, now.tzinfo).date()
        return self._following(before, following["id"], checked) == following

    def delete_item(self, item: Value) -> None:
        """Löscht einen Eintrag samt Bildern und Platz und merkt ihn für die Vorschläge."""
        self._remember(item)
        series = _series(item["id"])
        siblings = (i for i in self.items(item["list"]) if i["id"] != item["id"])
        if not any(_series(i["id"]) == series for i in siblings):
            for image in self.all("b"):
                if image["item"] == series and image["list"] == item["list"]:
                    self._remove("b", image["id"])
            if self.get("y", series):
                self._remove("y", series)
        if item["id"] != series and self.get("y", item["id"]):
            self._remove("y", item["id"])
        self._remove("i", item["id"])

    def _remember(self, item: Value) -> None:
        key = re.sub(r"\s+", " ", item["text"].strip().lower())
        if len(key) > MAX_SUGGESTION:
            return
        sort = item.get("sort", 0)
        old = self.get("p", f"{item['list']}:{key}") or {}
        if old and sort <= old.get("hidden", 0):
            return
        newer = not old or sort >= old.get("sort", 0)
        past = {
            "id": f"{item['list']}:{key}",
            "sort": sort if newer else old["sort"],
            "list": item["list"],
            "text": item["text"] if newer else old["text"],
            "count": (old.get("count", 1) if old else 0) + 1,
        }
        if hidden := old.get("hidden"):
            past["hidden"] = hidden
        self._put("p", past)

    # Termine

    def events(self, person: str | None = None) -> list[Value]:
        """Termine, auf Wunsch nur die einer Person."""
        if person is None:
            return self.all("e")
        return [event for event in self.all("e") if person in self.people_of(event)]

    def birthdays(self, person: str | None = None) -> list[Value]:
        """Geburtstage aller oder einer Person, in der Form jährlicher Termine. Sie stehen in keinem Datensatz."""
        found = {}
        for _, record_id in self.people():
            if (who := self.person(record_id)) and "birthday" in who and person in (None, who["id"]):
                day = format_wall(parse_day(who["birthday"]))
                event = {"id": BIRTHDAY + who["id"], "title": who["name"], "start": day, "end": day}
                found[who["id"]] = event | {"repeat": "yearly"}
        return list(found.values())

    def people_of(self, event: Value) -> set[str]:
        """IDs der Beteiligten."""
        ids = (*event.get("parents", ()), *event.get("children", ()))
        return {person["id"] for i in ids if (person := self.person(i))}

    def add_event(self, content: Value, person: str | None = None, like: Value | None = None) -> None:
        """Neuer Termin, für die Familie, eine Person oder dieselben Personen wie `like`."""
        event = {"id": new_id(), "sort": _now_ms()} | content
        if like:
            # Ohne `by`: Eine aufgeteilte Reihe soll niemandem als neuer Termin gemeldet werden.
            event |= {field: like[field] for field in ("children", "parents") if field in like}
        else:
            event["by"] = BY
            if person:
                event["children" if self.get("k", person) else "parents"] = [person]
        self._put("e", event)

    def edit_event(self, event: Value, content: Value) -> None:
        """Ersetzt alles außer den Personen. Gelöschte Wiederholungen bleiben gelöscht."""
        kept = {field: event[field] for field in ("id", "sort", "children", "parents", "by") if field in event}
        if event_repeat(content) and "skip" in event:
            kept["skip"] = event["skip"]
        self._put("e", kept | content)

    def skip_event(self, event: Value, day: date) -> None:
        """Löscht eine Wiederholung."""
        self._put("e", event | {"skip": [*event.get("skip", ()), day.isoformat()]})

    def end_event(self, event: Value, day: date) -> None:
        """Löscht die Wiederholungen ab diesem Tag."""
        if day <= day_of(span(event)[0]):
            self.delete_event(event)
        else:
            self._put("e", event | {"until": (day - timedelta(days=1)).isoformat()})

    def delete_event(self, event: Value) -> None:
        """Löscht einen Termin mit allen Wiederholungen."""
        self._remove("e", event["id"])


# ---------------------------------------------------------------------------
# Wiederholte Termine (app/lib/calendar.dart)


def span(event: Value) -> tuple[Wall, Wall]:
    """Beginn und Ende. Ganztägig ist das Ende der letzte Tag."""
    start, end = parse_wall(event["start"]), parse_wall(event["end"])
    if type(start) is not type(end) or end < start:
        raise ValueError("end")
    return start, end


# Wiederholungen mit einem Namen in `repeat`; alle anderen stehen in `interval`.
REPEATS: dict[str, Value] = {
    "daily": {"unit": "day", "every": 1},
    "weekly": {"unit": "week", "every": 1},
    "biweekly": {"unit": "week", "every": 2},
    "monthly": {"unit": "month", "every": 1},
    "yearly": {"unit": "year", "every": 1},
}
REPEAT_FIELDS = ("repeat", "interval", "until")
# So viele Tage dauert eine Einheit höchstens.
UNIT_DAYS = {"day": 1, "week": 7, "month": 31, "year": 366}


def event_repeat(event: Value) -> Value | None:
    """Wiederholung mit `unit`, `every` und `days`. Eine aus einer neueren App-Version gilt wie dort als keine."""
    if repeat := REPEATS.get(event.get("repeat", "")):
        return repeat
    interval = event.get("interval")
    return interval if interval and interval.get("unit") in UNITS else None


def event_starts(event: Value, first: date = date.min) -> Iterator[Wall]:
    """Beginn jeder Wiederholung, ohne `until` und `skip`. Was weit vor `first` liegt, fehlt."""
    start, _ = span(event)
    if not (repeat := event_repeat(event)):
        yield start
        return
    every, unit = _every(repeat), repeat["unit"]
    days = sorted(set(repeat.get("days", ()))) if unit == "week" else []
    skipped = max(0, (first - day_of(start)).days // (every * UNIT_DAYS[unit]) - 1)
    # Der Beginn gehört immer dazu, auch an einem anderen Wochentag.
    if not skipped:
        yield start
    for number in count(skipped):
        step = number * every
        if unit in ("month", "year"):
            starts = [_in_month(start, step * (12 if unit == "year" else 1), start.day)]
        elif len(days) > 1:
            starts = [start + timedelta(days=7 * step + day - start.isoweekday()) for day in days]
        else:
            starts = [start + timedelta(days=step * UNIT_DAYS[unit])]
        yield from (begin for begin in starts if begin > start)


def occurrences(event: Value, first: date, last: date) -> Iterator[tuple[Wall, Wall]]:
    """Beginn und Ende jedes Vorkommens, das einen der Tage berührt."""
    start, end = span(event)
    length = end - start
    until = min(last, parse_day(event["until"])) if event_repeat(event) and "until" in event else last
    # Einen Tag mehr: Über Mitternacht zählt `length.days` ihn nicht mit.
    for begin in event_starts(event, first - timedelta(days=length.days + 1)):
        if day_of(begin) > until:
            return
        if event_repeat(event) and day_of(begin).isoformat() in event.get("skip", ()):
            continue
        if day_of(begin + length) >= first:
            yield begin, begin + length


FREQUENCIES = {"DAILY": "day", "WEEKLY": "week", "MONTHLY": "month", "YEARLY": "year"}
WEEKDAYS = ("MO", "TU", "WE", "TH", "FR", "SA", "SU")


def to_rule(event: Value) -> str | None:
    """Wiederholung als RRULE."""
    if not (repeat := event_repeat(event)):
        return None
    rule = "FREQ=" + next(key for key, unit in FREQUENCIES.items() if unit == repeat["unit"])
    if (every := _every(repeat)) > 1:
        rule += f";INTERVAL={every}"
    if repeat["unit"] == "week" and len(days := sorted(set(repeat.get("days", ())))) > 1:
        rule += ";BYDAY=" + ",".join(WEEKDAYS[day - 1] for day in days)
    if "until" in event:
        rule += f";UNTIL={parse_day(event['until']):%Y%m%d}" + ("T235959" if "T" in event["start"] else "")
    return rule


def _last_day(until: str, start: Wall, zone: tzinfo) -> date:
    """Letzter Tag, an dem eine Wiederholung beginnen darf."""
    if "T" not in until or not isinstance(start, datetime):
        return datetime.strptime(until[:8], "%Y%m%d").date()
    end = datetime.strptime(until.removesuffix("Z"), "%Y%m%dT%H%M%S")
    if until.endswith("Z"):
        end = end.replace(tzinfo=UTC).astimezone(zone).replace(tzinfo=None)
    return end.date() - timedelta(days=end.time() < start.time())


def from_rule(rule: str, start: Wall, zone: tzinfo) -> Value:
    """Felder `repeat` oder `interval` und `until` zu einer RRULE. UnsupportedRule, wenn Tarno Link sie nicht abbilden kann.

    `zone` ist die Zeitzone von `start`.
    """
    parts = dict(part.split("=", 1) for part in rule.upper().removeprefix("RRULE:").split(";") if part)
    week_start = parts.pop("WKST", "MO")
    unit = FREQUENCIES.get(parts.pop("FREQ"))
    repeat: Value = {"unit": unit, "every": int(parts.pop("INTERVAL", 1))}
    # Ein einzelner Wochentag muss wie der Tag im Monat aus dem Beginn folgen.
    if unit == "week" and "," in (weekdays := parts.get("BYDAY", "")):
        del parts["BYDAY"]
        days = {WEEKDAYS.index(day) + 1 for day in weekdays.split(",") if day in WEEKDAYS}
        # Tarno Link zählt Wochen ab Montag. Der Beginn darf an einem anderen Wochentag liegen, wie in der App.
        if repeat["every"] > 1 and week_start != "MO":
            raise UnsupportedRule(rule)
        if len(days) > 1:
            repeat["days"] = sorted(days)
    # Was ohnehin aus dem Beginn folgt, darf dabeistehen.
    implied = {
        "week": {"BYDAY": WEEKDAYS[start.weekday()]},
        "month": {"BYMONTHDAY": str(start.day)},
        "year": {"BYMONTHDAY": str(start.day), "BYMONTH": str(start.month)},
    }.get(unit or "", {})
    parts = {key: value for key, value in parts.items() if implied.get(key) != value}
    until, number = parts.pop("UNTIL", None), parts.pop("COUNT", None)
    if not unit or not 1 <= repeat["every"] <= MAX_EVERY or parts:
        raise UnsupportedRule(rule)
    named = next((name for name, value in REPEATS.items() if value == repeat), None)
    content: Value = {"repeat": named} if named else {"interval": repeat}
    if until:
        content["until"] = _last_day(until, start, zone).isoformat()
    elif number:
        event = {"start": format_wall(start), "end": format_wall(start)} | content
        content["until"] = day_of(next(islice(event_starts(event), int(number) - 1, None))).isoformat()
    return content
