"""Der Familienkalender und ein Kalender je Person."""

from datetime import date, datetime, timedelta
from functools import partial
from typing import Any, override

from homeassistant.components.calendar import (
    DOMAIN as CALENDAR_DOMAIN,
    EVENT_DESCRIPTION,
    EVENT_END,
    EVENT_LOCATION,
    EVENT_RRULE,
    EVENT_START,
    EVENT_SUMMARY,
    CalendarEntity,
    CalendarEntityFeature,
    CalendarEvent,
)
from homeassistant.core import HomeAssistant
from homeassistant.exceptions import ServiceValidationError
from homeassistant.helpers.entity import Entity
from homeassistant.helpers.entity_platform import AddConfigEntryEntitiesCallback
from homeassistant.util import dt as dt_util

from .const import DOMAIN
from .hub import Hub, TarnoLinkConfigEntry, TarnoLinkEntity, follow_entities
from .planner import (
    BIRTHDAY,
    REPEAT_FIELDS,
    Planner,
    UnsupportedRule,
    Value,
    day_of,
    event_repeat,
    format_wall,
    from_rule,
    occurrences,
    parse_day,
    span,
    to_rule,
)
from .wall_time import to_aware, to_wall

THIS_AND_FUTURE = "THISANDFUTURE"
# So weit voraus sucht der Zustand der Entität, das Nahe zuerst: Alle Wiederholungen eines Jahres zu berechnen dauert
# zu lange. Jährliche Termine sind so immer dabei, seltenere erst im Jahr davor.
LOOKAHEAD = (timedelta(days=1), timedelta(days=31), timedelta(days=366))


async def async_setup_entry(
    hass: HomeAssistant, entry: TarnoLinkConfigEntry, async_add_entities: AddConfigEntryEntitiesCallback
) -> None:
    """Legt die Kalender an, auch die späterer Personen."""
    hub = entry.runtime_data

    def calendars() -> dict[str, partial[Entity]]:
        people = {person: partial(TarnoLinkCalendar, hub, person) for _, person in hub.planner.people()}
        return {hub.family_id: partial(TarnoLinkCalendar, hub, None), **people}

    follow_entities(hass, entry, async_add_entities, CALENDAR_DOMAIN, calendars)


def _to_event(event: Value, start: date | datetime, end: date | datetime) -> CalendarEvent:
    # Bei ganztägigen Terminen nennt Home Assistant den Tag danach.
    timed = isinstance(start, datetime)
    title = event["title"]
    if birthday := event["id"].startswith(BIRTHDAY):
        age = start.year - parse_day(event["start"]).year
        title += f" wird {age}" if age else " ist geboren"
    # Ohne Regel: Der Titel ist jedes Jahr ein anderer.
    rule = None if birthday else to_rule(event)
    return CalendarEvent(
        uid=event["id"],
        summary=title,
        start=to_aware(start),
        end=to_aware(end) if timed else end + timedelta(days=1),
        description=event.get("note"),
        location=event.get("location"),
        rrule=rule,
        recurrence_id=(f"{start:%Y%m%dT%H%M%S}" if timed else f"{start:%Y%m%d}") if rule else None,
    )


def _to_content(event: dict[str, Any]) -> Value:
    """Felder eines Termins aus dem, was Home Assistant beim Anlegen und Ändern liefert."""
    start, end = to_wall(event[EVENT_START]), to_wall(event[EVENT_END])
    if not isinstance(start, datetime):
        end = max(start, end - timedelta(days=1))
    content: Value = {"title": event[EVENT_SUMMARY], "start": format_wall(start), "end": format_wall(end)}
    if location := event.get(EVENT_LOCATION):
        content["location"] = location
    if note := event.get(EVENT_DESCRIPTION):
        content["note"] = note
    if rule := event.get(EVENT_RRULE):
        try:
            content |= from_rule(rule, start, dt_util.get_default_time_zone())
        except UnsupportedRule as err:
            raise ServiceValidationError(translation_domain=DOMAIN, translation_key="unsupported_rule") from err
    return content


