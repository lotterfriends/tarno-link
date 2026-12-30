"""Übersetzt zwischen den Ortszeiten von Tarno Link und den Zeiten in Home Assistant."""

from datetime import datetime

from homeassistant.util import dt as dt_util

from .planner import Wall


def to_aware(value: Wall) -> Wall:
    """Mit der Zeitzone von Home Assistant."""
    return value.replace(tzinfo=dt_util.get_default_time_zone()) if isinstance(value, datetime) else value


def to_wall(value: Wall) -> Wall:
    """Ortszeit ohne Zeitzone, auf die Minute."""
    if not isinstance(value, datetime):
        return value
    return dt_util.as_local(value).replace(tzinfo=None, second=0, microsecond=0)
