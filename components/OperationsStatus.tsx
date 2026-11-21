import { useEffect, useState } from 'react';
import { API_BASE } from '../constants';
import { useAuth } from '../contexts/AuthContext';
export default function OperationsStatus() {
  const {user,getToken}=useAuth();const [data,setData]=useState<any>(null),[error,setError]=useState('');
  async function load(){try {const r=await fetch(`${API_BASE}/api/operations/status`,{headers:{Authorization:`Bearer ${getToken()}`}});if(!r.ok)throw Error('Состояние временно недоступно');setData(await r.json());setError('');}catch(e){setError(e instanceof Error?e.message:'Нет связи');}}
  useEffect(()=>{if(!['admin','chief_operator'].includes(user?.role||''))return;load();const t=setInterval(load,60000);return()=>clearInterval(t);},[user?.role]);
  if(!['admin','chief_operator'].includes(user?.role||''))return null;
  return <section className="sp-surface p-5 space-y-3"><h2 className="font-semibold">Резервные копии и состояние системы</h2>
    <p className="text-sm text-app-text2">Ежедневное копирование в 02:00 МСК с проверочным восстановлением. Последние 7 проверенных копий. Дополнительная проверка восстановления — по воскресеньям в 03:00 МСК.</p>
    <button className="sp-btn-secondary" onClick={load}>Обновить состояние</button>{error&&<p role="alert">{error}</p>}
    {data&&<><dl className="space-y-2">{(['backup','restore','health'] as const).map(key=><div key={key}><dt className="font-medium">{{backup:'Резервная копия',restore:'Проверка восстановления',health:'Доступность'}[key]}</dt><dd>{data.jobs[key]?`${data.jobs[key].status==='ok'?'Успешно':'Требуется внимание'} · ${new Date(data.jobs[key].finished_at).toLocaleString('ru-RU')}`:'Нет выполненных проверок'}</dd></div>)}</dl>
      <h3 className="font-medium">Журнал уведомлений</h3>{data.alerts.map((a:any)=><article key={a.id} className="border-t border-app-border py-3"><strong>{a.title}</strong><p>{a.message}</p><small>{new Date(a.created_at).toLocaleString('ru-RU')}</small>{!a.is_read&&<button className="sp-btn-secondary ml-3" onClick={async()=>{await fetch(`${API_BASE}/api/operations/alerts/${a.id}/read`,{method:'POST',headers:{Authorization:`Bearer ${getToken()}`}});load();}}>Прочитано</button>}</article>)}</>}
  </section>;
}
