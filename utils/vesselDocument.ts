export type Entity = Record<string, any>;
export type VesselDocument = Entity & { schema_version: 2; model_id: string; revision: number; parts: Entity[]; elements: Entity[]; welds: Entity[]; control_points: Entity[]; control_zones: Entity[]; views: Entity[] };
export const newId = () => crypto.randomUUID();
export function exampleVessel(raw: VesselDocument): VesselDocument {
  const ids = new Map<string,string>();
  const collect = (v: any) => { if (v && typeof v === 'object') { if (typeof v.id === 'string') ids.set(v.id,newId()); Object.values(v).forEach(collect); } };
  collect(raw);
  const remap = (v: any): any => Array.isArray(v) ? v.map(remap) : v && typeof v === 'object' ? Object.fromEntries(Object.entries(v).map(([k,x]) => [ids.get(k) || k,remap(x)])) : typeof v === 'string' ? ids.get(v) || v : v;
  return orientHeadNames({...remap(raw),model_id:newId(),revision:0});
}
export const clone = <T,>(v: T): T => v === undefined ? v : JSON.parse(JSON.stringify(v));
const same = (a: any, b: any) => JSON.stringify(a) === JSON.stringify(b);
export function rebuildRings(g: VesselDocument) {
  const chain = [g.parts.find(p => p.side === 'A')!, ...g.parts.filter(p => p.kind === 'shell'), g.parts.find(p => p.side === 'B')!];
  const rings = chain.slice(1).map((part, i) => {
    const ids = [chain[i].id, part.id];
    const old = g.welds.find(w => w.kind === 'circumferential' && same(w.connected_part_ids, ids));
    return { ...old, id: old?.id || newId(), kind: 'circumferential', designation: `К${i + 1}`, connected_part_ids: ids, geometry: { boundary_index: i } };
  });
  g.welds = [...rings, ...g.welds.filter(w => w.kind !== 'circumferential')];
}
export function newVessel(): VesselDocument {
  const g = { schema_version: 2, model_id: newId(), revision: 0, units: 'mm', equipment_kind: 'vessel', orientation: 'vertical',
    coordinate_frame: { axis: 'A_to_B', view_from: 'A', clockwise: true, zero_description: '', confirmed: false },
    parts: ['A', 'B'].map(side => ({ id: newId(), kind: 'head', side, designation: `Днище ${side}`, head_type: 'elliptical', dimensions: {} })),
    elements: [], welds: [], control_points: [], control_zones: [], control_templates: [], source_documents: [],
    views: [{ id: newId(), kind: 'development', cut_angle_deg: 0, label_overrides: {} }], sections: [] } as VesselDocument;
  g.parts.push({ id: newId(), kind: 'shell', designation: 'Обечайка 1', dimensions: {} }); rebuildRings(g); return orientHeadNames(g);
}
const diskKinds = new Set(['head', 'cover']);
function placementUnit(g: VesselDocument, e: Entity) {
  const p = e.placement || {}, owner = g.parts.find(x => x.id === (e.parent_id || e.owner_id));
  if (p.mode !== 'physical') return { u: p.u ?? .5, v: p.v ?? .5 };
  if (owner?.kind === 'shell') { const length = owner.dimensions?.length_mm; return { u: Number.isFinite(length) && length > 0 ? p.z_local_mm / length : .5, v: ((p.theta_deg - (g.views[0]?.cut_angle_deg || 0)) % 360 + 360) % 360 / 360 }; }
  const diameter = owner!.dimensions?.diameter_mm, r = Number.isFinite(diameter) && diameter > 0 ? p.radius_projection_mm / diameter : 0, a = p.theta_deg * Math.PI / 180;
  return p.angle_convention === 'visio-head-2026'
    ? { u: .5 + (owner!.side === 'A' ? -1 : 1) * r * Math.cos(a), v: .5 - r * Math.sin(a) }
    : { u: .5 + r * Math.sin(a), v: .5 - r * Math.cos(a) };
}
function migrateHeadAngles(g: VesselDocument) {
  for (const e of [...g.elements, ...g.control_points]) {
    const owner = g.parts.find(p => p.id === (e.parent_id || e.owner_id)), p = e.placement;
    if (!owner || !diskKinds.has(owner.kind) || !p || p.angle_convention === 'visio-head-2026') continue;
    const old = clone(p);
    if (p.mode === 'physical') p.theta_deg = ((owner.side === 'A' ? p.theta_deg + 90 : 90 - p.theta_deg) % 360 + 360) % 360;
    p.angle_convention = 'visio-head-2026';
    if (p.mode === 'physical') (g.revision_history ||= []).push({ entity_id: e.id, reason: 'Перевод на единый отсчёт Visio без изменения положения', revision: g.revision, old_placement: old });
  }
  return g;
}
function diameterSlots(count: number) {
  const horizontal = count % 2 === 0 ? count / 2 : Math.floor(count / 2) + 1;
  const vertical = count - horizontal;
  const axis = (n: number, verticalAxis: boolean): { u: number; v: number }[] => {
    const sideCount = Math.ceil(n / 2);
    return Array.from({ length: n }, (_, i) => {
      const offset = n <= 2 ? .36 : .44 * (Math.floor(i / 2) + 1) / (sideCount + 1) * (i % 2 ? -1 : 1);
      return verticalAxis ? { u: .5, v: .5 + offset } : { u: .5 + offset, v: .5 };
    });
  };
  return [...axis(horizontal, false), ...axis(vertical, true)];
}
function avoidDiskElements(g: VesselDocument, owner: Entity, slots: { u: number; v: number }[]) {
  const obstacles = g.elements.filter(e => e.parent_id === owner.id && ['nozzle', 'manway'].includes(e.kind) && !e.archived).map(e => {
    const at = placementUnit(g, e), diameter = Number(e.opening_diameter_mm || e.nominal_dn_mm || e.dn || e.dimensions?.diameter_mm || 100);
    const radius = Math.max(.035, Math.min(.25, diameter / (owner.dimensions?.diameter_mm || 1000) / 2));
    return { ...at, clearance: radius + .025 };
  });
  const placed: { u: number; v: number }[] = [];
  return slots.map(point => {
    let next = { ...point };
    for (const obstacle of obstacles) {
      if (Math.hypot(next.u - obstacle.u, next.v - obstacle.v) >= obstacle.clearance) continue;
      const direction = next.u < obstacle.u ? -1 : 1;
      const candidates = [direction, -direction].map(sign => ({ u: obstacle.u + sign * obstacle.clearance, v: next.v }));
      const valid = candidates.filter(p => p.u >= .04 && p.u <= .96 && Math.hypot(p.u - .5, p.v - .5) <= .48 && !placed.some(q => Math.hypot(p.u - q.u, p.v - q.v) < .025));
      next = valid.sort((a, b) => Math.abs(a.u - point.u) - Math.abs(b.u - point.u))[0] || next;
    }
    placed.push(next);
    return next;
  });
}
export function pointTemplate(g: VesselDocument, owner: Entity, count: number, preservePointIds: ReadonlySet<string> = new Set()) {
  if (!Number.isInteger(count) || count < 0 || count > 100) throw Error('Количество точек: целое число от 0 до 100');
  const existing = g.control_points.filter(p => p.owner_id === owner.id), shell = owner.kind === 'shell';
  const nozzle = ['nozzle', 'manway'].includes(owner.kind), disk = diskKinds.has(owner.kind);
  const cardinal = [[.18, .5], [.82, .5], [.5, .18], [.5, .82]];
  const slots = shell
    ? Array.from({ length: count }, (_, i) => ({ u: (Math.floor(i / 4) + 1) / (Math.ceil(count / 4) + 1), v: (i % 4) / 4 }))
    : nozzle && count <= 4
      ? cardinal.slice(0, count).map(([u, v]) => ({ u, v }))
      : avoidDiskElements(g, owner, owner.kind === 'cover' && count === 6
          ? Array.from({ length: count }, (_, i) => ({ u: (i + 1) / (count + 1), v: .5 }))
          : diameterSlots(count));
  existing.forEach((p, i) => {
    p.archived = i >= count;
    if (p.archived) return;
    p.local_number = i + 1;
    if (!preservePointIds.has(p.id)) p.placement = { mode: 'schematic', u: slots[i].u, v: slots[i].v, ...(disk ? { angle_convention: 'visio-head-2026' } : {}) };
  });
  for (let i = existing.length; i < count; i++) {
    g.control_points.push({ id: newId(), kind: 'point', owner_id: owner.id, local_number: i + 1, planned_methods: ['УЗТ'], status: 'planned', placement: { mode: 'schematic', u: slots[i].u, v: slots[i].v, ...(disk ? { angle_convention: 'visio-head-2026' } : {}) } });
  }
  let n = 1;
  g.parts.filter(p => p.kind === 'shell').forEach(p => g.control_points.filter(x => x.owner_id === p.id && !x.archived).forEach(x => { x.body_number = n++; }));
}
export type Conflict = { key: string; id?: string; local: any; remote: any; path?: Array<string | number>; localPresent?: boolean; remotePresent?: boolean };
const deleted = Symbol('deleted');
const isMap = (value: any): value is Entity => !!value && typeof value === 'object' && !Array.isArray(value);
const isEntityList = (value: any): value is Entity[] => Array.isArray(value) && value.every(e => isMap(e) && e.id != null);
function mergeMap(base: Entity, local: Entity, remote: Entity, key: string, id: string | undefined, path: Array<string | number>, basePresent: boolean, conflicts: Conflict[]): Entity {
  const result: Entity = clone(remote);
  for (const field of new Set([...Object.keys(base), ...Object.keys(local), ...Object.keys(remote)])) {
    const hasBase = basePresent && Object.prototype.hasOwnProperty.call(base, field);
    const value = mergeValue(hasBase ? base[field] : undefined, local[field], remote[field], key, id, [...path, field], hasBase, Object.prototype.hasOwnProperty.call(local, field), Object.prototype.hasOwnProperty.call(remote, field), conflicts);
    if (value === deleted) delete result[field]; else result[field] = value;
  }
  return result;
}
function mergeValue(base: any, local: any, remote: any, key: string, id: string | undefined, path: Array<string | number>, basePresent: boolean, localPresent: boolean, remotePresent: boolean, conflicts: Conflict[]): any {
  if (!localPresent && !remotePresent) return deleted;
  if (localPresent && remotePresent) {
    if (same(local, base)) return clone(remote);
    if (same(remote, base) || same(local, remote)) return clone(local);
    if (isMap(local) && isMap(remote)) return mergeMap(isMap(base) ? base : {}, local, remote, key, id, path, basePresent && isMap(base), conflicts);
    conflicts.push({ key, id, local, remote, path, localPresent, remotePresent });
    return clone(remote);
  }
  if (!localPresent) {
    if (!basePresent) return clone(remote);
    if (same(remote, base)) return deleted;
    conflicts.push({ key, id, local, remote, path, localPresent: false, remotePresent });
    return clone(remote);
  }
  if (!basePresent) return clone(local);
  if (same(local, base)) return clone(local);
  conflicts.push({ key, id, local, remote, path, localPresent, remotePresent: false });
  return clone(local);
}
function mergeList(base: any, local: Entity[], remote: Entity[], key: string, conflicts: Conflict[]): Entity[] {
  const baseList: Entity[] = Array.isArray(base) ? base : [];
  const bm = new Map(baseList.map(e => [e.id, e])), lm = new Map(local.map(e => [e.id, e])), rm = new Map(remote.map(e => [e.id, e]));
  const ids = [...rm.keys(), ...local.map(e => e.id).filter(id => !rm.has(id)), ...baseList.map(e => e.id).filter(id => !rm.has(id) && !lm.has(id))];
  const result: Entity[] = [];
  for (const id of ids) {
    const be = bm.get(id), le = lm.get(id), re = rm.get(id);
    let chosen: Entity | undefined;
    if (le && re) {
      if (!be) chosen = mergeMap({}, le, re, key, id, [], false, conflicts);
      else if (same(le, be)) chosen = clone(re);
      else if (same(re, be) || same(le, re)) chosen = clone(le);
      else chosen = mergeMap(be, le, re, key, id, [], true, conflicts);
    } else if (le) {
      if (!be || same(le, be)) chosen = clone(le);
      else { conflicts.push({ key, id, local: le, remote: undefined, localPresent: true, remotePresent: false }); chosen = clone(le); }
    } else if (re) {
      if (!be || same(re, be)) chosen = clone(re);
      else { conflicts.push({ key, id, local: undefined, remote: re, localPresent: false, remotePresent: true }); chosen = clone(re); }
    }
    if (chosen) result.push(chosen);
  }
  return result;
}
/** Three-way comparison by stable entity ID; unresolved conflicts require a human choice. */
export function mergeVessel(base: VesselDocument, local: VesselDocument, remote: VesselDocument) {
  if (local.model_id !== remote.model_id) throw new Error('Другой сосуд: нельзя объединять разные модели');
  const merged = clone(remote), conflicts: Conflict[] = [];
  for (const key of new Set([...Object.keys(base), ...Object.keys(local), ...Object.keys(remote)])) {
    if (['revision','base_revision','operation_id','diagnostics'].includes(key)) continue;
    const value = isEntityList(local[key]) && isEntityList(remote[key])
      ? mergeList(base[key], local[key], remote[key], key, conflicts)
      : mergeValue(base[key], local[key], remote[key], key, undefined, [], Object.prototype.hasOwnProperty.call(base, key), Object.prototype.hasOwnProperty.call(local, key), Object.prototype.hasOwnProperty.call(remote, key), conflicts);
    if (value === deleted) delete merged[key]; else merged[key] = value;
  }
  merged.base_revision = remote.revision;
  merged.revision = Math.max(local.revision, remote.revision) + 1;
  merged.operation_id = newId();
  return { merged, conflicts };
}
function choosePath(target: Entity, path: Array<string | number>, value: any) {
  const [key, ...rest] = path;
  if (!rest.length) { if (value === undefined) delete target[key]; else target[key] = clone(value); return; }
  if (isMap(target[key])) choosePath(target[key], rest, value);
}
export function chooseConflict(g: VesselDocument, c: Conflict, value: any) {
  if (c.id) {
    const list = g[c.key] as Entity[], index = list.findIndex(e => e.id === c.id);
    if (!c.path?.length) {
      if (index >= 0) { if (value === undefined) list.splice(index, 1); else list[index] = clone(value); }
      else if (value !== undefined) list.push(clone(value));
    } else if (index >= 0) choosePath(list[index], c.path, value);
  } else if (!c.path?.length) { if (value === undefined) delete g[c.key]; else g[c.key] = clone(value); }
  else if (isMap(g[c.key])) choosePath(g[c.key], c.path, value);
}

