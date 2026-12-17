import { useRelease } from '../contexts/ReleaseContext';
﻿import React, { useEffect, useMemo, useState } from 'react';
import {
  Activity,
  AlertTriangle,
  ArrowDownRight,
  ArrowRight,
  ArrowUpRight,
  CalendarClock,
  CheckCircle2,
  ClipboardList,
  Clock3,
  FileText,
  Gauge,
  ListChecks,
  Package,
  RefreshCw,
  Search,
  ShieldCheck,
  Sparkles,
  Timer,
  User,
  Wrench,
} from 'lucide-react';
import {
  Area,
  CartesianGrid,
  ComposedChart,
  Line,
  ResponsiveContainer,
  Tooltip,
  XAxis,
  YAxis,
} from 'recharts';
import { API_BASE, DASHBOARD_WHATS_NEW_ITEMS, getAssignmentTypeLabel } from '../constants';
import { useAuth } from '../contexts/AuthContext';
import '../styles/workspace-ui.css';

type Trend = { current: number; previous: number; change_percent: number | null };
type Assignment = {
  id: string;
  equipment_name: string;
  equipment_code: string | null;
  assignment_type: string;
  priority: string;
  status: string;
  due_date: string | null;
  days_left: number | null;
  assigned_to_name: string | null;
};
type ActivityItem = {
  id: string;
  type: 'inspection' | 'report' | 'assignment';
  title: string;
  subtitle: string;
  status: string;
  at: string | null;
  href: string;
};
type Verification = {
  id: string;
  name: string;
  equipment_type: string;
  serial_number: string;
  next_verification_date: string;
  days_until_expiry: number;
};
type DashboardData = {
  meta: { days: number; generated_at: string };
  kpis: {
    equipment: { value: number; added: number; previous_added: number };
    inspections: Trend;
    reports: Trend;
    assignments_completed: Trend;
  };
  attention: {
    overdue: number;
    due_week: number;
    urgent: number;
    verifications_expired: number;
    verifications_soon: number;
  };
  assignments: {
    statuses: Record<string, number>;
    priorities: Record<string, number>;
    upcoming: Assignment[];
  };
  inspections: { statuses: Record<string, number> };
  timeline: Array<{
    date: string;
    label: string;
    inspections: number;
    reports: number;
    previous_inspections: number;
    previous_reports: number;
  }>;
  verifications: Verification[];
  activity: ActivityItem[];
};

const PERIODS = [7, 30, 90];
const PRIORITY_LABELS: Record<string, string> = {
  LOW: 'Низкий', NORMAL: 'Обычный', HIGH: 'Высокий', URGENT: 'Срочный',
};
const STATUS_LABELS: Record<string, string> = {
  PENDING: 'Ожидают', IN_PROGRESS: 'В работе', COMPLETED: 'Завершены', CANCELLED: 'Отменены',
  DRAFT: 'Черновики', SIGNED: 'Подписаны', APPROVED: 'Согласованы', SUBMITTED: 'Отправлены',
};
const ROLE_LABELS: Record<string, string> = {
  admin: 'Администратор', chief_operator: 'Старший оператор', operator: 'Оператор',
  engineer: 'Инженер', client: 'Клиент',
};

const number = (value: number) => new Intl.NumberFormat('ru-RU').format(value);
const parseDate = (value: string) => new Date(value.includes('T') ? value : `${value}T00:00:00`);
const shortDate = (value: string) => parseDate(value).toLocaleDateString('ru-RU', { day: '2-digit', month: '2-digit' });
const dateTime = (value: string) => parseDate(value).toLocaleString('ru-RU', {
  day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit',
});
const plural = (value: number, forms: [string, string, string]) => {
  const mod100 = Math.abs(value) % 100;
  const mod10 = mod100 % 10;
  if (mod100 > 10 && mod100 < 20) return forms[2];
  if (mod10 > 1 && mod10 < 5) return forms[1];
  if (mod10 === 1) return forms[0];
  return forms[2];
};