class TarnoLinkCalendar(TarnoLinkEntity, CalendarEntity):
    """Alle Termine oder die einer Person."""

    _attr_supported_features = (
        CalendarEntityFeature.CREATE_EVENT | CalendarEntityFeature.DELETE_EVENT | CalendarEntityFeature.UPDATE_EVENT
    )

    def __init__(self, hub: Hub, person: str | None) -> None:
        """Ohne `person` der Kalender der Familie."""
        self._person = person
        if not person:
            self._attr_translation_key = "family"
        super().__init__(hub, person or hub.family_id)

    @override
    def refresh(self) -> None:
        planner = self._hub.planner
        if person := planner.person(self._person):
            self._attr_name = person["name"]
        self._events = planner.events(self._person) + planner.birthdays(self._person)

    def _between(self, start: datetime, end: datetime) -> list[CalendarEvent]:
        first, last = dt_util.as_local(start).date(), dt_util.as_local(end).date()
        found = [_to_event(event, *times) for event in self._events for times in occurrences(event, first, last)]
        return sorted(
            (e for e in found if e.start_datetime_local < end and _ends_after(e, start)),
            key=lambda e: e.start_datetime_local,
        )

    @property
    @override
    def event(self) -> CalendarEvent | None:
        """Der laufende oder nächste Termin."""
        now = dt_util.now()
        for lookahead in LOOKAHEAD:
            if found := self._between(now, now + lookahead):
                return found[0]
        return None

    @override
    async def async_get_events(
        self, hass: HomeAssistant, start_date: datetime, end_date: datetime
    ) -> list[CalendarEvent]:
        return self._between(start_date, end_date)

    @override
    async def async_create_event(self, **kwargs: Any) -> None:
        planner = self._hub.planner
        planner.add_event(_to_content(kwargs), self._person)
        self._hub.apply(planner)

    def _find(self, planner: Planner, uid: str) -> Value:
        if uid.startswith(BIRTHDAY):
            raise ServiceValidationError(translation_domain=DOMAIN, translation_key="birthday")
        if not (event := planner.get("e", uid)):
            raise ServiceValidationError(translation_domain=DOMAIN, translation_key="event_not_found")
        return event

    @override
    async def async_delete_event(
        self, uid: str, recurrence_id: str | None = None, recurrence_range: str | None = None
    ) -> None:
        planner = self._hub.planner
        self._delete(planner, self._find(planner, uid), recurrence_id, recurrence_range)
        self._hub.apply(planner)

    @staticmethod
    def _delete(planner: Planner, event: Value, recurrence_id: str | None, recurrence_range: str | None) -> None:
        if not recurrence_id or not to_rule(event):
            planner.delete_event(event)
            return
        day = datetime.strptime(recurrence_id[:8], "%Y%m%d").date()
        if recurrence_range == THIS_AND_FUTURE:
            planner.end_event(event, day)
        else:
            planner.skip_event(event, day)

    @override
    async def async_update_event(
        self, uid: str, event: dict[str, Any], recurrence_id: str | None = None, recurrence_range: str | None = None
    ) -> None:
        planner = self._hub.planner
        old = self._find(planner, uid)
        content = _to_content(event)
        first = f"{day_of(span(old)[0]):%Y%m%d}"
        everything = recurrence_range == THIS_AND_FUTURE and (recurrence_id or "")[:8] == first
        if not recurrence_id or not to_rule(old) or everything:
            planner.edit_event(old, content)
        else:
            if recurrence_range != THIS_AND_FUTURE:
                content = {field: value for field, value in content.items() if field not in REPEAT_FIELDS}
            self._delete(planner, old, recurrence_id, recurrence_range)
            if event_repeat(content) and (skip := [day for day in old.get("skip", ()) if day >= content["start"][:10]]):
                content["skip"] = skip
            planner.add_event(content, like=old)
        self._hub.apply(planner)


def _ends_after(event: CalendarEvent, moment: datetime) -> bool:
    """Termine ohne Dauer zählen in dem Moment, in dem sie beginnen."""
    end = event.end_datetime_local
    return end > moment or (end == moment and end == event.start_datetime_local)
