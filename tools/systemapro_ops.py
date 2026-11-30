#!/usr/bin/env python3
"""Host-only backups, isolated PostgreSQL restoration and durable health alerts.

Never restores into the live database. No credentials appear in status files.
"""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import secrets
import shutil
import subprocess
import tarfile
import tempfile
import time
import urllib.request
import uuid

ROOT=Path('/opt/es-td-ngo')
BACKUPS=Path('/opt/es-td-ngo-backups/managed')
STATE=ROOT/'backend/ops'
# Match the patched source server: older cached clients emit internal pg_attver options.
PG_IMAGE='public.ecr.aws/docker/library/postgres:18.7'

def now():return datetime.now(timezone.utc).isoformat()
def run(args,**kwargs):
    try:return subprocess.run(args,check=True,capture_output=True,**kwargs)
    except subprocess.CalledProcessError as error:
        detail=(error.stderr or b'').decode(errors='replace')
        detail=__import__('re').sub(r'(password=)[^\s]+',r'\1[redacted]',detail,flags=__import__('re').I)
        path=STATE/'private-last-error.txt';path.parent.mkdir(parents=True,exist_ok=True)
        path.write_text(detail,encoding='utf-8');path.chmod(0o600)
        raise
def atomic(path,data):
    path.parent.mkdir(parents=True,exist_ok=True)
    temporary=path.with_suffix('.tmp-'+uuid.uuid4().hex)
    temporary.write_text(json.dumps(data,ensure_ascii=False,indent=2),encoding='utf-8');temporary.chmod(0o600);temporary.replace(path)
def load(path):return json.loads(path.read_text(encoding='utf-8')) if path.is_file() else {}
def alert(kind,message,severity='error'):
    ident=uuid.uuid4().hex
    atomic(STATE/'alerts'/(ident+'.json'),{'id':ident,'type':'operations','title':kind,'message':message,'severity':severity,'created_at':now()})
def hashes(root):
    return {p.relative_to(root).as_posix():hashlib.file_digest(p.open('rb'),'sha256').hexdigest()
            for p in sorted(root.rglob('*')) if p.is_file() and not p.is_symlink()}
def env_file(path,values):
    # Docker reads this root-only file; secrets never become process arguments.
    if any('\n' in str(v) or '\r' in str(v) for v in values.values()):raise ValueError('Invalid environment value')
    path.write_text(''.join(f'{k}={v}\n' for k,v in values.items()));path.chmod(0o600)
def source_env():
    raw=json.loads(run(['docker','inspect','es_td_ngo_backend']).stdout)[0]
    return dict(s.split('=',1) for s in raw['Config']['Env'] if '=' in s)

SNAPSHOT_SCRIPT=r'''
import asyncio,json,sys
from sqlalchemy import text
from database import engine
async def main():
 async with engine.connect() as c:
  async with c.begin():
   await c.execute(text('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY'))
   snapshot=await c.scalar(text('SELECT pg_export_snapshot()'))
   tables=(await c.execute(text("SELECT tablename FROM pg_tables WHERE schemaname='public' ORDER BY tablename"))).scalars().all()
   counts={}
   for name in tables:counts[name]=await c.scalar(text('SELECT count(*) FROM public."'+name.replace('"','""')+'"'))
   print(json.dumps({'snapshot':snapshot,'counts':counts}),flush=True)
   await asyncio.to_thread(sys.stdin.readline)
 await engine.dispose()
asyncio.run(main())
'''

def verify_archive(folder,manifest):
    destination=folder/('restore-files-'+uuid.uuid4().hex)
    try:
        destination.mkdir()
        with tarfile.open(folder/'files.tar.gz') as archive:
            for member in archive.getmembers():
                target=(destination/member.name).resolve()
                if destination.resolve() not in target.parents or not member.isfile():raise ValueError('Unsafe backup entry')
                target.parent.mkdir(parents=True,exist_ok=True)
                with archive.extractfile(member) as src,target.open('wb') as out:shutil.copyfileobj(src,out)
        if hashes(destination)!=manifest['files']:raise RuntimeError('Restored attachment checksum mismatch')
    finally:
        if destination.parent.resolve()==folder.resolve() and destination.name.startswith('restore-files-'):shutil.rmtree(destination,ignore_errors=True)

