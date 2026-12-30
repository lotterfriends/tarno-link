"""Jede Liste als To-do-Liste, außer Merklisten: Dort lässt sich nichts abhaken."""

from datetime import datetime
from functools import partial
from typing import override

from homeassistant.components.todo import (
    DOMAIN as TODO_DOMAIN,
    TodoItem,
    TodoItemStatus,
    TodoListEntity,
    TodoListEntityFeature,
)
from homeassistant.core import HomeAssistant
from homeassistant.helpers.entity_platform import AddConfigEntryEntitiesCallback
from homeassistant.util import dt as dt_util

from .hub import Hub, TarnoLinkConfigEntry, TarnoLinkEntity, follow_entities
from .planner import Value, Wall, is_paused, parse_wall
from .wall_time import to_aware, to_wall


async def async_setup_entry(
    hass: HomeAssistant, entry: TarnoLinkConfigEntry, async_add_entities: AddConfigEntryEntitiesCallback
) -> None:
    """Legt die Listen an, auch spätere."""
    hub = entry.runtime_data
    follow_entities(
        hass,
        entry,
        async_add_entities,
        TODO_DOMAIN,
        lambda: {
            found["id"]: partial(TarnoLinkList, hub, found["id"])
            for found in hub.planner.all("l")
            if not found.get("memo")
        },
    )


def _to_item(item: Value) -> TodoItem:
    done_at = item.get("doneAt")
    return TodoItem(
        uid=item["id"],
        summary=item["text"],
        status=TodoItemStatus.COMPLETED if item.get("done") else TodoItemStatus.NEEDS_ACTION,
        due=to_aware(parse_wall(item["due"])) if "due" in item else None,
        description=item.get("note"),
        completed=dt_util.as_local(dt_util.utc_from_timestamp(done_at / 1000)) if done_at else None,
    )


def _due(item: TodoItem) -> Wall | None:
    return to_wall(item.due) if item.due else None


class TarnoLinkList(TarnoLinkEntity, TodoListEntity):
    """Eine Liste."""

    _attr_supported_features = (
        TodoListEntityFeature.CREATE_TODO_ITEM
        | TodoListEntityFeature.UPDATE_TODO_ITEM
        | TodoListEntityFeature.DELETE_TODO_ITEM
        | TodoListEntityFeature.SET_DUE_DATE_ON_ITEM
        | TodoListEntityFeature.SET_DUE_DATETIME_ON_ITEM
        | TodoListEntityFeature.SET_DESCRIPTION_ON_ITEM
    )

    def __init__(self, hub: Hub, list_id: str) -> None:
        """Zeigt die Liste mit dieser ID."""
        self._list_id = list_id
        super().__init__(hub, list_id)

    @override
    def refresh(self) -> None:
        planner = self._hub.planner
        if not (found := planner.get("l", self._list_id)):
            return
        # Mehrere Kinder haben gern gleich benannte Listen.
        person = planner.person(found.get("child"))
        self._attr_name = f"{found['name']} ({person['name']})" if person else found["name"]
        today = dt_util.now().date()
        # Was ruht, ist in der App auch nicht offen.
        items = [i for i in planner.items(self._list_id) if not is_paused(i, today)]
        # Offenes zuerst: Automationen nennen Einträge beim Namen, und Home Assistant nimmt den ersten, der so heißt.
        self._attr_todo_items = [_to_item(i) for i in sorted(items, key=lambda i: bool(i.get("done")))]

    @override
    async def async_create_todo_item(self, item: TodoItem) -> None:
        planner = self._hub.planner
        planner.add_item(self._list_id, item.summary or "", _due(item), item.description)
        self._hub.apply(planner)

    @override
    async def async_update_todo_item(self, item: TodoItem) -> None:
        planner = self._hub.planner
        # Inzwischen auf einem anderen Gerät gelöscht.
        if not (old := planner.get("i", item.uid)):
            return
        done = item.status == TodoItemStatus.COMPLETED
        # Beim Abhaken per Sprache liefert Home Assistant weder Termin noch Notiz. Das heißt nicht, dass sie weg sollen.
        by_voice = done and not old.get("done") and item.due is None and item.description is None
        changed = old if by_voice else planner.edit_item(old, item.summary or old["text"], _due(item), item.description)
        now: datetime = dt_util.now()
        planner.set_done(changed, done, now)
        self._hub.apply(planner)

    @override
    async def async_delete_todo_items(self, uids: list[str]) -> None:
        planner = self._hub.planner
        for uid in uids:
            if item := planner.get("i", uid):
                planner.delete_item(item)
        self._hub.apply(planner)
