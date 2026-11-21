"""One retention policy for API, UI metadata and scheduled trash collection."""
from datetime import datetime, timedelta, timezone

INSPECTION_RETENTION_DAYS = 30


def deletion_deadline(deleted_at):
    if deleted_at is None:
        return None
    return deleted_at.replace(tzinfo=deleted_at.tzinfo or timezone.utc) + timedelta(days=INSPECTION_RETENTION_DAYS)


def eligible_for_purge(inspection, now=None):
    deadline = deletion_deadline(inspection.deleted_at)
    return bool(inspection.is_deleted and deadline and deadline <= (now or datetime.now(timezone.utc)))
