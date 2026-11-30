"""Lossless vessel document validation and projection. No inferred measurements."""
from __future__ import annotations

from copy import deepcopy
import io
import math
from typing import Any


def finite(value: Any, name: str, *, positive=False) -> float:
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
        raise ValueError(f'{name}: finite number required')
    if positive and value <= 0:
        raise ValueError(f'{name}: positive number required')
    return float(value)


def migrate_head_angles(g: dict) -> dict:
    for e in g.get('elements', []) + g.get('control_points', []):
        owner = next((p for p in g['parts'] if p['id'] == e.get('parent_id', e.get('owner_id'))), None)
        p = e.get('placement')
        if not owner or owner.get('kind') not in ('head', 'cover') or not isinstance(p, dict) or p.get('angle_convention') == 'visio-head-2026':
            continue
        old = deepcopy(p)
        if p.get('mode') == 'physical':
            theta = finite(p.get('theta_deg'), 'theta_deg')
            p['theta_deg'] = ((theta + 90 if owner.get('side') == 'A' else 90 - theta) % 360)
        p['angle_convention'] = 'visio-head-2026'
        if p.get('mode') == 'physical':
            g.setdefault('revision_history', []).append(dict(entity_id=e['id'],
                reason='Перевод на единый отсчёт Visio без изменения положения',
                revision=g['revision'], old_placement=old))
    return g