def restore(folder):
    folder=folder.resolve()
    if folder.parent!=BACKUPS.resolve():raise ValueError('Restore source must be a managed backup')
    manifest=load(folder/'manifest.json')
    if not manifest.get('complete'):raise ValueError('Incomplete backup')
    if hashlib.file_digest((folder/'database.dump').open('rb'),'sha256').hexdigest()!=manifest['database_sha256']:raise ValueError('Database checksum mismatch')
    name='systemapro-restore-'+uuid.uuid4().hex[:12]
    with tempfile.TemporaryDirectory(prefix='systemapro-restore-') as private:
        envpath=Path(private)/'environment';env_file(envpath,{'POSTGRES_PASSWORD':secrets.token_urlsafe(32),'PGDATA':'/var/lib/postgresql/data'})
        try:
            run(['docker','run','-d','--name',name,'--network','none','--tmpfs','/var/lib/postgresql/data:rw,size=1536m',
                 '--env-file',str(envpath),'-v',str(folder)+':/backup:ro',PG_IMAGE])
            for _ in range(60):
                if subprocess.run(['docker','exec',name,'pg_isready','-h','127.0.0.1','-U','postgres'],capture_output=True).returncode==0:break
                time.sleep(.5)
            else:raise RuntimeError('Isolated PostgreSQL did not start')
            run(['docker','exec',name,'pg_restore','-U','postgres','-d','postgres','--no-owner','--no-acl','--exit-on-error','/backup/database.dump'])
            counts={}
            for table in manifest['counts']:
                sql='SELECT count(*) FROM public."'+table.replace('"','""')+'"'
                counts[table]=int(run(['docker','exec',name,'psql','-U','postgres','-d','postgres','-Atc',sql]).stdout)
            if counts!=manifest['counts']:raise RuntimeError('Restored database row counts differ from the exported snapshot')
            verify_archive(folder,manifest)
            manifest['verified_at']=now();atomic(folder/'manifest.json',manifest)
            atomic(STATE/'restore.json',{'status':'ok','finished_at':now(),'backup':folder.name,'tables':len(counts),'files':len(manifest['files'])})
            latest=sorted([p for p in BACKUPS.glob('backup-*') if load(p/'manifest.json').get('complete')],reverse=True)
            if latest and latest[0]==folder:
                atomic(STATE/'backup.json',{'status':'ok','finished_at':manifest['created_at'],'backup':folder.name,
                    'files':len(manifest['files']),'database_sha256':manifest['database_sha256'],'verified':True})
        finally:subprocess.run(['docker','rm','-f',name],capture_output=True)

