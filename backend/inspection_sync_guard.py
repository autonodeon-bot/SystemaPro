"""One assignment/form create transaction for both JSON and mobile ZIP imports."""
import hashlib
import json
import uuid

from fastapi import HTTPException
from sqlalchemy import or_, select, text

from inspection_edit_guard import inspection_revision
from models import Assignment, AuditLog, Inspection


def assignment_id(payload, manifest=None):
    """Some older builds sent the task only inside the checklist."""
    sources = (payload, manifest or {}, payload.get('data') or {})
    try:
        values = {uuid.UUID(str(item['assignment_id']).strip())
                  for item in sources if isinstance(item, dict)
                  and str(item.get('assignment_id') or '').strip()}
    except ValueError:
        raise HTTPException(400, 'Некорректный номер задания')
    if len(values) > 1:
        raise HTTPException(409, 'В пакете указаны разные задания. Проверьте исходное обследование.')
    return next(iter(values), None)


def form_id(value):
    return str(value or '').strip().lower()


def receipt_id(owner, payload, files=None):
    # This is the effective request BEFORE replacing attachment paths or merging
    # equipment details. Include every measurement, date, revision and file byte.
    # A transport timestamp or a freshly packed ZIP is not a new inspection.
    body = {k: v for k, v in payload.items() if k not in ('client_revision', 'timestamp')}
    content = json.dumps([str(owner), body, files or {}], sort_keys=True,
                         separators=(',', ':'), ensure_ascii=False).encode()
    return uuid.uuid5(uuid.NAMESPACE_URL, 'inspection-receipt:' + hashlib.sha256(content).hexdigest())


async def lock_assignment(db, aid, equipment_id, user):
    if not aid:
        return None
    if not user:
        raise HTTPException(401, 'Войдите для сохранения обследования по заданию')
    # A real row lock, held through creation of ALL dependent records. Both
    # endpoints take this lock first, including requests from older clients.
    task = await db.scalar(select(Assignment).where(Assignment.id == aid).with_for_update())
    if not task or task.equipment_id != equipment_id:
        raise HTTPException(409, 'Задание не найдено или относится к другому оборудованию')
    if user.role not in ('admin', 'operator', 'chief_operator') and (
            user.role != 'engineer' or task.assigned_to != user.id):
        raise HTTPException(403, 'Нет доступа к заданию')
    return task


async def prevent_second_create(db, task, data):
    if task is None:
        return
    requested = form_id(data.get('report_form_id') or task.report_form_id)
    # Include rows with a null creator, old nested task IDs and archived
    # versions. Never resurrect a removed inspection on a delayed sync.
    rows = (await db.execute(select(
        Inspection.data['report_form_id'].astext
    ).where(
        Inspection.equipment_id == task.equipment_id,
        or_(Inspection.assignment_id == task.id,
            (Inspection.assignment_id.is_(None)) &
            (Inspection.data['assignment_id'].astext == str(task.id))),
    ))).scalars()
    for previous in rows:
        known = form_id(previous or task.report_form_id)
        if not known or not requested or known == requested:
            raise HTTPException(409, 'Обследование по этому заданию уже есть. '
                                'Откройте сохранённую запись или проверьте архив. '
                                'Локальные данные сохранены.')


async def replay(db, key, owner, equipment_id, aid, *, legacy_key=None):
    """Return a receipt only for the same author and unchanged server version."""
    await db.execute(text('SELECT pg_advisory_xact_lock(:key)'),
                     {'key': int.from_bytes(key.bytes[:8], 'big', signed=True)})
    entry = await db.get(AuditLog, key)
    if entry is None and legacy_key is not None:
        entry = await db.get(AuditLog, legacy_key)
    if entry is not None:
        if entry.user_id != owner or entry.entity_type != 'inspection':
            raise HTTPException(409, 'Не удалось подтвердить предыдущую отправку')
        saved = await db.get(Inspection, entry.entity_id)
    elif legacy_key is not None:
        # Legacy ZIPs without a document ID used the byte digest as the row ID.
        saved = await db.get(Inspection, legacy_key)
        if saved is None:
            return None
    else:
        return None
    if (saved is None or saved.is_deleted or saved.is_archived or
            saved.equipment_id != equipment_id or (aid and saved.assignment_id != aid)):
        raise HTTPException(409, 'Предыдущая версия недоступна или в архиве. Локальные данные сохранены.')
    details = (entry.details or {}) if entry else {}
    revision = inspection_revision(saved)
    if details.get('accepted_revision') and details['accepted_revision'] != revision:
        raise HTTPException(409, 'После отправки обследование изменилось. Откройте актуальную версию.')
    result = {'id': str(saved.id), 'equipment_id': str(saved.equipment_id),
              'questionnaire_id': str(saved.questionnaire_id) if saved.questionnaire_id else None,
              'status': 'already_received', 'revision': revision,
              'date_performed': saved.date_performed.isoformat() if saved.date_performed else None}
    if details.get('history_id'):
        result['history_id'] = details['history_id']
    await db.rollback()
    return result