def normalize_v2(raw: dict) -> dict:
    g = deepcopy(raw)
    if g.get('schema_version') != 2:
        raise ValueError('Unsupported schema_version')
    if not g.get('model_id') or not isinstance(g.get('revision'), int) or g['revision'] < 0:
        raise ValueError('model_id and nonnegative revision required')
    if g.get('orientation') not in ('horizontal', 'vertical'):
        raise ValueError('Invalid orientation')
    ids = {}
    for key, maximum in [('parts', 300), ('elements', 250), ('welds', 200),
                         ('control_points', 500), ('control_zones', 1000), ('dimension_annotations', 200)]:
        items = g.setdefault(key, [])
        if not isinstance(items, list) or len(items) > maximum:
            raise ValueError(f'{key}: invalid collection or too many entries')
        for e in items:
            if not isinstance(e, dict) or not isinstance(e.get('id'), str) or not e['id'] or e['id'] in ids:
                raise ValueError(f'{key}: unique id required')
            ids[e['id']] = e
    from vessel_sheet import orient_head_names
    orient_head_names(g)
    shells = [p for p in g['parts'] if p['kind'] == 'shell']
    if not 1 <= len(shells) <= 20:
        raise ValueError('1..20 shells required')
    heads = [p for p in g['parts'] if p['kind'] == 'head']
    if sorted(p.get('side', '') for p in heads) != ['A', 'B']:
        raise ValueError('Heads A and B required')
    diagnostics = []
    def warn(e, field, message):
        diagnostics.append(dict(entity_id=e.get('id'), field=field, severity='warning', message=message))
    for p in g['parts']:
        if p['kind'] not in ('shell', 'head', 'cover'):
            raise ValueError('Unknown part kind')
        for key, value in p.get('dimensions', {}).items():
            if value is not None:
                finite(value, key, positive=True)
        if p['kind'] == 'cover' and ids.get(p.get('parent_id'), {}).get('kind') != 'manway':
            raise ValueError('Cover must belong to a manway')
        if not p.get('dimension_source'):
            warn(p, 'dimensions', 'Источник размеров не подтверждён')
    part_ids = {p['id'] for p in g['parts']}
    migrate_head_angles(g)
    settings = g.get('print_settings', {})
    if not isinstance(settings, dict) or settings.get('paper', 'auto') not in ('auto', 'A4', 'A3'):
        raise ValueError('Invalid print settings')
    details = settings.get('detail_ids', [])
    if not isinstance(details, list) or any(not isinstance(i, str) or i not in part_ids for i in details):
        raise ValueError('Print details must reference vessel parts')
    settings['detail_ids'] = list(dict.fromkeys(details))
    if 'show_dimensions' in settings and not isinstance(settings['show_dimensions'], bool):
        raise ValueError('show_dimensions must be boolean')
    g['print_settings'] = settings
    for e in g['elements'] + g['control_points']:
        owner = ids.get(e.get('parent_id', e.get('owner_id')))
        if owner is None or owner is e:
            raise ValueError(f'{e["id"]}: unknown owner')
        if e in g['elements'] and owner['id'] not in part_ids:
            raise ValueError('Element must belong to a part')
        p = e.get('placement', {})
        if p.get('mode') == 'schematic':
            for axis in ('u', 'v'):
                if not 0 <= finite(p.get(axis), axis) <= 1:
                    raise ValueError('Schematic coordinate outside 0..1')
        elif p.get('mode') == 'physical':
            p['theta_deg'] = finite(p.get('theta_deg'), 'theta_deg') % 360
            shell = owner['kind'] == 'shell'
            coordinate = 'z_local_mm' if shell else 'radius_projection_mm'
            distance = finite(p.get(coordinate), coordinate)
            limit = owner.get('dimensions', {}).get('length_mm' if shell else 'diameter_mm')
            if limit is None or distance < 0 or distance > limit / (1 if shell else 2):
                raise ValueError(f'{e["id"]}: coordinate outside owner or missing dimension')
        else:
            raise ValueError('Unknown placement mode')
    for w in g['welds']:
        connected = w.get('connected_part_ids', [])
        if not connected or any(i not in part_ids for i in connected):
            raise ValueError('Weld references missing part')
        if w['kind'] == 'circumferential' and len(connected) != 2:
            raise ValueError('Ring weld must connect exactly two parts')
        if w['kind'] == 'head_joint':
            owner=ids[connected[0]]
            diameter=owner.get('dimensions',{}).get('diameter_mm')
            if owner['kind'] not in ('head','cover') or not diameter or abs(finite(w.get('geometry',{}).get('offset_mm'),'head seam offset')) >= diameter/2:
                raise ValueError('Head seam must be inside a dimensioned disk')
        if w['kind'] == 'longitudinal':
            w['geometry']['theta_deg'] = finite(w.get('geometry', {}).get('theta_deg'), 'weld angle') % 360
        if w['kind'] == 'attachment':
            element=ids.get(w.get('geometry',{}).get('element_id'))
            if not element or element.get('parent_id') not in connected:
                raise ValueError('Attachment weld must reference its own element')
    weld_ids = {w['id'] for w in g['welds']}
    for z in g['control_zones']:
        if z.get('weld_id') not in weld_ids:
            raise ValueError('Zone references missing weld')
        if not z.get('planned_methods') or any(m not in ('УЗК', 'МК', 'ПВК', 'ВИК', 'ТВ') for m in z['planned_methods']):
            raise ValueError('Invalid control method')
        c = z.get('coverage', {})
        if c.get('kind') == 'sector':
            a, b = finite(c.get('start'), 'sector start'), finite(c.get('end'), 'sector end')
            c['start'], c['end'] = a % 360, b % 360
            c['span_deg'] = (b-a) % 360
            if c['span_deg'] == 0:
                raise ValueError('Use whole coverage for a full circle')
        elif c.get('kind') == 'interval':
            a, b = finite(c.get('start'), 'start'), finite(c.get('end'), 'end')
            if not 0 <= a < b <= 1:
                raise ValueError('Interval must satisfy 0 <= start < end <= 1')
        elif c.get('kind') != 'whole':
            raise ValueError('Invalid coverage')
    for annotation in g['dimension_annotations']:
        if annotation.get('kind') != 'dimension' or annotation.get('owner_id') not in part_ids:
            raise ValueError('Dimension references missing part')
        if not isinstance(annotation.get('label',''),str) or len(annotation.get('label',''))>200:
            raise ValueError('Dimension label is too long')
        if abs(finite(annotation.get('offset',20),'dimension offset'))>1000:raise ValueError('Dimension offset outside limits')
        for end in ('a','b'):
            point=annotation.get(end,{})
            if not isinstance(point,dict) or any(not 0<=finite(point.get(axis),'dimension coordinate')<=1 for axis in ('u','v')):
                raise ValueError('Dimension coordinate outside 0..1')
    for section in g.get('sections', []):
        owner = ids.get(section.get('owner_id'))
        if not owner or section.get('kind') not in ('ovality','weld_profile'):
            raise ValueError('Section references missing owner or has invalid kind')
        if section['kind'] == 'ovality':
            length = owner.get('dimensions',{}).get('length_mm')
            if owner['kind'] != 'shell' or length is None or not 0 <= finite(section.get('z_local_mm'),'section position') <= length:
                raise ValueError('Ovality section must be inside a dimensioned shell')
    # Detect cycles through nested covers/elements before projection.
    for e in g['parts'] + g['elements']:
        seen = set()
        current = e
        while current.get('parent_id'):
            if current['id'] in seen:
                raise ValueError('Cyclic ownership')
            seen.add(current['id'])
            current = ids[current['parent_id']]
    if not g.get('coordinate_frame', {}).get('confirmed'):
        warn({}, 'coordinate_frame', 'Подтвердите ноль и направление отсчёта')
    g['diagnostics'] = diagnostics
    return g


