from unittest.mock import AsyncMock, MagicMock
from uuid import uuid4
import httpx
import pytest
from fastapi import FastAPI
from auth import create_access_token, hash_password, verify_password
from auth_api import router
from database import get_db
from models import User
from security import limiter


@pytest.fixture
def app_user(monkeypatch):
    monkeypatch.setattr(limiter, 'enabled', False)
    user=User(id=uuid4(),username='session-test',role='admin',is_active=True,session_version=0,
              password_hash=hash_password('Original!Password42'),totp_enabled=False,failed_login_count=0,permissions={})
    db=AsyncMock();result=MagicMock();result.scalar_one_or_none.return_value=user;db.execute.return_value=result
    app=FastAPI();app.include_router(router);app.dependency_overrides[get_db]=lambda:db
    return app,user,db


def headers(user, legacy=False):
    return {'Authorization':'Bearer '+create_access_token({'sub':user.username,**({} if legacy else {'sv':user.session_version})})}


@pytest.mark.asyncio
async def test_logout_all_revokes_both_tokens_and_legacy_generation(app_user):
    app,user,_=app_user
    first,second,legacy=headers(user),headers(user),headers(user,True)
    assert first!=second
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app),base_url='http://test') as c:
        assert (await c.get('/api/auth/me',headers=legacy)).status_code==200
        assert (await c.post('/api/auth/logout-all',headers=first)).status_code==200
        for old in [first,second,legacy]:assert (await c.get('/api/auth/me',headers=old)).status_code==401
        assert (await c.get('/api/auth/me',headers=headers(user))).status_code==200


@pytest.mark.asyncio
async def test_password_change_verifies_current_password_and_revokes_sessions(app_user):
    app,user,_=app_user;old=headers(user)
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app),base_url='http://test') as c:
        payload={'current_password':'wrong','new_password':'New!SecurePassword77'}
        assert (await c.post('/api/auth/change-password',headers=old,json=payload)).status_code==400
        assert user.session_version==0
        payload['current_password']='Original!Password42';payload['new_password']='weak'
        assert (await c.post('/api/auth/change-password',headers=old,json=payload)).status_code==400
        payload['new_password']='New!SecurePassword77'
        assert (await c.post('/api/auth/change-password',headers=old,json=payload)).status_code==200
        assert verify_password(payload['new_password'],user.password_hash)
        assert (await c.get('/api/auth/me',headers=old)).status_code==401
        login=await c.post('/api/auth/login',data={'username':user.username,'password':payload['new_password']})
        assert login.status_code==200
        assert (await c.get('/api/auth/me',headers={'Authorization':'Bearer '+login.json()['access_token']})).status_code==200


@pytest.mark.asyncio
async def test_disabled_account_and_nonadmin_revocation_fail_closed(app_user):
    app,user,_=app_user;token=headers(user)
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app),base_url='http://test') as c:
        user.is_active=False
        assert (await c.get('/api/auth/me',headers=token)).status_code==401
        user.is_active=True;user.role='engineer'
        assert (await c.post(f'/api/auth/users/{user.id}/logout-all',headers=token)).status_code==403
