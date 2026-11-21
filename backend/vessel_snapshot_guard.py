"""Protect an existing v2 snapshot during questionnaire JSON updates."""
from copy import deepcopy
from fastapi import HTTPException
from vessel_geometry_v2 import normalize_v2


def semantic_geometry(geo):
    value = normalize_v2(geo)
    value['views'] = [v for v in value.get('views', []) if v.get('kind') not in ('part_detail', 'section_detail')]
    return value


def guard_vessel_update(previous: dict, incoming: dict) -> dict:
    old = ((previous or {}).get('base_vessel_scheme') or {}).get('geometry') or {}
    new = ((incoming or {}).get('base_vessel_scheme') or {}).get('geometry') or {}
    if old.get('schema_version') == 2 and new.get('schema_version') != 2:
        raise HTTPException(409, detail={'code':'vessel_client_upgrade_required',
            'message':'Нужна новая версия конструктора; схема v2 не может быть удалена старым клиентом.'})
    if new.get('schema_version') != 2:
        return incoming
    try:
        normalized = normalize_v2(new)
    except (ValueError, KeyError, TypeError) as exc:
        raise HTTPException(400, detail=str(exc)) from exc
    if old.get('schema_version') == 2:
        protect_results(previous, old, normalized)
    if old.get('schema_version') == 2 and old != new:
        same_operation = new.get('operation_id') and new.get('operation_id') == old.get('operation_id')
        if same_operation:
            if semantic_geometry(old) != semantic_geometry(normalized):
                raise HTTPException(409, detail={'code':'vessel_operation_reused','message':'Операция уже записана с другим содержимым.'})
        elif new.get('base_revision') != old.get('revision') or new.get('model_id') != old.get('model_id'):
            raise HTTPException(409, detail={'code':'vessel_revision_conflict',
                'message':'Схема изменена другим клиентом. Сохраните локальный черновик и сравните версии.',
                'current_revision':old.get('revision'), 'current_geometry':old})
    result = deepcopy(incoming)
    result['base_vessel_scheme']['geometry'] = normalized
    return result


def protect_results(data, old, new):
    """Every write path, including offline questionnaire sync, keeps result identities."""
    old_entities={e['id']:e for k in ('parts','elements','control_points','control_zones','welds') for e in old.get(k,[])}
    new_entities={e['id']:e for k in ('parts','elements','control_points','control_zones','welds') for e in new.get(k,[])}
    def chain(values,point):
        result=[];seen=set()
        while point and point.get('id') not in seen:
            seen.add(point.get('id'));result.append((point.get('owner_id'),point.get('parent_id'),point.get('placement')))
            point=values.get(point.get('owner_id') or point.get('parent_id'))
        return result
    for row in data.get('thickness_measurements',[]):
        ident=row.get('scheme_point_id')
        if row.get('thickness') is None or ident not in old_entities:continue
        before,after=old_entities[ident],new_entities.get(ident)
        if after is None:raise HTTPException(400,'Точку с результатом можно архивировать, но нельзя удалить')
        if chain(old_entities,before)!=chain(new_entities,after) and not any(h.get('entity_id')==ident and str(h.get('reason','')).strip() and h.get('old_placement')==before.get('placement') for h in new.get('revision_history',[])):
            raise HTTPException(400,'Для переноса точки с результатом укажите причину')
    for row in data.get('weld_inspections',[]):
        ident=row.get('scheme_zone_id')
        if not ident or ident not in old_entities or row.get('result_status') == 'planned':continue
        after=new_entities.get(ident)
        if after is None or after.get('weld_id')!=old_entities[ident].get('weld_id'):
            raise HTTPException(400,'Зону с результатом можно архивировать, но нельзя удалить или привязать к другому шву')
