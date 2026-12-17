"""Агрегированные данные рабочего обзора с учётом прав пользователя."""

import logging
from datetime import date, datetime, time, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import and_, exists, false, func, nulls_last, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from auth import verify_token
from client_access import get_client_accessible_equipment_ids
from database import get_db
from models import (
    Assignment,
    Branch,
    Equipment,
    HierarchyEngineerAssignment,
    Inspection,
    Report,
    User,
    UserEquipmentAccess,
    VerificationEquipment,
    Workshop,
)

logger = logging.getLogger(__name__)
router = APIRouter(tags=["dashboard"])
OPERATOR_ROLES = {"admin", "chief_operator", "operator"}
ACTIVE_ASSIGNMENT_STATUSES = ("PENDING", "IN_PROGRESS")


def normalize_days(days: int) -> int:
    return max(1, min(int(days), 365))


def period_bounds(days: int, now: datetime | None = None) -> dict:
    now = now or datetime.now(timezone.utc)
    start = datetime.combine(
        now.date() - timedelta(days=days - 1), time.min, tzinfo=timezone.utc
    )
    return {
        "days": days,
        "start": start,
        "end": now,
        "previous_start": start - timedelta(days=days),
        "previous_end": start,
    }


def trend(current: int, previous: int) -> dict:
    change = round((current - previous) / previous * 100, 1) if previous else None
    return {"current": current, "previous": previous, "change_percent": change}


def _day(value) -> date:
    return value.date() if isinstance(value, datetime) else value


def build_timeline(days: int, start: datetime, inspection_rows, report_rows) -> list[dict]:
    inspections = {_day(row[0]): int(row[1] or 0) for row in inspection_rows}
    reports = {_day(row[0]): int(row[1] or 0) for row in report_rows}
    timeline = []
    for offset in range(days):
        current_day = start.date() + timedelta(days=offset)
        previous_day = current_day - timedelta(days=days)
        timeline.append({
            "date": current_day.isoformat(),
            "label": current_day.strftime("%d.%m"),
            "inspections": inspections.get(current_day, 0),
            "reports": reports.get(current_day, 0),
            "previous_inspections": inspections.get(previous_day, 0),
            "previous_reports": reports.get(previous_day, 0),
        })
    return timeline


async def _equipment_scope(db: AsyncSession, user: User):
    if user.role == "client":
        allowed_ids = await get_client_accessible_equipment_ids(db, user)
        return Equipment.id.in_(allowed_ids) if allowed_ids else false()
    if user.role != "engineer":
        return None

    now = datetime.now(timezone.utc)
    direct_access = exists().where(
        UserEquipmentAccess.user_id == user.id,
        UserEquipmentAccess.equipment_id == Equipment.id,
        UserEquipmentAccess.is_active.is_(True),
        or_(UserEquipmentAccess.expires_at.is_(None), UserEquipmentAccess.expires_at > now),
    )
    workshop_branch = select(Workshop.branch_id).where(Workshop.id == Equipment.workshop_id).scalar_subquery()
    branch_enterprise = (
        select(Branch.enterprise_id)
        .join(Workshop, Workshop.branch_id == Branch.id)
        .where(Workshop.id == Equipment.workshop_id)
        .scalar_subquery()
    )
    hierarchy_access = exists().where(
        HierarchyEngineerAssignment.user_id == user.id,
        HierarchyEngineerAssignment.is_active.is_(True),
        or_(
            HierarchyEngineerAssignment.expires_at.is_(None),
            HierarchyEngineerAssignment.expires_at > now,
        ),
        or_(
            HierarchyEngineerAssignment.equipment_id == Equipment.id,
            HierarchyEngineerAssignment.workshop_id == Equipment.workshop_id,
            HierarchyEngineerAssignment.branch_id == workshop_branch,
            HierarchyEngineerAssignment.enterprise_id == branch_enterprise,
            HierarchyEngineerAssignment.equipment_type_id == Equipment.type_id,
        ),
    )
    return or_(direct_access, hierarchy_access)


def _inspection_query(user: User, equipment_scope):
    query = select(Inspection).where(
        or_(Inspection.is_deleted.is_(False), Inspection.is_deleted.is_(None)),
        or_(Inspection.is_archived.is_(False), Inspection.is_archived.is_(None)),
    )
    if user.role == "engineer":
        query = query.where(or_(
            Inspection.inspector_id == user.id,
            Inspection.performed_by == user.id,
        ))
    elif user.role == "client":
        query = query.where(Inspection.equipment_id.in_(select(Equipment.id).where(equipment_scope)))
    return query


def _report_query(user: User, equipment_scope):
    query = select(Report).outerjoin(Inspection, Report.inspection_id == Inspection.id)
    if user.role == "client":
        allowed_inspections = select(Inspection.id).where(
            Inspection.equipment_id.in_(select(Equipment.id).where(equipment_scope))
        )
        query = query.where(Report.inspection_id.in_(allowed_inspections))
    elif user.role == "engineer":
        query = query.where(or_(
            Report.created_by == user.id,
            and_(
                Report.created_by.is_(None),
                or_(
                    Inspection.inspector_id == user.id,
                    Inspection.performed_by == user.id,
                ),
            ),
        ))
    return query