function TrendBadge({ trend }: { trend: Trend }) {
  if (trend.change_percent === null) {
    return (
      <span className="dash-kpi__trend dash-kpi__trend--neutral">
        <Sparkles size={13} aria-hidden="true" />
        {trend.current > 0 ? 'Новая активность' : 'Нет изменений'}
      </span>
    );
  }
  const positive = trend.change_percent >= 0;
  const Icon = positive ? ArrowUpRight : ArrowDownRight;
  return (
    <span className={`dash-kpi__trend ${positive ? 'dash-kpi__trend--up' : 'dash-kpi__trend--down'}`}>
      <Icon size={13} aria-hidden="true" />
      {positive ? '+' : ''}{trend.change_percent.toLocaleString('ru-RU')}%
      <span className="dash-kpi__trend-label">к прошлому периоду</span>
    </span>
  );
}

function KpiCard({ label, value, icon: Icon, tone, children, loading }: {
  label: string;
  value: string;
  icon: React.ElementType;
  tone: 'blue' | 'green' | 'violet' | 'amber';
  children: React.ReactNode;
  loading?: boolean;
}) {
  return (
    <article className={`dash-kpi dash-kpi--${tone}`}>
      <div className="dash-kpi__top">
        <span className="dash-kpi__label">{label}</span>
        <span className="dash-kpi__icon"><Icon size={19} aria-hidden="true" /></span>
      </div>
      {loading ? <div className="sp-skeleton dash-kpi__skeleton" /> : <strong className="dash-kpi__value">{value}</strong>}
      <div className="dash-kpi__foot">{loading ? <div className="sp-skeleton h-4 w-28" /> : children}</div>
    </article>
  );
}

function CardHeader({ title, subtitle, action, icon: Icon }: {
  title: string;
  subtitle?: string;
  action?: React.ReactNode;
  icon?: React.ElementType;
}) {
  return (
    <div className="dash-card__head">
      <div className="dash-card__title-wrap">
        {Icon && <span className="dash-card__title-icon"><Icon size={17} aria-hidden="true" /></span>}
        <div>
          <h2>{title}</h2>
          {subtitle && <p>{subtitle}</p>}
        </div>
      </div>
      {action}
    </div>
  );
}

function EmptyState({ text, hint }: { text: string; hint?: string }) {
  return (
    <div className="dash-empty">
      <CheckCircle2 size={26} aria-hidden="true" />
      <p>{text}</p>
      {hint && <span>{hint}</span>}
    </div>
  );
}

function Breakdown({ items, total }: { items: Array<{ key: string; label: string; count: number; tone?: string }>; total: number }) {
  if (!total) return <EmptyState text="Пока нет данных" />;
  return (
    <div className="dash-bars">
      {items.map((item) => {
        const width = Math.max(3, Math.round(item.count / total * 100));
        return (
          <div className="dash-bar" key={item.key}>
            <div className="dash-bar__label"><span>{item.label}</span><strong>{number(item.count)}</strong></div>
            <div className="dash-bar__track"><span className={item.tone} style={{ width: `${width}%` }} /></div>
          </div>
        );
      })}
    </div>
  );
}

function PriorityBadge({ priority }: { priority: string }) {
  return <span className={`dash-badge dash-badge--${priority.toLowerCase()}`}>{PRIORITY_LABELS[priority] || priority}</span>;
}

function DueLabel({ assignment }: { assignment: Assignment }) {
  if (!assignment.due_date || assignment.days_left === null) return <span className="dash-task__due">Без срока</span>;
  const days = assignment.days_left;
  const text = days < 0
    ? `Просрочено на ${Math.abs(days)} ${plural(Math.abs(days), ['день', 'дня', 'дней'])}`
    : days === 0
      ? 'Срок сегодня'
      : days <= 7
        ? `Осталось ${days} ${plural(days, ['день', 'дня', 'дней'])}`
        : `До ${shortDate(assignment.due_date)}`;
  return (
    <span className={`dash-task__due ${days < 0 ? 'is-overdue' : days <= 7 ? 'is-soon' : ''}`}>
      <CalendarClock size={13} aria-hidden="true" />{text}
    </span>
  );
}

