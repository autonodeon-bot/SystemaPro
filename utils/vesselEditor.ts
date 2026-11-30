import { clone, Entity, newId, VesselDocument } from './vesselDocument';
export type XY={x:number;y:number};
export type Box={x:number;y:number;w:number;h:number};
export const allEntities=(g:VesselDocument):Entity[]=>[...g.parts,...g.elements,...g.welds,...g.control_points,...g.control_zones,...(g.dimension_annotations||[])];
export const entity=(g:VesselDocument,id:string)=>allEntities(g).find(e=>e.id===id);
export const cut=(g:VesselDocument)=>g.views[0]?.cut_angle_deg||0;
export const mod=(v:number,n=360)=>((v%n)+n)%n;
export function unit(g:VesselDocument,e:Entity):XY {
  const p=e.placement||{},owner=entity(g,e.parent_id||e.owner_id);
  if(e.kind==='longitudinal')return{x:.5,y:mod(e.geometry.theta_deg-cut(g))/360};
  if(p.mode!=='physical')return{x:p.u??.5,y:p.v??.5};
  const a=mod(p.theta_deg-(owner?.kind==='shell'?cut(g):0))*Math.PI/180;
  if(owner?.kind==='shell'){const length=owner.dimensions?.length_mm;return{x:Number.isFinite(length)&&length>0?p.z_local_mm/length:.5,y:mod(p.theta_deg-cut(g))/360};}
  const diameter=owner!.dimensions?.diameter_mm,r=Number.isFinite(diameter)&&diameter>0?p.radius_projection_mm/diameter:0;
  return p.angle_convention==='visio-head-2026'?{x:.5+(owner!.side==='A'?-1:1)*r*Math.cos(a),y:.5-r*Math.sin(a)}:{x:.5+r*Math.sin(a),y:.5-r*Math.cos(a)};
}
export function placement(g:VesselDocument,e:Entity,u:number,v:number):Entity {
  const owner=entity(g,e.parent_id||e.owner_id);
  if(!owner||![u,v].every(Number.isFinite)||u<0||u>1||v<0||v>1)throw Error('Место должно оставаться внутри детали');
  const shell=owner.kind==='shell',r=Math.hypot(u-.5,.5-v);
  if(!shell&&r>.5+1e-8)throw Error('Место должно оставаться внутри контура детали');
  const p=e.placement||{};
  if(p.mode!=='physical')return{...p,mode:'schematic',u,v};
  const d=owner.dimensions?.[shell?'length_mm':'diameter_mm'];
  if(!d)throw Error('Сначала задайте размеры детали');
  const a=shell?v*360+cut(g):r<1e-9?p.theta_deg||0:(p.angle_convention==='visio-head-2026'?Math.atan2(.5-v,owner.side==='A'?.5-u:u-.5):Math.atan2(u-.5,.5-v))*180/Math.PI;
  return{...p,[shell?'z_local_mm':'radius_projection_mm']:shell?u*d:r*d,theta_deg:mod(a)};
}
export const movable=(e?:Entity)=>!!e&&!e.archived&&!e.locked&&(!!e.placement||e.kind==='longitudinal');
export function move(g:VesselDocument,id:string,p:Entity){const e=entity(g,id);if(!movable(e))throw Error('Объект заблокирован или недоступен');if(e!.kind==='longitudinal')e!.geometry={...e!.geometry,theta_deg:mod(p.theta_deg)};else e!.placement=clone(p);}
export function shift(g:VesselDocument,id:string,du:number,dv:number){const e=entity(g,id)!,p=unit(g,e);move(g,id,e.kind==='longitudinal'?{theta_deg:e.geometry.theta_deg+dv*360}:placement(g,e,p.x+du,p.y+dv));}
export const roots=(g:VesselDocument,ids:string[])=>ids.filter(id=>{const e=entity(g,id);return e&&!ids.includes(e.owner_id||e.parent_id);});
export function moveGroup(g:VesselDocument,ids:string[],id:string,p:Entity){const before=unit(g,entity(g,id)!);move(g,id,p);const after=unit(g,entity(g,id)!);for(const other of roots(g,ids).filter(i=>i!==id))shift(g,other,after.x-before.x,after.y-before.y);}
export function align(g:VesselDocument,id:string,axial=true){const e=entity(g,id)!,p=unit(g,e);move(g,id,placement(g,e,axial?.5:p.x,axial?p.y:.5));}
export function mirror(g:VesselDocument,id:string,axial=true){const e=entity(g,id)!,p=unit(g,e);move(g,id,placement(g,e,axial?1-p.x:p.x,axial?p.y:1-p.y));}
export function rotate(g:VesselDocument,id:string,degrees:number){const e=entity(g,id)!,p=unit(g,e),owner=entity(g,e.parent_id||e.owner_id);if(e.kind==='longitudinal'){shift(g,id,0,degrees/360);return;}if(owner?.kind==='shell'){move(g,id,placement(g,e,p.x,mod(p.y+degrees/360,1)));return;}const a=degrees*Math.PI/180,x=p.x-.5,y=p.y-.5;move(g,id,placement(g,e,.5+x*Math.cos(a)-y*Math.sin(a),.5+x*Math.sin(a)+y*Math.cos(a)));}
const propertyKeys=['nominal_dn_mm','opening_diameter_mm','attachment_to_vessel','end_connection','purpose','source_ref','dimensions','symbol_rotation_deg'];
export const copyProperties=(e:Entity)=>clone(Object.fromEntries(propertyKeys.filter(k=>k in e).map(k=>[k,e[k]])));
export function pasteProperties(g:VesselDocument,id:string,values:Entity){const e=entity(g,id)!;if(e.locked)throw Error('Снимите блокировку объекта');Object.assign(e,copyProperties(values));}
export function archive(g:VesselDocument,id:string,value:boolean){const e=entity(g,id)!;if(e.locked)throw Error('Снимите блокировку объекта');e.archived=value;for(const p of g.control_points.filter(p=>p.owner_id===id)){if(value&&!p.archived){p.archived=true;p.archive_owner_id=id;}else if(!value&&p.archive_owner_id===id){p.archived=false;delete p.archive_owner_id;}}}
export function duplicate(g:VesselDocument,id:string):string {
  const source=g.elements.find(e=>e.id===id);if(!source)throw Error('Дублировать можно навесной элемент');
  const points=g.control_points.filter(p=>p.owner_id===id&&!p.archived);
  if(g.elements.length>=250||g.control_points.length+points.length>500)throw Error('Превышен предел объектов');
  const e=clone(source);for(const k of ['legacy_id','legacy_nozzle','results','result','measurements','group_id','group_name'])delete e[k];
  e.id=newId();e.locked=false;e.archived=false;let name=`${source.designation} копия`,n=2;
  while(g.elements.some(e=>e.designation===name))name=`${source.designation} копия ${n++}`;e.designation=name;g.elements.push(e);
  try{shift(g,e.id,.04,0);}catch{/* Original valid placement remains. */}
  for(const p of points)g.control_points.push({id:newId(),owner_id:e.id,local_number:p.local_number,method:p.method||'УЗТ',status:'planned',placement:clone(p.placement)});
  return e.id;
}
export function captureNode(g:VesselDocument,selection:string[],name:string):Entity {
  const rootIds=roots(g,selection).filter(id=>g.elements.some(e=>e.id===id));if(!rootIds.length)throw Error('Выделите элементы узла');
  const owned=new Set(rootIds);let changed=true;
  while(changed){changed=false;for(const e of [...g.parts,...g.elements])if(owned.has(e.parent_id)&&!owned.has(e.id)){owned.add(e.id);changed=true;}}
  const elements=g.elements.filter(e=>owned.has(e.id)).map(clone),parts=g.parts.filter(e=>owned.has(e.id)).map(clone);
  for(const e of elements.filter(e=>rootIds.includes(e.id))){const p=unit(g,entity(g,e.id)!);e.parent_id='$owner';e.placement={mode:'schematic',u:p.x,v:p.y};e.group_id='$group';}
  const welds=g.welds.filter(w=>owned.has(w.geometry?.element_id)||w.connected_part_ids.every((id:string)=>owned.has(id))).map(clone);
  for(const w of welds)w.connected_part_ids=w.connected_part_ids.map((id:string)=>owned.has(id)?id:'$owner');
  const points=g.control_points.filter(p=>owned.has(p.owner_id)&&!p.archived).map(clone),zones=g.control_zones.filter(z=>welds.some(w=>w.id===z.weld_id)&&!z.archived).map(clone);
  for(const e of [...parts,...elements,...points,...zones,...welds]){for(const k of ['results','result','measurements','legacy_id','legacy_nozzle','reason'])delete e[k];e.locked=false;e.archived=false;if(points.includes(e)||zones.includes(e))e.status='planned';if(e.group_id)e.group_id='$group';}
  return{schema_version:1,kind:'vessel_node',name,root_ids:rootIds,parts,elements,welds,control_points:points,control_zones:zones};
}
export function insertNode(g:VesselDocument,node:Entity,ownerId:string):string[]{
  if(node.kind!=='vessel_node'||!g.parts.some(p=>p.id===ownerId))throw Error('Выберите деталь для установки узла');
  const keys=['parts','elements','welds','control_points','control_zones'],ids=new Map<string,string>([['$owner',ownerId],['$group',newId()]]);
  for(const key of keys)for(const e of node[key]||[])ids.set(e.id,newId());
  const remap=(v:any):any=>Array.isArray(v)?v.map(remap):v&&typeof v==='object'?Object.fromEntries(Object.entries(v).map(([k,x])=>[ids.get(k)||k,remap(x)])):typeof v==='string'?ids.get(v)||v:v;
  if(g.elements.length+node.elements.length>250||g.control_points.length+node.control_points.length>500)throw Error('Превышен предел объектов');
  for(const key of keys)for(const old of node[key]||[]){const e=remap(old);if(key==='elements'){const original=e.designation;let n=2;while(g.elements.some(x=>x.designation===e.designation))e.designation=`${original} (${n++})`;}g[key].push(e);}
  return node.root_ids.map((id:string)=>ids.get(id)!);
}
export function restoreVersion(current:VesselDocument,snapshot:VesselDocument,measured:string[],reason:string):VesselDocument {
  if(snapshot.model_id!==current.model_id)throw Error('Версия относится к другой схеме');
  const restored=clone(snapshot);
  for(const id of measured){const before=entity(current,id),after=entity(restored,id);if(!after)throw Error('Версия не содержит точку с результатом');
    if(before&&(JSON.stringify(before.placement)!==JSON.stringify(after.placement)||before.owner_id!==after.owner_id)){if(!reason.trim())throw Error('Нужна причина восстановления положения измеренной точки');(restored.revision_history||=[]).push({entity_id:id,reason,revision:current.revision,old_placement:clone(before.placement)});}}
  restored.revision=current.revision;return restored;
}
export function distance(owner:Entity,a:XY,b:XY):number|null {const d=owner.dimensions?.diameter_mm,l=owner.dimensions?.length_mm,s=owner.kind==='shell';return !d||(s&&!l)?null:Math.hypot((a.x-b.x)*(s?l:d),(a.y-b.y)*d*(s?Math.PI:1));}

