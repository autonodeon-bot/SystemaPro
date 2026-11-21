"""Real PostgreSQL: immutable revisions, template ownership, revocation and retention."""
import copy
import json
import os
import uuid
from datetime import datetime,timedelta,timezone
from pathlib import Path
import httpx
import pytest
import pytest_asyncio
from fastapi import FastAPI,HTTPException
from sqlalchemy import select,text,func
from sqlalchemy.ext.asyncio import AsyncSession,create_async_engine
from database import Base,get_db
from models import User,EquipmentType,Equipment,Inspection,Report,VesselEditorAsset
from auth import create_access_token,hash_password,verify_token
from auth_api import router as auth_router
from vessel_assets_api import router as assets_router,save_template,history
from inspections_crud_api import delete_inspection,purge_deleted_inspections,restore_inspection,cleanup_inspections
from retention import eligible_for_purge
from vessel_snapshot_guard import guard_vessel_update

@pytest_asyncio.fixture
async def real_db():
    url=os.getenv('TEST_DATABASE_URL')
    if not url:pytest.skip('TEST_DATABASE_URL required')
    engine=create_async_engine(url)
    try:
        async with engine.connect() as conn:
            tx=await conn.begin()
            try:
                schema='test_release88_'+uuid.uuid4().hex
                await conn.execute(text(f'CREATE SCHEMA {schema}'))
                await conn.execute(text(f'SET LOCAL search_path TO {schema}'))
                await conn.run_sync(Base.metadata.create_all)
                async with AsyncSession(bind=conn,expire_on_commit=False,join_transaction_mode='create_savepoint') as db:
                    user=User(id=uuid.uuid4(),username='release88-admin',password_hash=hash_password('Old-Test-Password-392!'),role='admin',is_active=True)
                    other=User(id=uuid.uuid4(),username='release88-other',password_hash='not-used',role='engineer',is_active=True)
                    kind=EquipmentType(id=uuid.uuid4(),code='VESSEL',name='Сосуд')
                    db.add_all([user,other,kind]);await db.flush()
                    eq=Equipment(id=uuid.uuid4(),type_id=kind.id,name='Тестовый сосуд',attributes={});db.add(eq);await db.commit()
                    yield db,user,other,eq
            finally:await tx.rollback()
    finally:await engine.dispose()

def geometry():return json.loads((Path(__file__).parents[2]/'fixtures/vessel-constructor-v2.json').read_text(encoding='utf-8'))

@pytest.mark.asyncio
async def test_history_survives_session_refresh_and_template_is_personal(real_db):
    db,user,other,eq=real_db;geo=geometry()
    ins=Inspection(equipment_id=eq.id,inspection_type='DIAGNOSTICS',status='DRAFT',created_by=user.id,data={'base_vessel_scheme':{'geometry':geo}})
    db.add(ins);await db.commit()
    changed=copy.deepcopy(ins.data);changed['base_vessel_scheme']['geometry']['revision']+=1
    changed['base_vessel_scheme']['geometry']['elements'][0]['designation']='Изменённый узел';ins.data=changed;await db.commit()
    db.expire_all()
    await db.refresh(ins);await db.refresh(user);await db.refresh(other)
    rows=(await db.execute(select(VesselEditorAsset).where(VesselEditorAsset.inspection_id==ins.id).order_by(VesselEditorAsset.revision))).scalars().all()
    assert len(rows)==2 and rows[0].snapshot['elements'][0]['designation']!=rows[1].snapshot['elements'][0]['designation']
    await db.commit();assert await db.scalar(select(func.count()).select_from(VesselEditorAsset))==2
    node={'kind':'vessel_node','schema_version':1,'parts':[],'elements':[],'welds':[],'control_points':[],'control_zones':[],'root_ids':[]}
    payload={'id':str(uuid.uuid4()),'name':'Личный узел','data':node}
    await save_template(payload,user.username,db);await save_template(payload,user.username,db)
    with pytest.raises(HTTPException) as error:await save_template(payload,other.username,db)
    assert error.value.status_code==403
    assert len((await history(geo['model_id'],user.username,db))['items'])==2