async def _period_counts(db: AsyncSession, query, timestamp_column, bounds: dict):
    result = await db.execute(query.with_only_columns(
        func.count().filter(timestamp_column >= bounds["start"]).label("current"),
        func.count().filter(and_(
            timestamp_column >= bounds["previous_start"],
            timestamp_column < bounds["start"],
        )).label("previous"),
        maintain_column_froms=True,
    ))
    row = result.one()
    return trend(int(row.current or 0), int(row.previous or 0))


async def _daily_counts(db: AsyncSession, query, timestamp_column, bounds: dict):
    day = func.date_trunc("day", timestamp_column)
    result = await db.execute(
        query.with_only_columns(day.label("day"), func.count().label("count"))
        .where(timestamp_column >= bounds["previous_start"], timestamp_column < bounds["end"])
        .group_by(day)
        .order_by(day)
    )
    return result.all()


async def _status_counts(db: AsyncSession, query, status_column):
    result = await db.execute(
        query.with_only_columns(status_column.label("status"), func.count().label("count"))
        .group_by(status_column)
    )
    return {str(row.status): int(row.count) for row in result.all() if row.status}


@router.get("/api/dashboard")
async def get_dashboard(
    days: int = 30,
    username: str = Depends(verify_token),
    db: AsyncSession = Depends(get_db),
):
    days = normalize_days(days)
    bounds = period_bounds(days)
    start = bounds["start"]
    today = bounds["end"].date()

    user_result = await db.execute(select(User).where(or_(User.username == username, User.email == username)))
    user = user_result.scalar_one_or_none()
    if not user:
        raise HTTPException(status_code=404, detail="Пользователь не найден")

    try:
        equipment_scope = await _equipment_scope(db, user)
        equipment_filters = [Equipment.is_active.is_(True)]
        if equipment_scope is not None:
            equipment_filters.append(equipment_scope)
        equipment_row = (await db.execute(
            select(
                func.count().label("total"),
                func.count().filter(Equipment.created_at >= start).label("added"),
                func.count().filter(and_(
                    Equipment.created_at >= bounds["previous_start"],
                    Equipment.created_at < start,
                )).label("previous_added"),
            ).select_from(Equipment).where(*equipment_filters)
        )).one()

        inspections_query = _inspection_query(user, equipment_scope)
        reports_query = _report_query(user, equipment_scope)
        inspections = await _period_counts(db, inspections_query, Inspection.created_at, bounds)
        reports = await _period_counts(db, reports_query, Report.created_at, bounds)

        inspection_days = await _daily_counts(db, inspections_query, Inspection.created_at, bounds)
        report_days = await _daily_counts(db, reports_query, Report.created_at, bounds)
        inspection_statuses = await _status_counts(
            db,
            inspections_query.where(Inspection.created_at >= start),
            Inspection.status,
        )

        assignments = {"current": 0, "previous": 0, "change_percent": None}
        assignment_statuses = {}
        assignment_priorities = {}
        attention = {
            "overdue": 0,
            "due_week": 0,
            "urgent": 0,
            "verifications_expired": 0,
            "verifications_soon": 0,
        }
        upcoming_assignments = []
        assignment_activity = []

        if user.role != "client":
            assignment_query = select(Assignment)
            if user.role == "engineer":
                assignment_query = assignment_query.where(Assignment.assigned_to == user.id)
            assignments = await _period_counts(db, assignment_query, Assignment.completed_at, bounds)
            active_assignments = assignment_query.where(Assignment.status.in_(ACTIVE_ASSIGNMENT_STATUSES))
            status_rows = await db.execute(
                active_assignments.with_only_columns(Assignment.status, func.count())
                .group_by(Assignment.status)
            )
            assignment_statuses = {str(row[0]): int(row[1]) for row in status_rows.all()}
            priority_rows = await db.execute(
                active_assignments.with_only_columns(Assignment.priority, func.count())
                .group_by(Assignment.priority)
            )
            assignment_priorities = {str(row[0]): int(row[1]) for row in priority_rows.all()}
            attention_row = (await db.execute(
                active_assignments.with_only_columns(
                    func.count().filter(Assignment.due_date < today).label("overdue"),
                    func.count().filter(and_(
                        Assignment.due_date >= today,
                        Assignment.due_date <= today + timedelta(days=7),
                    )).label("due_week"),
                    func.count().filter(Assignment.priority == "URGENT").label("urgent"),
                )
            )).one()
            attention.update({
                "overdue": int(attention_row.overdue or 0),
                "due_week": int(attention_row.due_week or 0),
                "urgent": int(attention_row.urgent or 0),
            })

            upcoming_result = await db.execute(
                select(Assignment, Equipment.name, Equipment.equipment_code, User.full_name)
                .join(Equipment, Assignment.equipment_id == Equipment.id)
                .outerjoin(User, Assignment.assigned_to == User.id)
                .where(Assignment.status.in_(ACTIVE_ASSIGNMENT_STATUSES))
                .where(Assignment.assigned_to == user.id if user.role == "engineer" else true())
                .order_by(nulls_last(Assignment.due_date.asc()), Assignment.created_at.desc())
                .limit(8)
            )
            upcoming_assignments = [{
                "id": str(row[0].id),
                "equipment_name": row[1],
                "equipment_code": row[2],
                "assignment_type": row[0].assignment_type,
                "priority": row[0].priority,
                "status": row[0].status,
                "due_date": row[0].due_date.isoformat() if row[0].due_date else None,
                "days_left": (row[0].due_date - today).days if row[0].due_date else None,
                "assigned_to_name": row[3],
            } for row in upcoming_result.all()]

            activity_result = await db.execute(
                select(Assignment, Equipment.name)
                .join(Equipment, Assignment.equipment_id == Equipment.id)
                .where(Assignment.created_at >= start)
                .where(Assignment.assigned_to == user.id if user.role == "engineer" else true())
                .order_by(Assignment.created_at.desc())
                .limit(5)
            )
            assignment_activity = [{
                "id": f"assignment-{row[0].id}",
                "type": "assignment",
                "title": row[1],
                "subtitle": "Создано задание",
                "status": row[0].status,
                "at": row[0].created_at.isoformat() if row[0].created_at else None,
                "href": "#/assignments",
            } for row in activity_result.all() if row[0].created_at]

        verifications = []
        if user.role in OPERATOR_ROLES:
            verification_result = await db.execute(
                select(VerificationEquipment)
                .where(
                    VerificationEquipment.is_active.is_(True),
                    VerificationEquipment.next_verification_date.isnot(None),
                    VerificationEquipment.next_verification_date <= today + timedelta(days=30),
                )
                .order_by(VerificationEquipment.next_verification_date.asc())
                .limit(8)
            )
            verification_rows = verification_result.scalars().all()
            verifications = [{
                "id": str(item.id),
                "name": item.name or item.equipment_type,
                "equipment_type": item.equipment_type,
                "serial_number": item.serial_number,
                "next_verification_date": item.next_verification_date.isoformat(),
                "days_until_expiry": (item.next_verification_date - today).days,
            } for item in verification_rows]
            attention["verifications_expired"] = sum(item.next_verification_date < today for item in verification_rows)
            attention["verifications_soon"] = sum(item.next_verification_date >= today for item in verification_rows)

        inspection_activity_result = await db.execute(
            inspections_query.join(Equipment, Inspection.equipment_id == Equipment.id)
            .with_only_columns(
                Inspection.id,
                Equipment.name,
                Inspection.inspection_type,
                Inspection.status,
                Inspection.created_at,
            )
            .where(Inspection.created_at >= start)
            .order_by(Inspection.created_at.desc())
            .limit(5)
        )
        inspection_activity = [{
            "id": f"inspection-{row[0]}",
            "type": "inspection",
            "title": row[1],
            "subtitle": row[2] or "Обследование",
            "status": row[3],
            "at": row[4].isoformat() if row[4] else None,
            "href": "#/inspections-list",
        } for row in inspection_activity_result.all() if row[4]]

        report_activity_result = await db.execute(
            reports_query.join(Equipment, Inspection.equipment_id == Equipment.id)
            .with_only_columns(
                Report.id,
                Equipment.name,
                Report.report_number,
                Report.created_at,
            )
            .where(Report.created_at >= start)
            .order_by(Report.created_at.desc())
            .limit(5)
        )
        report_activity = [{
            "id": f"report-{row[0]}",
            "type": "report",
            "title": row[1],
            "subtitle": f"Отчёт {row[2]}" if row[2] else "Сформирован отчёт",
            "status": "CREATED",
            "at": row[3].isoformat() if row[3] else None,
            "href": "#/reports",
        } for row in report_activity_result.all() if row[3]]

        activity = sorted(
            inspection_activity + report_activity + assignment_activity,
            key=lambda item: item["at"] or "",
            reverse=True,
        )[:8]

        return {
            "meta": {
                "days": days,
                "start": start.isoformat(),
                "end": bounds["end"].isoformat(),
                "previous_start": bounds["previous_start"].isoformat(),
                "previous_end": bounds["previous_end"].isoformat(),
                "generated_at": bounds["end"].isoformat(),
            },
            "kpis": {
                "equipment": {
                    "value": int(equipment_row.total or 0),
                    "added": int(equipment_row.added or 0),
                    "previous_added": int(equipment_row.previous_added or 0),
                },
                "inspections": inspections,
                "reports": reports,
                "assignments_completed": assignments,
            },
            "attention": attention,
            "assignments": {
                "statuses": assignment_statuses,
                "priorities": assignment_priorities,
                "upcoming": upcoming_assignments,
            },
            "inspections": {"statuses": inspection_statuses},
            "timeline": build_timeline(days, start, inspection_days, report_days),
            "verifications": verifications,
            "activity": activity,
        }
    except HTTPException:
        raise
    except Exception:
        logger.exception("Dashboard aggregation failed")
        raise HTTPException(status_code=503, detail="Не удалось загрузить обзор. Повторите попытку.")
