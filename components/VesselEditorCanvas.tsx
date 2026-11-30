import React,{useRef,useState} from 'react';
import {clone,Entity,VesselDocument} from '../utils/vesselDocument';
import {atPlacement,entity,layout,movable,moveGroup,unit,XY,distance} from '../utils/vesselEditor';

export type CanvasOptions={grid:boolean;gridStep:number;snap:boolean;seamSnap:boolean;hidden:string[];ruler:boolean;dimension:boolean;focus:boolean};
export const defaultCanvasOptions:CanvasOptions={grid:false,gridStep:20,snap:false,seamSnap:true,hidden:[],ruler:false,dimension:false,focus:false};
type Props={g:VesselDocument;selected:string[];detail:string;layer:string;exterior:boolean;options:CanvasOptions;choose:(id:string,additive?:boolean)=>void;move:(id:string,p:Entity)=>void;annotate:(value:Entity)=>void;label:(id:string,p:XY)=>void;error:(s:string)=>void};

export default function VesselEditorCanvas(p:Props){
  const [preview,setPreview]=useState<VesselDocument|null>(null),[ruler,setRuler]=useState<{id:string;point:XY}[]>([]),[reading,setReading]=useState('');
  const drag=useRef<{id:string;start:XY;label:boolean;moved:boolean}|null>(null),svg=useRef<SVGSVGElement>(null);
  const g=preview||p.g,v=layout(g,p.detail,p.exterior),selected=new Set(p.selected),hidden=(name:string)=>p.options.hidden.includes(name);
  function xy(ev:React.PointerEvent):XY{const r=svg.current!.getBoundingClientRect(),box=svg.current!.viewBox.baseVal;return{x:box.x+(ev.clientX-r.left)*box.width/r.width,y:box.y+(ev.clientY-r.top)*box.height/r.height};}
  function normalized(id:string,point:XY){const e=entity(g,id)!,r=v.rects[e.id]||v.ownerBox(e);if(!r)throw Error('Выберите деталь');let u=(point.x-r.x)/r.w,w=(point.y-r.y)/r.h;if(e.kind==='shell'&&!v.horizontal)[u,w]=[w,u];if(e.side==='B'&&v.exterior)u=1-u;return{x:u,y:w};}
  function down(ev:React.PointerEvent,id:string){
    ev.preventDefault();ev.stopPropagation();const point=xy(ev),e=entity(g,id)!;
    if(p.options.ruler||p.options.dimension){
      const owner=g.parts.find(x=>x.id===(e.parent_id||e.owner_id||e.id));if(!owner)return;
      const next={id:owner.id,point:normalized(owner.id,point)};
      if(ruler.length===1&&ruler[0].id===next.id){const a=ruler[0].point,b=next.point,mm=distance(owner,a,b);setReading(mm===null?'Задайте размеры детали':`${mm.toFixed(1)} мм · проекция / развёртка`);if(p.options.dimension)p.annotate({kind:'dimension',owner_id:owner.id,a:{u:a.x,v:a.y},b:{u:b.x,v:b.y},label:'',offset:20});setRuler([]);}else setRuler([next]);
      return;
    }
    if(!selected.has(id)||ev.ctrlKey||ev.metaKey)p.choose(id,ev.ctrlKey||ev.metaKey||ev.shiftKey);
    if(movable(e)||ev.altKey){drag.current={id,start:point,label:ev.altKey,moved:false};svg.current?.setPointerCapture(ev.pointerId);}
  }
  function snapped(point:XY){return p.options.snap?{x:Math.round(point.x/p.options.gridStep)*p.options.gridStep,y:Math.round(point.y/p.options.gridStep)*p.options.gridStep}:point;}
  function dragPlacement(id:string,point:XY){
    let value=atPlacement(p.g,id,snapped(point),layout(p.g,p.detail,p.exterior));
    const e=entity(p.g,id)!,owner=entity(p.g,e.parent_id||e.owner_id);
    if(p.options.seamSnap&&owner?.kind==='shell'){
      const angles=p.g.welds.filter(w=>w.kind==='longitudinal'&&w.connected_part_ids.includes(owner.id)).map(w=>w.geometry.theta_deg);
      const q=clone(p.g),target=entity(q,id)!;target.placement=value;const uv=unit(q,target);
      for(const angle of angles){const delta=((angle-(value.theta_deg??uv.y*360)+540)%360)-180;if(Math.abs(delta)<3){if(value.mode==='physical')value.theta_deg=angle;else value.v=((angle-(p.g.views[0]?.cut_angle_deg||0)+360)%360)/360;break;}}
    }return value;
  }
  function pointerMove(ev:React.PointerEvent){const d=drag.current;if(!d)return;const point=xy(ev);if(Math.hypot(point.x-d.start.x,point.y-d.start.y)<2&&!d.moved)return;d.moved=true;if(d.label)return;
    try{const next=clone(p.g);moveGroup(next,p.selected.includes(d.id)?p.selected:[d.id],d.id,dragPlacement(d.id,point));setPreview(next);}catch{/* Keep last valid preview; commit validates final pointer. */}
  }
  function up(ev:React.PointerEvent){const d=drag.current;drag.current=null;setPreview(null);if(!d?.moved)return;try{if(d.label){const point=xy(ev);p.label(d.id,{x:point.x/v.width,y:point.y/v.height});}else p.move(d.id,dragPlacement(d.id,xy(ev)));}catch(e:any){p.error(e.message);}}
  const ink=(id:string)=>selected.has(id)?'#0876bd':'#27384b';
  const focusBox=p.options.focus&&p.selected[0]?(v.rects[p.selected[0]]||v.ownerBox(entity(g,p.selected[0])||{})):null;
  // Focus uses a separate viewBox; pointer coordinates remain in the canonical sheet.
  const viewBox=focusBox?`${focusBox.x-40} ${focusBox.y-40} ${focusBox.w+80} ${focusBox.h+80}`:`0 0 ${v.width} ${v.height}`;
  return <><svg ref={svg} role="img" aria-label="Редактор чертежа: выбор и перенос объектов" viewBox={viewBox} preserveAspectRatio="none" style={{display:'block',width:'100%',aspectRatio:focusBox?`${focusBox.w+80}/${focusBox.h+80}`:`${v.width}/${v.height}`,background:'#fff',touchAction:'none',userSelect:'none'}} onPointerMove={pointerMove} onPointerUp={up} onPointerCancel={()=>{drag.current=null;setPreview(null);}}>
    <defs><pattern id="vessel-editor-grid" width={p.options.gridStep} height={p.options.gridStep} patternUnits="userSpaceOnUse"><path d={`M ${p.options.gridStep} 0 H 0 V ${p.options.gridStep}`} fill="none" stroke="#dbe6ef" strokeWidth=".6"/></pattern></defs>
    <rect width={v.width} height={v.height} fill={p.options.grid?'url(#vessel-editor-grid)':'#fff'}/>
    <text x="20" y="35" fontSize="20" fill="#172b42">Сосуд · ревизия {g.revision}</text>
    {Object.entries(v.rects).map(([id,r])=><g key={id} data-entity-id={id} onPointerDown={ev=>down(ev,id)} fill="#f4f7fa" stroke={ink(id)} strokeWidth={selected.has(id)?3:1}>{entity(g,id)?.kind==='shell'?<rect x={r.x} y={r.y} width={r.w} height={r.h}/>:<ellipse cx={r.x+r.w/2} cy={r.y+r.h/2} rx={r.w/2} ry={r.h/2}/>}<text x={r.x+5} y={r.y-8} fill={ink(id)} stroke="none" fontSize="13">{entity(g,id)?.designation}</text></g>)}
    {p.detail&&!hidden('Обозначения')&&Object.entries(v.rects).filter(([id])=>['head','cover'].includes(entity(g,id)?.kind)).map(([id,r])=>{const part=entity(g,id)!,labels=['90°',part.side==='A'?'180°':'0°','270°',part.side==='A'?'0°':'180°'],at=[[r.x+r.w/2,r.y-10],[r.x+r.w+5,r.y+r.h/2],[r.x+r.w/2,r.y+r.h-4],[r.x-32,r.y+r.h/2]];return <g key={`angles-${id}`} fontSize="11" fill="#45566a">{labels.map((label,i)=><text key={label} x={at[i][0]} y={at[i][1]} textAnchor={i===0||i===2?'middle':'start'}>{label}</text>)}</g>;})}
    {!hidden('Швы')&&Object.entries(v.seams).map(([id,[a,b]])=><g key={id} data-entity-id={id} onPointerDown={ev=>down(ev,id)}><line x1={a.x} y1={a.y} x2={b.x} y2={b.y} stroke="transparent" strokeWidth="16"/><line x1={a.x} y1={a.y} x2={b.x} y2={b.y} stroke={ink(id)} strokeWidth={selected.has(id)?3:1.5} strokeDasharray={entity(g,id)?.kind==='longitudinal'?'8 3':undefined}/><text x={a.x+4} y={a.y-4} fontSize="11" fill={ink(id)}>{entity(g,id)?.designation}</text></g>)}
    {!hidden('Зоны')&&g.control_zones.filter(z=>!z.archived&&(!p.layer||z.planned_methods.includes(p.layer))).map(z=>{
      const seam=v.seams[z.weld_id],w=g.welds.find(w=>w.id===z.weld_id);if(!seam&&w?.kind==='attachment'){const at=v.marks[w.geometry.element_id];return at?<g key={z.id} data-entity-id={z.id} onPointerDown={ev=>down(ev,z.id)}><circle cx={at.x} cy={at.y} r="20" fill="none" stroke={ink(z.id)} strokeWidth="4" strokeDasharray="3 3"/><text x={at.x+22} y={at.y+20} fontSize="10">{z.designation}</text></g>:null;}if(!seam)return null;
      const [a,b]=seam,c=z.coverage,sector=c.kind==='sector',lo=c.kind==='whole'?0:sector?((c.start-(g.views[0]?.cut_angle_deg||0)+360)%360)/360:c.start,span=c.kind==='whole'?1:sector?((c.end-c.start+360)%360)/360:c.end-c.start,segments=[[lo,Math.min(1,lo+span)],...(lo+span>1?[[0,lo+span-1]]:[])];return <g key={z.id} data-entity-id={z.id} onPointerDown={ev=>down(ev,z.id)}>{segments.map(([start,end],i)=><line key={i} x1={a.x+(b.x-a.x)*start} y1={a.y+(b.y-a.y)*start} x2={a.x+(b.x-a.x)*end} y2={a.y+(b.y-a.y)*end} stroke={selected.has(z.id)?'#0876bd':'#afc6d6'} strokeWidth="9" strokeDasharray="5 3"/>)}<text x={(a.x+b.x)/2+8} y={(a.y+b.y)/2+15} fontSize="10" fill={ink(z.id)}>{z.designation} · {z.planned_methods.join('/')}</text></g>;
    })}
    {Object.entries(v.marks).map(([id,at])=>{const e=entity(g,id)!,point=g.control_points.includes(e);if(hidden(point?'Точки':'Элементы')||(point&&p.layer&&e.method!==p.layer))return null;const override=g.views[0]?.label_overrides?.[id],label=override?{x:(at.x+override.dx)/v.width,y:(at.y+override.dy)/v.height}:null,r=14;return <g key={id} data-entity-id={id} onPointerDown={ev=>down(ev,id)}>
      <g transform={`translate(${at.x} ${at.y}) rotate(${e.symbol_rotation_deg||0})`} stroke={ink(id)} fill="white" strokeWidth={selected.has(id)?3:1.3}>
        {point?<><circle r="6"/><path d="M -3 -3 L 3 3 M -3 3 L 3 -3"/></>:e.kind==='valve'?<path d="M -14 -10 L 14 10 L 14 -10 L -14 10 Z M 0 0 V -18 M -9 -18 H 9"/>:e.kind==='elbow'?<path d="M -14 10 H 0 A 10 10 0 0 0 10 0 V -14 M -14 2 H 0 A 2 2 0 0 0 2 0 V -14"/>:<><ellipse rx={r} ry={r*.75}/>{e.kind==='manway'&&<ellipse rx="10" ry="6"/>}</>}
        {e.locked&&<rect x="8" y="8" width="6" height="7" fill="#a56200"/>}
      </g>
      {!hidden('Обозначения')&&<><line x1={at.x} y1={at.y} x2={label?label.x*v.width:at.x+12} y2={label?label.y*v.height:at.y-12} stroke="#8b9bab" strokeWidth=".5"/><text x={label?label.x*v.width:at.x+12} y={label?label.y*v.height:at.y-12} fill={ink(id)} fontSize={point?10:12}>{point?(e.body_number||e.local_number):e.designation}</text></>}
    </g>;})}
    {!hidden('Размеры')&&(g.dimension_annotations||[]).filter((e:Entity)=>!e.archived).map((e:Entity)=>{const owner=entity(g,e.owner_id),r=v.rects[e.owner_id];if(!owner||!r)return null;const project=(q:Entity)=>v.project({owner_id:e.owner_id,placement:{mode:'schematic',u:q.u,v:q.v}},r),a=project(e.a),b=project(e.b),length=Math.hypot(b.x-a.x,b.y-a.y)||1,n={x:-(b.y-a.y)/length,y:(b.x-a.x)/length},offset=e.offset??20,A={x:a.x+n.x*offset,y:a.y+n.y*offset},B={x:b.x+n.x*offset,y:b.y+n.y*offset},value=distance(owner,{x:e.a.u,y:e.a.v},{x:e.b.u,y:e.b.v});return <g key={e.id} data-entity-id={e.id} onPointerDown={ev=>down(ev,e.id)} stroke={ink(e.id)}><path d={`M ${a.x} ${a.y} L ${A.x+n.x*5} ${A.y+n.y*5} M ${b.x} ${b.y} L ${B.x+n.x*5} ${B.y+n.y*5} M ${A.x} ${A.y} L ${B.x} ${B.y}`} fill="none"/><path d={`M ${A.x-n.x*5} ${A.y-n.y*5} l ${n.x*10} ${n.y*10} M ${B.x-n.x*5} ${B.y-n.y*5} l ${n.x*10} ${n.y*10}`}/><text x={(A.x+B.x)/2} y={(A.y+B.y)/2-7} fill={ink(e.id)} stroke="white" strokeWidth="3" paintOrder="stroke" fontSize="12">{e.label|| (value===null?'Размер не задан':`${value.toFixed(1)} мм`)}</text></g>;})}
    <text x="20" y={v.height-25} fontSize="12" fill="#45566a">План контроля · размеры сверить с источником · Alt + перенос: выноска</text>
  </svg>{(p.options.ruler||p.options.dimension)&&<p role="status">{ruler.length?'Укажите вторую точку на той же детали':reading||'Укажите две точки на детали для измерения'}</p>}</>;
}
