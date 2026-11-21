from copy import deepcopy
from uuid import UUID
import json
from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import select
from auth import verify_token
from database import get_db
from models import User, Inspection, VesselEditorAsset
from equipment_crud_api import _authorize_equipment_write
from vessel_history import fingerprint

router=APIRouter(prefix='/api/vessel-scheme',tags=['vessel-assets'])

async def current_user(db,username):
    user=(await db.execute(select(User).where(User.username==username))).scalar_one_or_none()
    if not user:raise HTTPException(404,'Пользователь не найден')
    return user

async def model_access(db,model_id,username):
    rows=(await db.execute(select(Inspection).where(Inspection.is_deleted==False,
        Inspection.data['base_vessel_scheme']['geometry']['model_id'].astext==model_id))).scalars().all()
    for row in rows:
        try:
            await _authorize_equipment_write(db,username,row.equipment_id)
            return row
        except HTTPException as error:
            if error.status_code!=403:raise
    raise HTTPException(404,'Схема не найдена или недоступна')

@router.get('/models/{model_id}/history')
async def history(model_id:str,username:str=Depends(verify_token),db=Depends(get_db)):
    row=await model_access(db,model_id,username)
    values=(await db.execute(select(VesselEditorAsset).where(VesselEditorAsset.inspection_id==row.id,VesselEditorAsset.kind=='revision')
        .order_by(VesselEditorAsset.created_at.desc()).limit(100))).scalars().all()
    return {'items':[{'id':str(v.id),'name':v.name,'revision':v.revision,'created_at':v.created_at.isoformat()} for v in values]}

@router.get('/models/{model_id}/history/{revision_id}')
async def history_item(model_id:str,revision_id:UUID,username:str=Depends(verify_token),db=Depends(get_db)):
    row=await model_access(db,model_id,username)
    value=await db.get(VesselEditorAsset,revision_id)
    if value is None or value.kind!='revision' or value.inspection_id!=row.id:raise HTTPException(404,'Версия не найдена')
    return {'geometry':value.snapshot,'revision':value.revision}

@router.get('/library')
async def library(username:str=Depends(verify_token),db=Depends(get_db)):
    user=await current_user(db,username)
    rows=(await db.execute(select(VesselEditorAsset).where(VesselEditorAsset.owner_user_id==user.id,VesselEditorAsset.kind=='template')
        .order_by(VesselEditorAsset.created_at.desc()).limit(100))).scalars().all()
    return {'items':[{'id':str(v.id),'name':v.name,'data':v.snapshot,'created_at':v.created_at.isoformat()} for v in rows]}

@router.post('/library')
async def save_template(payload:dict,username:str=Depends(verify_token),db=Depends(get_db)):
    user=await current_user(db,username)
    if user.role not in ('admin','chief_operator','operator','engineer'):raise HTTPException(403,'Недостаточно прав')
    try:ident=UUID(payload['id'])
    except (ValueError,KeyError,TypeError):raise HTTPException(400,'Нужен ID узла')
    data=payload.get('data');name=str(payload.get('name','')).strip()
    if not name or len(name)>200 or not isinstance(data,dict) or data.get('kind')!='vessel_node' or len(json.dumps(data))>1000000:
        raise HTTPException(400,'Неверный шаблон узла')
    for key,limit in [('parts',50),('elements',250),('control_points',500),('welds',200),('control_zones',1000)]:
        if not isinstance(data.get(key),list) or len(data[key])>limit:raise HTTPException(400,'Неверный состав узла')
    old=await db.get(VesselEditorAsset,ident)
    if old:
        if old.owner_user_id!=user.id or old.kind!='template':raise HTTPException(403,'Узел принадлежит другому пользователю')
        if old.fingerprint!=fingerprint(data):raise HTTPException(409,'ID узла уже занят другим содержимым')
        return {'id':str(old.id),'saved':True}
    db.add(VesselEditorAsset(id=ident,kind='template',owner_user_id=user.id,model_id='template',revision=0,
        fingerprint=fingerprint(data),name=name,snapshot=deepcopy(data)))
    await db.commit();return {'id':str(ident),'saved':True}