export function layout(g:VesselDocument,detail='',exterior=false){
  const horizontal=g.orientation==='horizontal',width=horizontal?1190:842,height=horizontal?842:1190,rects:Record<string,Box>={},marks:Record<string,XY>={},seams:Record<string,[XY,XY]>={};
  if(detail&&g.parts.some(p=>p.id===detail)){const p=entity(g,detail)!,right=g.print_settings?.show_dimensions===false?width-100:width*.6;
    const r={x:70,y:110,w:right-70,h:height-250};if(p.kind!=='shell'){const s=Math.min(r.w,r.h);r.x+=(r.w-s)/2;r.y+=(r.h-s)/2;r.w=r.h=s;}rects[detail]=r;
  }else{
    const shells=g.parts.filter(p=>p.kind==='shell'),known=shells.every(p=>p.dimensions?.length_mm),total=shells.reduce((v,p)=>v+(known?p.dimensions.length_mm:1),0);
    const body=horizontal?{x:width*.18,y:100,w:width*.62,h:height*.68}:{x:55,y:100,w:width*.65-55,h:height-230};let cursor=0;
    for(const p of shells){const f=(known?p.dimensions.length_mm:1)/total;rects[p.id]=horizontal?{x:body.x+body.w*cursor,y:body.y,w:body.w*f,h:body.h}:{x:body.x,y:body.y+body.h*cursor,w:body.w,h:body.h*f};cursor+=f;}
    const d=horizontal?Math.min(width*.15,body.h*.8):Math.min(width*.24,height*.18);
    for(const p of g.parts.filter(p=>p.kind==='head')){const x=horizontal?width*(p.side==='A'?.09:.9):width*.83,y=horizontal?height*(p.side==='A'?.46:.37):height*(p.side==='A'?.25:.47);rects[p.id]={x:x-d/2,y:y-d/2,w:d,h:d};}
    const covers=g.parts.filter(p=>p.kind==='cover');covers.forEach((p,i)=>{const d=Math.min(width*(horizontal?.15:.24),height*.25/covers.length);rects[p.id]={x:width*(horizontal?.9:.83)-d/2,y:height*(.64+.24*(i+.5)/covers.length)-d/2,w:d,h:d};});
  }
  const project=(e:Entity,r:Box):XY=>{const p=unit(g,e),owner=entity(g,e.parent_id||e.owner_id);return owner?.kind==='shell'&&!horizontal?{x:r.x+p.y*r.w,y:r.y+p.x*r.h}:{x:r.x+(exterior&&owner?.side==='B'?1-p.x:p.x)*r.w,y:r.y+p.y*r.h};};
  const ownerBox=(e:Entity):Box|undefined=>{const owner=entity(g,e.parent_id||e.owner_id);if(!owner)return;let r=rects[owner.id];if(r)return r;r=rects[owner.parent_id];if(!r||!owner.placement)return;const at=project(owner,r),parent=entity(g,owner.parent_id)!,scale=parent.kind==='shell'?(horizontal?r.w:r.h)/(parent.dimensions?.length_mm||2000):r.w/(parent.dimensions?.diameter_mm||2000),radius=Math.max(parent.kind==='shell'&&g.control_points.some(p=>p.owner_id===owner.id)?14:9,Math.min(38,Number(owner.dimensions?.diameter_mm||owner.dn||100)*scale/2));return{x:at.x-radius,y:at.y-radius,w:radius*2,h:radius*2};};
  for(const e of [...g.elements,...g.control_points].filter(e=>!e.archived)){const r=ownerBox(e);if(r)marks[e.id]=project(e,r);}
  for(const w of g.welds){const id=w.connected_part_ids.find((id:string)=>rects[id]&&entity(g,id)?.kind==='shell'),r=rects[id];if(!r)continue;
    if(w.kind==='longitudinal'){const q=mod(w.geometry.theta_deg-cut(g))/360;seams[w.id]=horizontal?[{x:r.x,y:r.y+r.h*q},{x:r.x+r.w,y:r.y+r.h*q}]:[{x:r.x+r.w*q,y:r.y},{x:r.x+r.w*q,y:r.y+r.h}];}
    if(w.kind==='circumferential'){const start=id===w.connected_part_ids.at(-1);seams[w.id]=horizontal?[{x:start?r.x:r.x+r.w,y:r.y},{x:start?r.x:r.x+r.w,y:r.y+r.h}]:[{x:r.x,y:start?r.y:r.y+r.h},{x:r.x+r.w,y:start?r.y:r.y+r.h}];}}
  for(const w of g.welds.filter(w=>w.kind==='head_joint')){const owner=entity(g,w.connected_part_ids[0])!,r=rects[owner.id];if(!r)continue;const offset=w.geometry.offset_mm/owner.dimensions.diameter_mm*r.h,cx=r.x+r.w/2,cy=r.y+r.h/2+offset,half=Math.sqrt(Math.max(0,(r.w/2)**2-offset**2));seams[w.id]=[{x:cx-half,y:cy},{x:cx+half,y:cy}];}
  return{width,height,rects,marks,seams,ownerBox,project,horizontal,exterior};
}
export function atPlacement(g:VesselDocument,id:string,p:XY,view:ReturnType<typeof layout>):Entity {
  const e=entity(g,id)!;
  if(e.kind==='longitudinal'){const r=view.rects[e.connected_part_ids[0]];return{theta_deg:mod((view.horizontal?(p.y-r.y)/r.h:(p.x-r.x)/r.w)*360+cut(g))};}
  const r=view.ownerBox(e);if(!r)throw Error('Не найдена деталь');
  let u=(p.x-r.x)/r.w,v=(p.y-r.y)/r.h;const owner=entity(g,e.parent_id||e.owner_id)!;
  if(owner.kind==='shell'&&!view.horizontal)[u,v]=[v,u];if(owner.side==='B'&&view.exterior)u=1-u;
  return placement(g,e,u,v);
}
