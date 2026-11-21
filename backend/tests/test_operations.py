import importlib.util
import io
import json
import tarfile
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import AsyncMock,MagicMock
import pytest
from fastapi import HTTPException
import operations_api as api

spec=importlib.util.spec_from_file_location('systemapro_ops',Path(__file__).parents[2]/'tools/systemapro_ops.py')
ops=importlib.util.module_from_spec(spec);spec.loader.exec_module(ops)

def test_restored_attachments_are_checked_and_unsafe_paths_rejected(tmp_path):
    folder=tmp_path/'backup';folder.mkdir()
    def write(name,value):
        with tarfile.open(folder/'files.tar.gz','w:gz') as archive:
            member=tarfile.TarInfo(name);member.size=len(value);archive.addfile(member,io.BytesIO(value))
    write('reports/test.pdf',b'pdf')
    import hashlib
    manifest={'files':{'reports/test.pdf':hashlib.sha256(b'pdf').hexdigest()}}
    ops.verify_archive(folder,manifest)
    write('reports/test.pdf',b'corrupt')
    with pytest.raises(RuntimeError):ops.verify_archive(folder,manifest)
    write('../outside',b'x')
    with pytest.raises(ValueError):ops.verify_archive(folder,manifest)
    assert not (tmp_path/'outside').exists()
    assert not list(folder.glob('restore-files-*'))

def test_corrupt_database_dump_fails_before_starting_restore(tmp_path,monkeypatch):
    monkeypatch.setattr(ops,'BACKUPS',tmp_path)
    folder=tmp_path/'backup-corrupt';folder.mkdir();(folder/'database.dump').write_bytes(b'bad')
    (folder/'manifest.json').write_text(json.dumps({'complete':True,'database_sha256':'expected'}))
    with pytest.raises(ValueError,match='checksum'):ops.restore(folder)

@pytest.mark.asyncio
async def test_operations_alert_ack_is_durable_and_per_user(tmp_path,monkeypatch):
    monkeypatch.setenv('OPS_STATE_DIR',str(tmp_path));monkeypatch.setattr(ops,'STATE',tmp_path)
    ops.alert('Проверка','Внутреннее сообщение','info')
    user=SimpleNamespace(id='first',role='admin')
    db=AsyncMock();result=MagicMock();result.scalar_one_or_none.return_value=user;db.execute.return_value=result
    values=api.alerts_for(user);assert len(values)==1 and not values[0]['is_read']
    await api.acknowledge(values[0]['id'],'admin',db)
    assert api.alerts_for(user)[0]['is_read']
    assert not api.alerts_for(SimpleNamespace(id='second'))[0]['is_read']
    with pytest.raises(HTTPException):await api.acknowledge('../../outside','admin',db)
    user.role='engineer'
    with pytest.raises(HTTPException) as error:await api.operational_status('engineer',db)
    assert error.value.status_code==403

def test_repeated_health_failure_is_deduplicated_and_resolution_logged(tmp_path,monkeypatch):
    monkeypatch.setattr(ops,'STATE',tmp_path);monkeypatch.setattr(ops,'ROOT',tmp_path)
    for job in ['backup','restore']:ops.atomic(tmp_path/(job+'.json'),{'status':'ok','finished_at':ops.now()})
    monkeypatch.setattr(ops.shutil,'disk_usage',lambda _:SimpleNamespace(free=5*1024**3))
    def unavailable(*args,**kwargs):raise OSError('offline')
    monkeypatch.setattr(ops.urllib.request,'urlopen',unavailable)
    ops.health();ops.health();assert len(list((tmp_path/'alerts').glob('*.json')))==2
    class Response:
        status=200
        def __enter__(self):return self
        def __exit__(self,*args):pass
    monkeypatch.setattr(ops.urllib.request,'urlopen',lambda *a,**kw:Response())
    ops.health();assert ops.load(tmp_path/'health.json')['status']=='ok'
    assert len(list((tmp_path/'alerts').glob('*.json')))==4