export const recommendedNozzlePoints=(dn:number|null|undefined)=>dn && dn>0?(dn<150?2:4):null;
export function applyLibrary(g:VesselDocument, preset:string, owner:Entity):string {
 const add=(kind:string,parent=owner.id)=>{const e={id:newId(),kind,parent_id:parent,designation:`${kind==='manway'?'Л':'Э'}${g.elements.length+1}`,placement:{mode:'schematic',u:.5,v:.5,...(diskKinds.has(g.parts.find(p=>p.id===parent)?.kind || '')?{angle_convention:'visio-head-2026'}:{})},library_preset:preset} as Entity;g.elements.push(e);return e;};
 if(preset.startsWith('nozzle_')||preset==='support') {
  const e=add(preset==='support'?'support':'nozzle');
  if(preset!=='support'&&preset!=='nozzle_none') {
   e.nominal_dn_mm=preset.includes('small')?100:150;pointTemplate(g,e,recommendedNozzlePoints(e.nominal_dn_mm)!);
   const w={id:newId(),kind:'attachment',designation:`Шов ${e.designation}`,connected_part_ids:[owner.id],geometry:{element_id:e.id}};g.welds.push(w);
   g.control_zones.push({id:newId(),kind:'weld_zone',designation:`${g.control_zones.length+1} уч.`,weld_id:w.id,planned_methods:[...(preset.endsWith('combined')?['УЗК']:[]),'ПВК'],coverage:{kind:'whole'}});
  } return e.id;
 }
 if(preset==='cover') {const man=owner.kind==='manway'?owner:add('manway');let cover=g.parts.find(p=>p.parent_id===man.id);if(!cover){cover={id:newId(),kind:'cover',parent_id:man.id,designation:`Крышка ${man.designation}`,dimensions:{}};g.parts.push(cover);}pointTemplate(g,cover,6);if(!g.elements.some(e=>e.parent_id===cover!.id)){for(let i=0;i<2;i++){const id=applyLibrary(g,i===0?'nozzle_large':'nozzle_large_combined',cover);g.elements.find(e=>e.id===id)!.placement={mode:'schematic',u:.5,v:i===0?.3:.7,angle_convention:'visio-head-2026'};}}pointTemplate(g,cover,6);return cover.id;}
 if(preset==='point'){const p={id:newId(),kind:'point',owner_id:owner.id,local_number:g.control_points.filter(p=>p.owner_id===owner.id).length+1,planned_methods:['УЗТ'],placement:{mode:'schematic',u:.5,v:.5,...(diskKinds.has(owner.kind)?{angle_convention:'visio-head-2026'}:{})}};g.control_points.push(p);return p.id;}
 if(preset==='longitudinal') {const shell=owner.kind==='shell';const w={id:newId(),kind:shell?'longitudinal':'head_joint',designation:`П${g.welds.filter(w=>w.kind!=='circumferential').length+1}`,connected_part_ids:[owner.id],geometry:shell?{theta_deg:0}:{offset_mm:0}};g.welds.push(w);return w.id;}
 const w=g.welds.includes(owner)?owner:g.welds.find(w=>w.connected_part_ids.includes(owner.id)&&(preset.includes('ring')?w.kind==='circumferential':w.kind!=='circumferential'));
 if(!w)throw Error('Сначала выберите соответствующий шов');
 if(preset==='ring')return w.id;
 if(preset==='profile'){(g.sections||=[]).push({id:newId(),kind:'weld_profile',owner_id:w.id,designation:'А–А',method:'ТВ',positions:['Основной металл','ЗТВ','Шов','ЗТВ','Основной металл']});return w.id;}
 const z={id:newId(),kind:'weld_zone',designation:`${g.control_zones.length+1} уч.`,weld_id:w.id,planned_methods:['УЗК','ПВК'],coverage:{kind:'whole'}};g.control_zones.push(z);return z.id;
}

export function orientHeadNames(g:VesselDocument):VesselDocument {
 const names=new Set(['левое днище','правое днище','верхнее днище','нижнее днище','днище a','днище b','днище а','днище в']);
 for(const p of g.parts) if(p.kind==='head' && names.has(String(p.designation).trim().toLowerCase())) p.designation=g.orientation==='vertical'?(p.side==='A'?'Верхнее днище':'Нижнее днище'):(p.side==='A'?'Левое днище':'Правое днище');
 return migrateHeadAngles(g);
}