def position(e: dict, owner: dict, cut: float = 0) -> tuple[float, float]:
    p = e['placement']
    if p['mode'] == 'schematic':
        return p['u'], p['v']
    angle = (p['theta_deg']-(cut if owner['kind']=='shell' else 0)) % 360
    if owner['kind'] == 'shell':
        return p['z_local_mm']/owner['dimensions']['length_mm'], angle/360
    r = p['radius_projection_mm']/owner['dimensions']['diameter_mm']
    if p.get('angle_convention') == 'visio-head-2026':
        sign = -1 if owner.get('side') == 'A' else 1
        return .5+sign*r*math.cos(math.radians(angle)), .5-r*math.sin(math.radians(angle))
    return .5+r*math.sin(math.radians(angle)), .5-r*math.cos(math.radians(angle))


def render_v2(g: dict, width: int, height: int, *, detail: str | None = None, layer: str | None = None, vector_canvas=None, svg=False, exterior_b=False, print_rows=None, print_overview=()):
    from PIL import Image, ImageDraw
    from vessel_scheme_renderer import _font
    from vessel_elements import draw_symbol
    img = Image.new('RGB', (width, height), 'white')
    d = ImageDraw.Draw(img)
    if vector_canvas is not None or svg:
        from vessel_vector import VectorDraw
        d=VectorDraw(width,height,vector_canvas)
    printing = print_rows is not None or print_overview
    overview_details = set(print_overview)
    d = SheetDrawing(d, width, height, _font, minimum_size=15 if printing else 9)
    font = _font(14)
    from vessel_sheet import orient_head_names
    g = migrate_head_angles(orient_head_names(deepcopy(g)))
    horizontal = g['orientation'] == 'horizontal'
    cut = (g.get('views') or [{}])[0].get('cut_angle_deg', 0)
    parts = {p['id']: p for p in g['parts']}
    entities = {e['id']: e for e in g['parts']+g['elements']}
    rects = {}
    if detail in parts:
        dimensioned = (g.get('print_settings') or {}).get('show_dimensions', True)
        right = width*.51 if print_rows is not None else width*.60 if dimensioned else width-100
        rects[detail] = (70, 110, right, height-140)
        if parts[detail]['kind'] != 'shell':
            r = min(right-70, height-250)/2
            cx = (70+right)/2
            rects[detail] = (cx-r, height/2-r, cx+r, height/2+r)
    else:
        shells = [p for p in g['parts'] if p['kind'] == 'shell']
        known = all(p.get('dimensions', {}).get('length_mm') for p in shells)
        lengths = [p['dimensions']['length_mm'] if known else 1 for p in shells]
        body = (width*.18, 100, width*.80, 100+height*.68) if horizontal else (55, 100, width*.65, height-130)
        cursor = 0
        for p, length in zip(shells, lengths):
            a, b = cursor/sum(lengths), (cursor+length)/sum(lengths)
            x1,y1,x2,y2 = body
            rects[p['id']] = (x1+(x2-x1)*a,y1,x1+(x2-x1)*b,y2) if horizontal else (x1,y1+(y2-y1)*a,x2,y1+(y2-y1)*b)
            cursor += length
        diameter = min(width*.15, (height-250)*.8) if horizontal else min(width*.24, height*.18)
        for p in parts.values():
            if p['kind'] != 'head': continue
            a = p['side'] == 'A'
            cx,cy = (width*(.09 if a else .90), height*(.46 if a else .37)) if horizontal else (width*.83,height*(.25 if a else .47))
            rects[p['id']] = (cx-diameter/2,cy-diameter/2,cx+diameter/2,cy+diameter/2)
        covers = [p for p in parts.values() if p['kind']=='cover']
        for i,p in enumerate(covers):
            diameter=min(width*(.15 if horizontal else .24),height*.25/len(covers));cx=width*(.90 if horizontal else .83);cy=height*(.64+.24*(i+.5)/len(covers))
            rects[p['id']] = (cx-diameter/2,cy-diameter/2,cx+diameter/2,cy+diameter/2)
    def radius(e, rect):
        owner=entities[e['parent_id']]; dims=owner.get('dimensions',{})
        scale=((rect[2]-rect[0] if horizontal else rect[3]-rect[1])/(dims.get('length_mm') or 2000)) if owner['kind']=='shell' else (rect[2]-rect[0])/(dims.get('diameter_mm') or 2000)
        try: diameter=float(e.get('dimensions',{}).get('diameter_mm') or e.get('dn') or 100)
        except (ValueError,TypeError):diameter=100
        return max(14 if owner['kind']=='shell' and any(p['owner_id']==e['id'] for p in g['control_points']) else 9,min(38,diameter*scale/2))
    d.text((20,12),f'Сосуд • рев. {g["revision"]} • {parts[detail]["designation"] if detail in parts else "Общий вид"} • {layer or "Все методы"}',font=_font(18),fill='black')
    d.text((20,40),f'A → B · со стороны A · по часовой стрелке · разрез {cut}°',font=font,fill='black')
    if detail in parts:
        dims=parts[detail].get('dimensions',{})
        dim_text=' · '.join(f'{label}: {dims.get(key) or "не задано"} мм' for key,label in [('length_mm','Длина'),('diameter_mm','Диаметр'),('thickness_mm','Толщина')])
    else:
        lengths=[p.get('dimensions',{}).get('length_mm') for p in parts.values() if p['kind']=='shell']
        dim_text=f'Длина корпуса: {sum(lengths) if all(lengths) else "не задана"} мм · обечаек: {len(lengths)}'
    d.text((20,64),dim_text,font=font,fill='black')
    for id,r in rects.items():
        if svg: d.begin_entity(id)
        if parts[id]['kind']=='shell': d.rectangle(r,outline='black',width=2)
        else: d.ellipse(r,outline='black',width=2)
        title=parts[id]['designation'];at=(r[0]+6,r[1]+6 if parts[id]['kind']=='shell' else r[3]+4)
        if not horizontal and detail is None and parts[id]['kind']=='shell':title=title.replace('Обечайка','Об.');at=(5,(r[1]+r[3])/2)
        d.text(at,title,font=_font(10 if parts[id]['kind']=='shell' else 14),fill='black')
        if detail and parts[id]['kind'] in ('head','cover'):
            modern=all(e.get('placement',{}).get('angle_convention')!='legacy' for e in g['elements']+g['control_points'] if e.get('parent_id',e.get('owner_id'))==id)
            side=parts[id].get('side');labels=['90°','180°' if side=='A' else '0°','270°','0°' if side=='A' else '180°'] if modern else ['0°','90°','180°','270°']
            cx=(r[0]+r[2])/2;cy=(r[1]+r[3])/2
            for label,at in zip(labels,[(cx,r[1]-18),(r[2]+4,cy),(cx,r[3]-18),(r[0]-35,cy)]):d.text(at,label,font=_font(11),fill='black')
        if svg: d.end_entity()
    for section in g.get('sections',[]):
        if section.get('kind') != 'ovality' or section['owner_id'] not in rects:continue
        owner=parts[section['owner_id']];x1,y1,x2,y2=rects[owner['id']]
        q=section['z_local_mm']/owner['dimensions']['length_mm']
        a,b=((x1+(x2-x1)*q,y1),(x1+(x2-x1)*q,y2)) if horizontal else ((x1,y1+(y2-y1)*q),(x2,y1+(y2-y1)*q))
        for i in range(0,24,2):
            d.line([(a[0]+(b[0]-a[0])*i/24,a[1]+(b[1]-a[1])*i/24),(a[0]+(b[0]-a[0])*(i+1)/24,a[1]+(b[1]-a[1])*(i+1)/24)],fill='gray')
        d.text((a[0]+4,a[1]+18) if horizontal else (b[0]+5,b[1]-15),section['designation'],font=_font(11),fill='black')
    for w in g['welds']:
        if w['kind']=='attachment':continue
        ids=[i for i in w['connected_part_ids'] if i in rects and parts[i]['kind']=='shell']
        if w['kind']=='head_joint':
            owner=parts[w['connected_part_ids'][0]];r=rects.get(owner['id'])
            if r:
                offset=w['geometry']['offset_mm']/owner['dimensions']['diameter_mm']*(r[3]-r[1]);cx=(r[0]+r[2])/2;cy=(r[1]+r[3])/2+offset
                half=math.sqrt(max(0,((r[2]-r[0])/2)**2-offset**2))
                d.line([(cx-half,cy),(cx+half,cy)],fill='black',width=2);d.text((cx+8,cy+3),w['designation'],font=_font(11),fill='black')
            continue
        if not ids: continue
        x1,y1,x2,y2=rects[ids[0]]
        if w['kind']=='longitudinal':
            q=((w['geometry']['theta_deg']-cut)%360)/360
            a,b=((x1,y1+(y2-y1)*q),(x2,y1+(y2-y1)*q)) if horizontal else ((x1+(x2-x1)*q,y1),(x1+(x2-x1)*q,y2))
        else:
            first=ids[0]==w['connected_part_ids'][-1]
            a,b=((x1 if first else x2,y1),(x1 if first else x2,y2)) if horizontal else ((x1,y1 if first else y2),(x2,y1 if first else y2))
        d.line([a,b],fill='black',width=2)
        label_at=(a[0]+3,a[1]-20) if w['kind']=='circumferential' else ((a[0]+b[0])/2-10,a[1]+4 if q>.65 else a[1]-18) if horizontal else (a[0]+4,(a[1]+b[1])/2)
        d.text(label_at,w['designation'],font=_font(12),fill='black')
        for z in g['control_zones']:
            if z['weld_id']!=w['id'] or (layer and layer not in z['planned_methods']):continue
            coverage=z['coverage'];whole=coverage['kind']=='whole'
            sector=coverage['kind']=='sector'
            start=0 if whole else ((coverage['start']-cut)%360/360 if sector else coverage['start'])
            span=1 if whole else ((coverage['end']-coverage['start'])%360/360 if sector else coverage['end']-coverage['start'])
            segments=[(start,min(1,start+span))]
            if start+span>1:segments.append((0,start+span-1))
            for lo,hi in segments:
                ax,ay=a[0]+(b[0]-a[0])*lo,a[1]+(b[1]-a[1])*lo
                bx,by=a[0]+(b[0]-a[0])*hi,a[1]+(b[1]-a[1])*hi
                bounds=(ax,ay-6,bx,by+6) if abs(b[0]-a[0])>abs(b[1]-a[1]) else (ax-6,ay,bx+6,by)
                d.rectangle(bounds,fill='#eeeeee',outline='black',width=1)
            step=7/max(1,math.hypot(b[0]-a[0],b[1]-a[1]))
            for i in range(int(span/step)+1):
                q=(start+i*step)%1
                x,y=a[0]+(b[0]-a[0])*q,a[1]+(b[1]-a[1])*q
                d.line([(x-5,y-5),(x+5,y+5)],fill='black',width=2)
                if any(m in z['planned_methods'] for m in ('ПВК','МК')):
                    d.line([(x-5,y+5),(x+5,y-5)],fill='black',width=1)
            mid=(start+span/2)%1
            mx,my=a[0]+(b[0]-a[0])*mid,a[1]+(b[1]-a[1])*mid
            along_x=abs(b[0]-a[0])>abs(b[1]-a[1])
            tx,ty=(mx-48,my-36) if along_x else (mx+14,my-20)
            d.line([(mx,my-7 if along_x else my),(tx+8,ty+13)],fill='black',width=1)
            d.text((tx,ty),z['designation']+' · '+ '/'.join(z['planned_methods']),font=_font(11),fill='black')
    for annotation in g.get('dimension_annotations',[]):
        if annotation.get('archived'):continue
        owner=parts[annotation['owner_id']];r=rects.get(owner['id'])
        if r is None:continue
        def project_dimension(point):
            u,v=point['u'],point['v']
            if exterior_b and owner.get('side')=='B':u=1-u
            if owner['kind']=='shell' and not horizontal:u,v=v,u
            return r[0]+u*(r[2]-r[0]),r[1]+v*(r[3]-r[1])
        a,b=project_dimension(annotation['a']),project_dimension(annotation['b']);dx,dy=b[0]-a[0],b[1]-a[1];length=math.hypot(dx,dy) or 1
        nx,ny=-dy/length,dx/length;offset=annotation.get('offset',20)
        A,B=(a[0]+nx*offset,a[1]+ny*offset),(b[0]+nx*offset,b[1]+ny*offset)
        if svg:d.begin_entity(annotation['id'])
        d.line([a,(A[0]+nx*5,A[1]+ny*5)],fill='gray');d.line([b,(B[0]+nx*5,B[1]+ny*5)],fill='gray');d.line([A,B],fill='black')
        for x,y in (A,B):d.line([(x-nx*5,y-ny*5),(x+nx*5,y+ny*5)],fill='black')
        text=annotation.get('label','').strip()
        if not text:
            dims=owner.get('dimensions',{});diameter=dims.get('diameter_mm');axial=dims.get('length_mm') if owner['kind']=='shell' else diameter
            if diameter and axial:
                mm=math.hypot((annotation['a']['u']-annotation['b']['u'])*axial,(annotation['a']['v']-annotation['b']['v'])*diameter*(math.pi if owner['kind']=='shell' else 1))
                text=f'{mm:.1f} мм'
            else:text='Размер не задан'
        d.text(((A[0]+B[0])/2,(A[1]+B[1])/2-18),text,font=_font(11),fill='black')
        if svg:d.end_entity()
    marks={}
    label_boxes=[]
    for e in g['elements']+g['control_points']:
        if e.get('archived'):continue
        owner=entities[e.get('parent_id',e.get('owner_id'))]
        r=rects.get(owner['id'])
        if r is None and owner['id'] in marks:
            x,y=marks[owner['id']];rr=radius(owner,rects[owner['parent_id']]);r=(x-rr,y-rr,x+rr,y+rr)
        if r is None:continue
        u,v=position(e,owner,cut)
        if exterior_b and owner.get('side')=='B':u=1-u
        if owner['kind']=='shell' and not horizontal:u,v=v,u
        x,y=r[0]+u*(r[2]-r[0]),r[1]+v*(r[3]-r[1]);marks[e['id']]=(x,y)
        point='owner_id' in e
        if point and layer and layer!='УЗТ':continue
        if svg: d.begin_entity(e['id'])
        if point:
            d.line([(x-3,y-3),(x+3,y+3)],fill='black',width=2);d.line([(x-3,y+3),(x+3,y-3)],fill='black',width=2);label=str(e.get('body_number',e['local_number']))
        else:
            if e['kind'] in ('nozzle','manway'):
                rr=radius(e,r);d.ellipse((x-rr,y-rr,x+rr,y+rr),outline='black',width=1)
                if e['kind']=='manway':d.ellipse((x-rr*.87,y-rr*.87,x+rr*.87,y+rr*.87),outline='black',width=1)
                d.line([(x-rr-4,y),(x+rr+4,y)],fill='gray');d.line([(x,y-rr-4),(x,y+rr+4)],fill='gray')
            elif e['kind']=='support':d.rectangle((x-6,y-20,x+6,y+20),outline='black',fill='black',width=1)
            else:draw_symbol(d,x,y,e['kind'],rotation=e.get('symbol_rotation_deg',0))
            label=e['designation']
            for w in g['welds']:
                if w['kind']!='attachment' or w['geometry']['element_id']!=e['id']:continue
                for z in g['control_zones']:
                    if z['weld_id']!=w['id'] or (layer and layer not in z['planned_methods']):continue
                    rr=radius(e,r)+3
                    for i in range(72):
                        angle=i*5;cov=z['coverage']
                        if cov['kind']=='sector' and (angle-cov['start'])%360>(cov['end']-cov['start'])%360:continue
                        a=math.radians(angle)
                        d.line([(x+rr*math.sin(a),y-rr*math.cos(a)),(x+(rr+4)*math.sin(a+.03),y-(rr+4)*math.cos(a+.03))],fill='black')
                        if any(m in z['planned_methods'] for m in ('ПВК','МК')):
                            d.line([(x+rr*math.sin(a),y-rr*math.cos(a)),(x+(rr+4)*math.sin(a-.06),y-(rr+4)*math.cos(a-.06))],fill='black')
                    d.text((x+rr+8,y+rr),z['designation']+' '+ '/'.join(z['planned_methods']),font=_font(9),fill='black')
        if print_rows is not None or (print_overview and (point or owner['id'] in overview_details)):
            if svg: d.end_entity()
            continue
        offset=(g.get('views') or [{}])[0].get('label_overrides',{}).get(e['id'],{})
        dx,dy=offset.get('dx',-3 if point else -20),offset.get('dy',-16 if point else -30)
        if point and owner['kind'] not in ('shell','head','cover') and not offset:
            dx,dy={1:(-12,-5),2:(5,-5),3:(-3,-16),4:(-3,6)}.get(e['local_number'],(5,-12))
        tx,ty=x+dx,y+dy
        label_width=max(14,len(label)*8)
        label_height=16
        if not offset and not point:
            for attempt in range(30):
                box=(tx,ty,tx+label_width,ty+label_height)
                if not any(box[0]<b[2]+3 and box[2]+3>b[0] and box[1]<b[3]+3 and box[3]+3>b[1] for b in label_boxes): break
                ty+=label_height+3
        tx=max(6,min(tx,width-label_width-6))
        ty=min(max(85,ty),height-115-label_height)
        label_boxes.append((tx,ty,tx+label_width,ty+label_height))
        if not point or offset:d.line([(x,y),(tx,ty)],fill='gray')
        d.text((tx,ty),label,font=_font(10 if point else 13),fill='black')
        if svg: d.end_entity()
    if detail is None:
        for section in g.get('sections',[]):
            if section['kind']!='weld_profile':continue
            from vessel_sheet import draw_profile
            x=width*(.82 if horizontal else .70);y=78 if printing else 90
            d.text((x,y-18),section['designation']+' · твердометрия',font=_font(11),fill='black')
            draw_profile(d,x,y,width=width*.18,scale=1 if printing else .75 if horizontal else .85)
            break
    from vessel_annotations import coordinate_callout, legend_entries, legend_lines
    if print_rows is not None:
        from vessel_annotations import draw_print_callouts
        draw_print_callouts(d, marks, print_rows, width, height, _font, d.text_boxes)
    elif detail is not None:
        annotations=[]
        for e in g['elements']+g['control_points']:
            if e['id'] not in marks or ('owner_id' in e and layer and layer!='УЗТ'):continue
            owner=entities[e.get('parent_id',e.get('owner_id'))]
            lines=coordinate_callout(g,e,owner,detail)
            if not lines:continue
            name=(owner['designation']+' / '+str(e.get('body_number',e.get('local_number')))) if 'owner_id' in e else e['designation']
            annotations.append((marks[e['id']], name, lines))
        annotations.sort(key=lambda item:(item[0][1],item[0][0]))
        for n,(anchor,name,lines) in enumerate(annotations):
            tx=width*.64;ty=106+n*min(24,(height-220)/max(1,len(annotations)))
            d.line([anchor,(tx-8,ty+5)],fill='gray',width=1)
            d.text((tx,ty),name+' · '+'; '.join(lines),font=_font(9),fill='black')
    entries = legend_entries(g, set(rects)|set(marks),layer,detail)
    if printing:
        entries = [entry.replace('⊕ Штуцер', 'Штуцер — окружность с осями')
                        .replace('◎ Люк', 'Люк — двойная окружность') for entry in entries]
    lines = legend_lines(entries, width, _font(15) if printing else None)
    spacing = 20 if printing else 16
    legend_top = min(height-98, height-55-(len(lines)-1)*spacing) if printing else height-98
    for n,line in enumerate(lines):
        d.text((20,legend_top+n*spacing),line,font=_font(11),fill='black')
    footer = 'Номера и координаты — на детальных листах.' if print_overview else 'План контроля. Результаты — в протоколах.'
    d.text((20,height-30),footer,font=_font(11),fill='black')
    if vector_canvas is not None or svg:
        return d.finish(),g,[]
    out=io.BytesIO();img.save(out,format='PNG')
    return out.getvalue(),g,[]