def backup():
    BACKUPS.mkdir(parents=True,exist_ok=True);BACKUPS.chmod(0o700)
    if shutil.disk_usage(BACKUPS).free<1024**3:raise RuntimeError('Less than 1 GiB free for backup')
    folder=BACKUPS/('backup-'+datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')+'-'+uuid.uuid4().hex[:6])
    folder.mkdir(mode=0o700);env=source_env()
    with tempfile.TemporaryDirectory(prefix='systemapro-backup-') as private:
        path=Path(private)/'environment'
        env_file(path,{'PGHOST':env['DB_HOST'],'PGPORT':env.get('DB_PORT','5432'),'PGDATABASE':env['DB_NAME'],
                       'PGUSER':env['DB_USER'],'PGPASSWORD':env['DB_PASS'],'PGSSLMODE':env.get('DB_SSLMODE','require')})
        process=subprocess.Popen(['docker','exec','-i','es_td_ngo_backend','python','-u','-c',SNAPSHOT_SCRIPT],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
        try:
            snapshot=json.loads(process.stdout.readline())
            run(['docker','run','--rm','--env-file',str(path),'-v',str(folder)+':/backup',PG_IMAGE,
                 'pg_dump','-Fc','--no-owner','--no-acl','--snapshot='+snapshot['snapshot'],'-f','/backup/database.dump'])
            files={}
            with tarfile.open(folder/'files.tar.gz','w:gz') as archive:
                for category in ['uploads','reports']:
                    base=ROOT/'backend'/category
                    for relative,digest in hashes(base).items():
                        name=category+'/'+relative;files[name]=digest;archive.add(base/relative,arcname=name,recursive=False)
            manifest={'created_at':now(),'complete':True,'files':files,'counts':snapshot['counts'],
                      'database_sha256':hashlib.file_digest((folder/'database.dump').open('rb'),'sha256').hexdigest()}
            atomic(folder/'manifest.json',manifest)
        finally:
            try:process.communicate('\n',timeout=20)
            except subprocess.TimeoutExpired:process.kill();process.communicate()
    restore(folder)
    atomic(STATE/'backup.json',{'status':'ok','finished_at':now(),'backup':folder.name,'files':len(files),
          'database_sha256':manifest['database_sha256'],'verified':True})
    # The entire pre-cleanup database and report set has just been restored and verified.
    cleanup=run(['docker','exec','-i','es_td_ngo_backend','python','-c',r'''
import asyncio,json
from sqlalchemy import select
from database import AsyncSessionLocal,engine
from models import User
from inspections_crud_api import purge_deleted_inspections
async def main():
 async with AsyncSessionLocal() as db:
  user=(await db.execute(select(User).where(User.role=='admin',User.is_active==True).limit(1))).scalar_one_or_none()
  if user is None:raise RuntimeError('No active administrator for retention job')
  print(json.dumps(await purge_deleted_inspections(30,user.username,db)))
 await engine.dispose()
asyncio.run(main())
'''])
    summary=json.loads(cleanup.stdout)
    atomic(STATE/'retention.json',{'status':'ok','finished_at':now(),'deleted_count':summary['deleted_count'],'retention_days':30,'backup':folder.name})
    # Rotate only complete, verified managed snapshots after a successful new one.
    verified=sorted([p for p in BACKUPS.glob('backup-*') if load(p/'manifest.json').get('verified_at')],reverse=True)
    for old in verified[7:]:
        if old.resolve().parent==BACKUPS.resolve() and old.name.startswith('backup-'):shutil.rmtree(old)

def health():
    issues=[]
    for label,url in [('API','http://127.0.0.1:8000/ready'),('Сайт','https://neftcontrol.ru/')]:
        try:
            with urllib.request.urlopen(url,timeout=12) as response:
                if response.status!=200:issues.append(label+' недоступен')
        except Exception:issues.append(label+' недоступен')
    if shutil.disk_usage(ROOT).free<2*1024**3:issues.append('На сервере осталось менее 2 ГБ')
    for name,hours in [('backup',26),('restore',24*8)]:
        state=load(STATE/(name+'.json'))
        if state.get('status')!='ok' or not state.get('finished_at') or (datetime.now(timezone.utc)-datetime.fromisoformat(state['finished_at'])).total_seconds()>hours*3600:
            issues.append('Нет свежей успешной проверки: '+name)
    previous=load(STATE/'health.json').get('issues',[])
    for issue in issues:
        if issue not in previous:alert('Сбой эксплуатации',issue)
    for resolved in previous:
        if resolved not in issues:alert('Работа восстановлена',resolved,'info')
    atomic(STATE/'health.json',{'status':'error' if issues else 'ok','finished_at':now(),'issues':issues})

def main():
    parser=argparse.ArgumentParser();parser.add_argument('action',choices=['backup','restore','health','probe']);args=parser.parse_args()
    STATE.mkdir(parents=True,exist_ok=True);STATE.chmod(0o700)
    try:
        if args.action=='backup':backup()
        elif args.action=='restore':
            folders=sorted([p for p in BACKUPS.glob('backup-*') if load(p/'manifest.json').get('complete')],reverse=True)
            if not folders:raise RuntimeError('No complete backup')
            restore(folders[0])
        elif args.action=='health':health()
        else:alert('Проверка уведомлений','Проверочное сообщение эксплуатационного контроля','info')
        print(json.dumps({'action':args.action,'status':'complete'}))
    except Exception as error:
        atomic(STATE/(args.action+'.json'),{'status':'error','finished_at':now(),'error':type(error).__name__})
        alert('Ошибка '+args.action,'Проверка не завершилась. Требуется внимание администратора.')
        raise RuntimeError('Operational check failed: '+type(error).__name__) from None

if __name__=='__main__':main()
