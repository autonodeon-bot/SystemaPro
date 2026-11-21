"""Administrator-only operational status; host jobs write durable, non-secret alerts."""
import json
import os
import re
import hashlib
from threading import Lock
from pathlib import Path
from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import select
from database import get_db
from models import User
from auth import verify_token

router=APIRouter(prefix='/api/operations',tags=['operations'])
_ack_lock=Lock()

def state_root(): return Path(os.getenv('OPS_STATE_DIR','/app/ops'))
def read_json(path):
    try:return json.loads(path.read_text(encoding='utf-8'))
    except (FileNotFoundError,ValueError):return None

def alerts_for(user, unread_only=False):
    key=hashlib.sha256(str(user.id).encode()).hexdigest()
    read=set(read_json(state_root()/'read'/(key+'.json')) or [])
    result=[]
    for path in sorted((state_root()/'alerts').glob('*.json'),reverse=True):
        item=read_json(path)
        if not item:continue
        item={**item,'is_read':item['id'] in read}
        if not unread_only or not item['is_read']:result.append(item)
    return sorted(result,key=lambda x:x['created_at'],reverse=True)[:100]

async def administrator(username,db):
    user=(await db.execute(select(User).where(User.username==username))).scalar_one_or_none()
    if user is None or user.role not in ('admin','chief_operator'):raise HTTPException(403,'Только для администратора')
    return user

@router.get('/status')
async def operational_status(username: str=Depends(verify_token),db=Depends(get_db)):
    user=await administrator(username,db)
    return {'jobs':{name:read_json(state_root()/(name+'.json')) for name in ['backup','restore','health','retention']},
            'alerts':alerts_for(user),'external_notifications':False}

@router.post('/alerts/{alert_id}/read')
async def acknowledge(alert_id: str,username: str=Depends(verify_token),db=Depends(get_db)):
    user=await administrator(username,db)
    if not re.fullmatch('[a-f0-9]{32}',alert_id) or not (state_root()/'alerts'/(alert_id+'.json')).is_file():raise HTTPException(404,'Уведомление не найдено')
    key=hashlib.sha256(str(user.id).encode()).hexdigest()
    path=state_root()/'read'/(key+'.json');path.parent.mkdir(parents=True,exist_ok=True)
    with _ack_lock:
        values=list(dict.fromkeys([*(read_json(path) or []),alert_id]))[-500:]
        temporary=path.with_suffix('.tmp');temporary.write_text(json.dumps(values));temporary.chmod(0o600);temporary.replace(path)
    return {'status':'read'}
