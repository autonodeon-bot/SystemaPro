import { useState } from 'react';
import { API_BASE } from '../constants';
import { useAuth } from '../contexts/AuthContext';

export default function SessionSecurity() {
  const { getToken, logout } = useAuth();
  const [current, setCurrent] = useState(''), [next, setNext] = useState(''), [repeat, setRepeat] = useState('');
  const [message, setMessage] = useState(''), [busy, setBusy] = useState(false);
  async function run(path: string, body?: object) {
    setBusy(true); setMessage('');
    try {
      const r = await fetch(`${API_BASE}/api/auth/${path}`, { method: 'POST', headers: { Authorization: `Bearer ${getToken()}`, 'Content-Type': 'application/json' }, ...(body ? { body: JSON.stringify(body) } : {}) });
      const data = await r.json();
      if (!r.ok) throw Error(typeof data.detail === 'string' ? data.detail : data.detail?.errors?.join('. ') || 'Операция не выполнена');
      setCurrent(''); setNext(''); setRepeat(''); logout();
    } catch (e) { setMessage(e instanceof Error ? e.message : 'Ошибка подключения'); }
    finally { setBusy(false); }
  }
  return <fieldset className="sp-surface p-5 space-y-4"><legend className="font-semibold px-2">Пароль и сеансы</legend>
    <p className="text-sm text-app-text2">После смены пароля или выхода со всех устройств потребуется повторный вход. Сохранённые черновики остаются на устройствах.</p>
    <form className="space-y-3" onSubmit={e => { e.preventDefault(); if (next !== repeat) { setMessage('Пароли не совпадают'); return; } run('change-password', { current_password: current, new_password: next }); }}>
      <label className="block">Текущий пароль<input required className="sp-input block w-full" autoComplete="current-password" type="password" value={current} onChange={e => setCurrent(e.target.value)} /></label>
      <label className="block">Новый пароль<input required minLength={12} className="sp-input block w-full" autoComplete="new-password" type="password" value={next} onChange={e => setNext(e.target.value)} /></label>
      <label className="block">Повтор нового пароля<input required className="sp-input block w-full" autoComplete="new-password" type="password" value={repeat} onChange={e => setRepeat(e.target.value)} /></label>
      <button disabled={busy} className="sp-btn-primary" type="submit">Сменить пароль и завершить сеансы</button>
    </form>
    <button disabled={busy} className="sp-btn-secondary" onClick={() => { if (window.confirm('Завершить все ваши сеансы, включая этот? Черновики останутся сохранены.')) run('logout-all'); }}>Выйти со всех устройств</button>
    {message && <p role="alert" className="text-red-600 dark:text-red-300">{message}</p>}
  </fieldset>;
}
