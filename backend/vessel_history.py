"""Immutable committed snapshots shared by browser and mobile archive writes."""
from copy import deepcopy
import hashlib
import json
import uuid
from sqlalchemy import event, select, inspect
from sqlalchemy.orm import Session, relationship
from models import Inspection, VesselEditorAsset


def clean_snapshot(geometry):
    value=deepcopy(geometry)
    for k in ['operation_id','base_revision']:value.pop(k,None)
    value['views']=[v for v in value.get('views',[]) if v.get('kind') not in ('part_detail','section_detail')]
    return value

def fingerprint(geometry):return hashlib.sha256(json.dumps(geometry,sort_keys=True,ensure_ascii=False).encode()).hexdigest()

VesselEditorAsset.inspection=relationship(Inspection)

@event.listens_for(Session,'before_flush')
def record_snapshots(session,flush_context,instances):
    for row in list(session.new)+list(session.dirty):
        if not isinstance(row,Inspection):continue
        candidates=[*inspect(row).attrs.data.history.deleted,row.data]
        seen=set()
        for data in candidates:
            geo=((data or {}).get('base_vessel_scheme') or {}).get('geometry') or {}
            if geo.get('schema_version')!=2:continue
            snapshot=clean_snapshot(geo)
            ident=row.id or uuid.uuid4();row.id=ident
            digest=fingerprint(snapshot)
            key=(ident,str(geo.get('model_id')),geo.get('revision',0),digest)
            if key in seen:continue
            seen.add(key)
            query=select(VesselEditorAsset.id).where(VesselEditorAsset.inspection_id==ident,
                 VesselEditorAsset.model_id==str(geo.get('model_id')),VesselEditorAsset.revision==geo.get('revision',0),VesselEditorAsset.fingerprint==digest)
            if session.scalar(query) is not None:continue
            session.add(VesselEditorAsset(kind='revision',inspection=row,owner_user_id=row.updated_by or row.created_by,
                model_id=str(geo.get('model_id')),revision=geo.get('revision',0),fingerprint=digest,
                name=f"Ревизия {geo.get('revision',0)}",snapshot=snapshot))