const Dashboard = () => {
  const { version } = useRelease();
  const { user, token: authToken } = useAuth();
  const [days, setDays] = useState(() => {
    const saved = Number(localStorage.getItem('systemapro.dashboard.period'));
    return PERIODS.includes(saved) ? saved : 30;
  });
  const [data, setData] = useState<DashboardData | null>(null);
  const [loading, setLoading] = useState(true);
  const [refreshing, setRefreshing] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [query, setQuery] = useState('');
  const [reloadKey, setReloadKey] = useState(0);
  const [updatedAt, setUpdatedAt] = useState<Date | null>(null);

  useEffect(() => {
    localStorage.setItem('systemapro.dashboard.period', String(days));
  }, [days]);

  useEffect(() => {
    const controller = new AbortController();
    const load = async () => {
      if (data) setRefreshing(true);
      else setLoading(true);
      try {
        const token = authToken || localStorage.getItem('token');
        const response = await fetch(`${API_BASE}/api/dashboard?days=${days}`, {
          headers: {
            'Content-Type': 'application/json',
            ...(token ? { Authorization: `Bearer ${token}` } : {}),
          },
          signal: controller.signal,
        });
        if (!response.ok) {
          const payload = await response.json().catch(() => ({}));
          throw new Error(payload.detail || 'Не удалось загрузить данные обзора');
        }
        const payload = await response.json() as DashboardData;
        setData(payload);
        setUpdatedAt(new Date(payload.meta.generated_at));
        setError(null);
      } catch (reason) {
        if (reason instanceof DOMException && reason.name === 'AbortError') return;
        setError(reason instanceof Error ? reason.message : 'Ошибка соединения с сервером');
      } finally {
        if (!controller.signal.aborted) {
          setLoading(false);
          setRefreshing(false);
        }
      }
    };
    void load();
    return () => controller.abort();
  }, [days, reloadKey, authToken]);

  const normalizedQuery = query.trim().toLocaleLowerCase('ru-RU');
  const upcoming = useMemo(() => {
    const items = data?.assignments.upcoming || [];
    if (!normalizedQuery) return items;
    return items.filter((item) => `${item.equipment_name} ${item.equipment_code || ''} ${getAssignmentTypeLabel(item.assignment_type)} ${item.assigned_to_name || ''}`
      .toLocaleLowerCase('ru-RU').includes(normalizedQuery));
  }, [data, normalizedQuery]);
  const activity = useMemo(() => {
    const items = data?.activity || [];
    if (!normalizedQuery) return items;
    return items.filter((item) => `${item.title} ${item.subtitle} ${STATUS_LABELS[item.status] || item.status}`
      .toLocaleLowerCase('ru-RU').includes(normalizedQuery));
  }, [data, normalizedQuery]);

  const firstName = user?.full_name?.trim().split(/\s+/)[0];
  const hour = new Date().getHours();
  const greeting = hour < 12 ? 'Доброе утро' : hour < 18 ? 'Добрый день' : 'Добрый вечер';
  const activeAssignments = Object.values(data?.assignments.statuses || {}).reduce((sum, value) => sum + value, 0);
  const inspectionStatuses = Object.entries(data?.inspections.statuses || {});
  const inspectionStatusTotal = inspectionStatuses.reduce((sum, [, value]) => sum + value, 0);
  const attentionCount = data
    ? data.attention.overdue + data.attention.due_week + data.attention.urgent
      + data.attention.verifications_expired + data.attention.verifications_soon
    : 0;
  const isOperator = ['admin', 'chief_operator', 'operator'].includes(user?.role || '');
  const canUseConstructor = user?.role !== 'client';
  const todayLabel = new Date().toLocaleDateString('ru-RU', { weekday: 'long', day: 'numeric', month: 'long' });

  const quickActions = [
    ...(user?.role !== 'client' ? [{ href: '#/assignments', label: 'Задания', icon: ClipboardList }] : []),
    { href: '#/inspections-list', label: 'Обследования', icon: ListChecks },
    ...(isOperator ? [{ href: '#/equipment', label: 'Оборудование', icon: Package }] : []),
    { href: '#/reports', label: 'Отчёты', icon: FileText },
    ...(canUseConstructor ? [{ href: '#/vessel-scheme-constructor', label: 'Конструктор схем', icon: Wrench }] : []),
  ];

  if (loading && !data) {
    return (
      <div className="dash" aria-busy="true" aria-label="Загрузка обзора">
        <div className="sp-skeleton h-40 w-full rounded-2xl" />
        <div className="dash-kpis">
          {Array.from({ length: 4 }).map((_, index) => <div key={index} className="sp-skeleton h-36 rounded-2xl" />)}
        </div>
        <div className="dash-grid">
          <div className="sp-skeleton dash-col-8 h-96 rounded-2xl" />
          <div className="sp-skeleton dash-col-4 h-96 rounded-2xl" />
        </div>
      </div>
    );
  }

  if (!data) {
    return (
      <div className="dash">
        <div className="dash-hero"><div><p className="dash-eyebrow">Рабочее пространство</p><h1>Обзор</h1></div></div>
        <div className="dash-card dash-error" role="alert">
          <AlertTriangle size={30} aria-hidden="true" />
          <h2>Не удалось открыть обзор</h2>
          <p>{error || 'Проверьте соединение и повторите попытку.'}</p>
          <button className="ind-btn ind-btn--primary" onClick={() => setReloadKey((value) => value + 1)}>
            <RefreshCw size={16} aria-hidden="true" />Повторить
          </button>
        </div>
      </div>
    );
  }

  return (
    <div className={`dash ${refreshing ? 'is-refreshing' : ''}`} aria-busy={refreshing}>
      <section className="dash-hero">
        <div className="dash-hero__content">
          <p className="dash-eyebrow"><span />{ROLE_LABELS[user?.role || ''] || 'Рабочее пространство'}</p>
          <h1>{greeting}{firstName ? `, ${firstName}` : ''}</h1>
          <p className="dash-hero__text">Главное по диагностике, заданиям и срокам — в одном экране.</p>
        </div>
        <div className="dash-hero__aside">
          <span className="dash-hero__date">{todayLabel}</span>
          <span className="dash-hero__updated" aria-live="polite">
            <span className="dash-live-dot" />Обновлено в {updatedAt?.toLocaleTimeString('ru-RU', { hour: '2-digit', minute: '2-digit' }) || '—'}
          </span>
        </div>
      </section>

      {error && (
        <div className="dash-inline-error" role="alert">
          <AlertTriangle size={17} aria-hidden="true" />
          <span>{error} Показаны последние загруженные данные.</span>
          <button onClick={() => setReloadKey((value) => value + 1)}>Повторить</button>
        </div>
      )}

      <div className="dash-toolbar">
        <div className="dash-period" role="group" aria-label="Период обзора">
          {PERIODS.map((period) => (
            <button key={period} type="button" aria-pressed={days === period} className={days === period ? 'is-active' : ''} onClick={() => setDays(period)}>
              {period} дней
            </button>
          ))}
        </div>
        <label className="dash-search">
          <Search size={17} aria-hidden="true" />
          <span className="sr-only">Поиск по заданиям и событиям</span>
          <input value={query} onChange={(event) => setQuery(event.target.value)} placeholder="Найти задание или событие" />
          {query && <button type="button" onClick={() => setQuery('')} aria-label="Очистить поиск">×</button>}
        </label>
        <button className="dash-refresh" type="button" onClick={() => setReloadKey((value) => value + 1)} disabled={refreshing}>
          <RefreshCw size={16} className={refreshing ? 'is-spinning' : ''} aria-hidden="true" />
          <span>{refreshing ? 'Обновляем…' : 'Обновить'}</span>
        </button>
      </div>

      <nav className="dash-quick" aria-label="Быстрые переходы">
        {quickActions.map(({ href, label, icon: Icon }) => (
          <a key={href} href={href}><Icon size={17} aria-hidden="true" /><span>{label}</span><ArrowRight size={14} aria-hidden="true" /></a>
        ))}
      </nav>

      <section className="dash-kpis" aria-label="Ключевые показатели">
        <KpiCard label="Оборудование" value={number(data.kpis.equipment.value)} icon={Package} tone="blue">
          <span className="dash-kpi__added">+{number(data.kpis.equipment.added)} за период</span>
          <span className="dash-kpi__muted">ранее +{number(data.kpis.equipment.previous_added)}</span>
        </KpiCard>
        <KpiCard label="Обследования" value={number(data.kpis.inspections.current)} icon={Activity} tone="green">
          <TrendBadge trend={data.kpis.inspections} />
        </KpiCard>
        <KpiCard label="Отчёты" value={number(data.kpis.reports.current)} icon={FileText} tone="violet">
          <TrendBadge trend={data.kpis.reports} />
        </KpiCard>
        <KpiCard label="Задания завершены" value={number(data.kpis.assignments_completed.current)} icon={CheckCircle2} tone="amber">
          <TrendBadge trend={data.kpis.assignments_completed} />
        </KpiCard>
      </section>

      <div className="dash-grid">
        <section className="dash-card dash-col-4 dash-attention-card">
          <CardHeader
            title="Требует внимания"
            subtitle="Сигналы, которые важно закрыть"
            icon={AlertTriangle}
            action={attentionCount > 0 ? <span className="dash-count dash-count--danger">{attentionCount}</span> : undefined}
          />
          {attentionCount === 0 ? (
            <EmptyState text="Критичных сигналов нет" hint="Просроченных заданий и ближайших поверок не обнаружено" />
          ) : (
            <div className="dash-attention">
              {data.attention.overdue > 0 && (
                <a href="#/assignments" className="dash-attention__item is-danger">
                  <span className="dash-attention__icon"><Timer size={18} aria-hidden="true" /></span>
                  <span><strong>Просроченные задания</strong><small>Требуется перенести срок или закрыть</small></span>
                  <b>{data.attention.overdue}</b>
                </a>
              )}
              {data.attention.due_week > 0 && (
                <a href="#/assignments" className="dash-attention__item is-warning">
                  <span className="dash-attention__icon"><CalendarClock size={18} aria-hidden="true" /></span>
                  <span><strong>Срок на этой неделе</strong><small>Запланируйте выполнение заранее</small></span>
                  <b>{data.attention.due_week}</b>
                </a>
              )}
              {data.attention.urgent > 0 && (
                <a href="#/assignments" className="dash-attention__item is-urgent">
                  <span className="dash-attention__icon"><AlertTriangle size={18} aria-hidden="true" /></span>
                  <span><strong>Срочные задания</strong><small>Наивысший приоритет выполнения</small></span>
                  <b>{data.attention.urgent}</b>
                </a>
              )}
              {isOperator && data.attention.verifications_expired + data.attention.verifications_soon > 0 && (
                <a href="#/verifications" className="dash-attention__item is-warning">
                  <span className="dash-attention__icon"><Gauge size={18} aria-hidden="true" /></span>
                  <span><strong>Поверка приборов</strong><small>{data.attention.verifications_expired} просрочено · {data.attention.verifications_soon} в ближайшие 30 дней</small></span>
                  <b>{data.attention.verifications_expired + data.attention.verifications_soon}</b>
                </a>
              )}
            </div>
          )}
        </section>

        <section className="dash-card dash-col-8 dash-chart-card">
          <CardHeader
            title="Динамика работ"
            subtitle={`Ежедневные показатели за ${data.meta.days} дней`}
            icon={Activity}
            action={<span className="dash-legend"><i className="is-inspection" />Обследования<i className="is-report" />Отчёты</span>}
          />
          <div className="dash-chart">
            {data.timeline.some((item) => item.inspections || item.reports) ? (
              <ResponsiveContainer width="100%" height="100%">
                <ComposedChart data={data.timeline} margin={{ top: 12, right: 8, left: -22, bottom: 0 }}>
                  <defs>
                    <linearGradient id="dashInspections" x1="0" y1="0" x2="0" y2="1">
                      <stop offset="0%" stopColor="var(--accent)" stopOpacity={0.32} />
                      <stop offset="100%" stopColor="var(--accent)" stopOpacity={0.01} />
                    </linearGradient>
                    <linearGradient id="dashReports" x1="0" y1="0" x2="0" y2="1">
                      <stop offset="0%" stopColor="var(--success)" stopOpacity={0.22} />
                      <stop offset="100%" stopColor="var(--success)" stopOpacity={0.01} />
                    </linearGradient>
                  </defs>
                  <CartesianGrid vertical={false} stroke="var(--border-subtle)" strokeDasharray="3 5" />
                  <XAxis dataKey="label" axisLine={false} tickLine={false} tick={{ fill: 'var(--text-muted)', fontSize: 11 }} minTickGap={32} />
                  <YAxis allowDecimals={false} axisLine={false} tickLine={false} tick={{ fill: 'var(--text-muted)', fontSize: 11 }} />
                  <Tooltip
                    contentStyle={{ background: 'var(--bg-secondary)', border: '1px solid var(--border-primary)', borderRadius: 12, color: 'var(--text-primary)', fontSize: 12 }}
                    labelStyle={{ color: 'var(--text-primary)', marginBottom: 6 }}
                    cursor={{ stroke: 'var(--border-accent)' }}
                  />
                  <Line type="monotone" dataKey="previous_inspections" name="Обследования · прошлый период" stroke="var(--text-muted)" strokeOpacity={0.45} strokeDasharray="4 5" dot={false} strokeWidth={1.5} />
                  <Line type="monotone" dataKey="previous_reports" name="Отчёты · прошлый период" stroke="var(--text-muted)" strokeOpacity={0.3} strokeDasharray="4 5" dot={false} strokeWidth={1.5} />
                  <Area type="monotone" dataKey="inspections" name="Обследования" stroke="var(--accent)" strokeWidth={2.5} fill="url(#dashInspections)" activeDot={{ r: 4 }} />
                  <Area type="monotone" dataKey="reports" name="Отчёты" stroke="var(--success)" strokeWidth={2.5} fill="url(#dashReports)" activeDot={{ r: 4 }} />
                </ComposedChart>
              </ResponsiveContainer>
            ) : <EmptyState text="За выбранный период работ пока нет" hint="Здесь появятся обследования и сформированные отчёты" />}
          </div>
          <div className="dash-chart__foot">
            <span><i className="is-dashed" />Пунктир — предыдущий период</span>
            <span>Всего обследований: <strong>{number(data.kpis.inspections.current)}</strong></span>
          </div>
        </section>

        <section className="dash-card dash-col-7 dash-tasks-card">
          <CardHeader
            title="Ближайшие задания"
            subtitle={`${number(activeAssignments)} активных · сначала ближайшие сроки`}
            icon={ClipboardList}
            action={<a className="dash-link" href="#/assignments">Все задания<ArrowRight size={14} aria-hidden="true" /></a>}
          />
          {upcoming.length ? (
            <div className="dash-tasks">
              {upcoming.map((task) => (
                <a className="dash-task" href="#/assignments" key={task.id}>
                  <span className={`dash-task__mark is-${task.priority.toLowerCase()}`} />
                  <span className="dash-task__main">
                    <span className="dash-task__title">{task.equipment_name}</span>
                    <span className="dash-task__meta"><span className="ind-mono">{task.equipment_code || 'Без кода'}</span><i />{getAssignmentTypeLabel(task.assignment_type)}</span>
                    {task.assigned_to_name && <span className="dash-task__assignee"><User size={12} aria-hidden="true" />{task.assigned_to_name}</span>}
                  </span>
                  <span className="dash-task__side"><PriorityBadge priority={task.priority} /><DueLabel assignment={task} /></span>
                </a>
              ))}
            </div>
          ) : <EmptyState text={query ? 'По вашему запросу задания не найдены' : 'Активных заданий нет'} hint={query ? 'Попробуйте изменить поисковый запрос' : 'Новые задания появятся здесь автоматически'} />}
        </section>

        <div className="dash-col-5 dash-side-stack">
          <section className="dash-card">
            <CardHeader title="Нагрузка по заданиям" subtitle="Текущие активные назначения" icon={ClipboardList} />
            <div className="dash-split">
              <div>
                <h3 className="dash-mini-title">По статусам</h3>
                <Breakdown total={activeAssignments} items={[
                  { key: 'PENDING', label: 'Ожидают', count: data.assignments.statuses.PENDING || 0, tone: 'is-blue' },
                  { key: 'IN_PROGRESS', label: 'В работе', count: data.assignments.statuses.IN_PROGRESS || 0, tone: 'is-amber' },
                ]} />
              </div>
              <div>
                <h3 className="dash-mini-title">По приоритетам</h3>
                <Breakdown total={activeAssignments} items={['URGENT', 'HIGH', 'NORMAL', 'LOW'].map((key) => ({
                  key, label: PRIORITY_LABELS[key], count: data.assignments.priorities[key] || 0,
                  tone: key === 'URGENT' ? 'is-red' : key === 'HIGH' ? 'is-amber' : key === 'NORMAL' ? 'is-blue' : 'is-muted',
                }))} />
              </div>
            </div>
          </section>

          {isOperator && (
            <section className="dash-card">
              <CardHeader
                title="Ближайшие поверки"
                subtitle="Приборы со сроком до 30 дней"
                icon={Gauge}
                action={<a className="dash-link" href="#/verifications">Реестр<ArrowRight size={14} aria-hidden="true" /></a>}
              />
              {data.verifications.length ? (
                <div className="dash-verifications">
                  {data.verifications.slice(0, 4).map((item) => (
                    <a href="#/verifications" key={item.id}>
                      <span className={`dash-verification__icon ${item.days_until_expiry < 0 ? 'is-danger' : 'is-warning'}`}><Gauge size={16} aria-hidden="true" /></span>
                      <span><strong>{item.name}</strong><small>{item.equipment_type} · {item.serial_number}</small></span>
                      <span className={item.days_until_expiry < 0 ? 'is-danger' : 'is-warning'}>
                        {item.days_until_expiry < 0 ? `${Math.abs(item.days_until_expiry)} дн. просрочено` : item.days_until_expiry === 0 ? 'Сегодня' : `${item.days_until_expiry} дн.`}
                      </span>
                    </a>
                  ))}
                </div>
              ) : <EmptyState text="Ближайших поверок нет" hint="Все приборы имеют действующие свидетельства" />}
            </section>
          )}
        </div>

        <section className="dash-card dash-col-7">
          <CardHeader title="Последняя активность" subtitle={`События за ${data.meta.days} дней`} icon={Clock3} />
          {activity.length ? (
            <div className="dash-activity">
              {activity.map((item) => {
                const Icon = item.type === 'report' ? FileText : item.type === 'assignment' ? ClipboardList : ListChecks;
                return (
                  <a href={item.href} key={item.id} className="dash-activity__item">
                    <span className={`dash-activity__icon is-${item.type}`}><Icon size={16} aria-hidden="true" /></span>
                    <span className="dash-activity__main"><strong>{item.title}</strong><small>{item.subtitle}</small></span>
                    <span className="dash-activity__status">{STATUS_LABELS[item.status] || item.status}</span>
                    <time dateTime={item.at || undefined}>{item.at ? dateTime(item.at) : ''}</time>
                  </a>
                );
              })}
            </div>
          ) : <EmptyState text={query ? 'События не найдены' : 'Событий за период нет'} hint={query ? 'Измените поисковый запрос' : 'Здесь появятся созданные задания, обследования и отчёты'} />}
        </section>

        <div className="dash-col-5 dash-side-stack">
          <section className="dash-card">
            <CardHeader title="Обследования по статусам" subtitle={`Созданы за ${data.meta.days} дней`} icon={ShieldCheck} />
            <Breakdown total={inspectionStatusTotal} items={inspectionStatuses.map(([key, count]) => ({
              key, label: STATUS_LABELS[key] || key, count,
              tone: key === 'DRAFT' ? 'is-blue' : key === 'SIGNED' || key === 'APPROVED' || key === 'COMPLETED' ? 'is-green' : 'is-amber',
            }))} />
          </section>

          <section className="dash-release">
            <div className="dash-release__icon"><Sparkles size={20} aria-hidden="true" /></div>
            <div className="dash-release__body">
              <span className="dash-release__version">Версия {version}</span>
              <h2>Что нового</h2>
              <p>{DASHBOARD_WHATS_NEW_ITEMS[0]}</p>
              <a href="#/changelog">Все изменения<ArrowRight size={14} aria-hidden="true" /></a>
            </div>
          </section>
        </div>
      </div>
    </div>
  );
};

export default Dashboard;