@pytest.mark.asyncio
async def test_password_change_revokes_two_real_tokens_and_new_login_works(real_db):
    db,user,_,_=real_db
    app=FastAPI();app.include_router(auth_router)
    @app.get('/protected')
    async def protected(username=__import__('fastapi').Depends(verify_token)):return {'username':username}
    app.dependency_overrides[get_db]=lambda:db
    tokens=[create_access_token({'sub':user.username,'sv':0}) for _ in range(2)]
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app),base_url='http://test') as client:
        headers={'Authorization':'Bearer '+tokens[0]}
        assert (await client.get('/protected',headers=headers)).status_code==200
        response=await client.post('/api/auth/change-password',headers=headers,json={'current_password':'Old-Test-Password-392!','new_password':'New-Test-Password-793!discrete'})
        assert response.status_code==200,response.text
        for token in tokens:assert (await client.get('/protected',headers={'Authorization':'Bearer '+token})).status_code==401
        result=await client.post('/api/auth/login',data={'username':user.username,'password':'New-Test-Password-793!discrete'})
        assert result.status_code==200,result.text
        assert (await client.get('/protected',headers={'Authorization':'Bearer '+result.json()['access_token']})).status_code==200

@pytest.mark.asyncio
async def test_trash_30_days_restore_and_no_early_force_delete(real_db,tmp_path):
    db,user,_,eq=real_db
    ins=Inspection(equipment_id=eq.id,inspection_type='DIAGNOSTICS',status='DRAFT',created_by=user.id,data={'field':'сохранено'})
    db.add(ins);await db.commit()
    path=tmp_path/'report.pdf';path.write_bytes(b'pdf')
    db.add(Report(inspection_id=ins.id,report_type='TECHNICAL_REPORT',file_path=str(path),is_signed=False));await db.commit()
    await delete_inspection(str(ins.id),False,user.username,db);timestamp=ins.deleted_at
    await delete_inspection(str(ins.id),False,user.username,db);assert ins.deleted_at==timestamp
    with pytest.raises(HTTPException) as err:await delete_inspection(str(ins.id),True,user.username,db)
    assert err.value.status_code==409 and path.exists()
    with pytest.raises(HTTPException):await purge_deleted_inspections(0,user.username,db)
    await restore_inspection(str(ins.id),user.username,db);assert not ins.is_deleted and ins.data['field']=='сохранено' and path.exists()
    await delete_inspection(str(ins.id),False,user.username,db)
    ins.deleted_at=datetime.now(timezone.utc)-timedelta(days=29);await db.commit()
    assert (await purge_deleted_inspections(30,user.username,db))['deleted_count']==0
    ins.deleted_at=datetime.now(timezone.utc)-timedelta(days=31);await db.commit()
    assert (await purge_deleted_inspections(30,user.username,db))['deleted_count']==1

@pytest.mark.parametrize('result_status',['passed',None])
def test_retention_boundary_and_measured_zone_cannot_disappear(result_status):
    now=datetime.now(timezone.utc)
    from types import SimpleNamespace
    assert not eligible_for_purge(SimpleNamespace(is_deleted=True,deleted_at=now-timedelta(days=29)),now)
    assert eligible_for_purge(SimpleNamespace(is_deleted=True,deleted_at=now-timedelta(days=30)),now)
    geo=geometry();zone=geo['control_zones'][0]
    old={'base_vessel_scheme':{'geometry':geo},'weld_inspections':[{'scheme_zone_id':zone['id'],'result_status':result_status}]}
    new=copy.deepcopy(old);new_geo=new['base_vessel_scheme']['geometry'];new_geo['base_revision']=geo['revision'];new_geo['revision']+=1
    new_geo['control_zones']=new_geo['control_zones'][1:]
    with pytest.raises(HTTPException) as error:guard_vessel_update(old,new)
    assert error.value.status_code==400


def test_passport_dimension_correction_does_not_relocate_measured_point():
    geo=geometry();point=geo['control_points'][0]
    old={'base_vessel_scheme':{'geometry':geo},'thickness_measurements':[{'scheme_point_id':point['id'],'thickness':9.3}]}
    new=copy.deepcopy(old);next_geo=new['base_vessel_scheme']['geometry'];next_geo['base_revision']=geo['revision'];next_geo['revision']+=1
    owner=next(p for p in next_geo['parts'] if p['id']==point['owner_id'])
    owner['dimensions']['thickness_mm']=12
    assert guard_vessel_update(old,new)['thickness_measurements'][0]['thickness']==9.3