class SheetDrawing:
    """Keep drawing labels inside the same viewbox in PNG, SVG and PDF."""

    def __init__(self, drawing, width, height, font_factory, minimum_size=9):
        self.drawing = drawing
        self.width = width
        self.height = height
        self.font_factory = font_factory
        self.minimum_size = minimum_size
        self.text_boxes = []

    def __getattr__(self, name):
        return getattr(self.drawing, name)

    def text(self, xy, text, font=None, fill='black'):
        text = str(text).replace('\n', ' ').replace('\r', ' ')
        font = font or self.font_factory(14)
        if getattr(font, 'size', 14) < self.minimum_size:
            font = self.font_factory(self.minimum_size)
        x, y = xy
        x = max(8, min(x, self.width - 32))
        available = self.width - x - 10
        if font.getlength(text) > available and getattr(font, 'size', 9) > self.minimum_size:
            font = self.font_factory(self.minimum_size)
        if font.getlength(text) > available:
            # Shift the entire annotation left before abbreviating a long name.
            x = max(8, self.width - 10 - font.getlength(text))
            available = self.width - x - 10
            if font.getlength(text) > available:
                while text and font.getlength(text + '…') > available:
                    text = text[:-1]
                text += '…'
        y = max(4, min(y, self.height - getattr(font, 'size', 14) - 8))
        self.drawing.text((x, y), text, font=font, fill=fill)
        self.text_boxes.append((x-2, y, x+font.getlength(text)+2, y+getattr(font, 'size', 14)+5))


def render_profile(geometry, section):
    from PIL import Image, ImageDraw
    from vessel_scheme_renderer import _font
    image=Image.new('RGB',(1190,842),'white');draw=ImageDraw.Draw(image)
    draw.text((35,30),f'{section["designation"]} • профиль пяти позиций • рев. {geometry["revision"]}',font=_font(24),fill='black')
    draw.text((35,75),f'Метод: {section.get("method") or "не задан"}. План контроля, не результаты.',font=_font(18),fill='black')
    from vessel_sheet import draw_profile
    draw_profile(draw,260,180,width=600,scale=3.5)
    output=io.BytesIO();image.save(output,format='PNG');return output.getvalue()
