import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import Dashboard from '../pages/Dashboard';

vi.mock('../contexts/AuthContext', () => ({
  useAuth: () => ({
    user: { id: 'user-1', full_name: 'Иван Петров', role: 'operator' },
    token: 'test-token',
  }),
}));

const dashboard = {
  meta: { days: 30, generated_at: '2026-11-30T12:00:00+00:00' },
  kpis: {
    equipment: { value: 128, added: 4, previous_added: 2 },
    inspections: { current: 18, previous: 12, change_percent: 50 },
    reports: { current: 9, previous: 10, change_percent: -10 },
    assignments_completed: { current: 7, previous: 0, change_percent: null },
  },
  attention: {
    overdue: 2,
    due_week: 3,
    urgent: 1,
    verifications_expired: 1,
    verifications_soon: 2,
  },
  assignments: {
    statuses: { PENDING: 4, IN_PROGRESS: 2 },
    priorities: { URGENT: 1, HIGH: 2, NORMAL: 3, LOW: 0 },
    upcoming: [
      {
        id: 'task-1', equipment_name: 'Резервуар Р-101', equipment_code: 'EQ-101',
        assignment_type: 'DIAGNOSTICS', priority: 'URGENT', status: 'PENDING',
        due_date: '2026-11-29', days_left: -1, assigned_to_name: 'Иван Петров',
      },
      {
        id: 'task-2', equipment_name: 'Насос Н-4', equipment_code: 'EQ-004',
        assignment_type: 'INSPECTION', priority: 'NORMAL', status: 'IN_PROGRESS',
        due_date: '2026-12-03', days_left: 3, assigned_to_name: 'Иван Петров',
      },
    ],
  },
  inspections: { statuses: { DRAFT: 5, SIGNED: 8, APPROVED: 5 } },
  timeline: [
    { date: '2026-11-29', label: '29.11', inspections: 2, reports: 1, previous_inspections: 1, previous_reports: 0 },
    { date: '2026-11-30', label: '30.11', inspections: 1, reports: 0, previous_inspections: 2, previous_reports: 1 },
  ],
  verifications: [
    { id: 'v-1', name: 'УЗК-01', equipment_type: 'УЗК', serial_number: 'SN-1', next_verification_date: '2026-11-28', days_until_expiry: -2 },
  ],
  activity: [
    { id: 'a-1', type: 'inspection', title: 'Резервуар Р-101', subtitle: 'NDT', status: 'DRAFT', at: '2026-11-30T10:00:00+00:00', href: '#/inspections-list' },
    { id: 'a-2', type: 'report', title: 'Насос Н-4', subtitle: 'Отчёт 14', status: 'CREATED', at: '2026-11-30T09:00:00+00:00', href: '#/reports' },
  ],
};

const response = (payload: unknown, ok = true) => ({
  ok,
  json: async () => payload,
}) as Response;

beforeEach(() => {
  localStorage.clear();
  vi.unstubAllGlobals();
  vi.stubGlobal('ResizeObserver', class {
    observe() {}
    unobserve() {}
    disconnect() {}
  });
});

describe('Dashboard', () => {
  it('renders aggregated KPIs, attention and activity', async () => {
    const fetchMock = vi.fn().mockResolvedValue(response(dashboard));
    vi.stubGlobal('fetch', fetchMock);

    render(<Dashboard />);

    expect(await screen.findByText('128')).toBeInTheDocument();
    expect(screen.getByText('Просроченные задания')).toBeInTheDocument();
    // The same equipment appears in upcoming assignments and recent activity.
    expect(screen.getAllByText('Резервуар Р-101')).toHaveLength(2);
    expect(screen.getByText('Динамика работ')).toBeInTheDocument();
    expect(fetchMock).toHaveBeenCalledWith('/api/dashboard?days=30', expect.objectContaining({
      headers: expect.objectContaining({ Authorization: 'Bearer test-token' }),
    }));
  });

  it('changes and persists the selected period', async () => {
    const fetchMock = vi.fn().mockResolvedValue(response(dashboard));
    vi.stubGlobal('fetch', fetchMock);

    render(<Dashboard />);
    await screen.findByText('128');
    fireEvent.click(screen.getByRole('button', { name: '7 дней' }));

    await waitFor(() => expect(fetchMock).toHaveBeenCalledWith('/api/dashboard?days=7', expect.any(Object)));
    expect(localStorage.getItem('systemapro.dashboard.period')).toBe('7');
    expect(screen.getByRole('button', { name: '7 дней' })).toHaveAttribute('aria-pressed', 'true');
  });

  it('filters assignments and activity with the search field', async () => {
    vi.stubGlobal('fetch', vi.fn().mockResolvedValue(response(dashboard)));
    render(<Dashboard />);
    await screen.findByText('128');

    fireEvent.change(screen.getByRole('textbox', { name: 'Поиск по заданиям и событиям' }), { target: { value: 'Резервуар' } });

    // The same equipment appears in upcoming assignments and recent activity.
    expect(screen.getAllByText('Резервуар Р-101')).toHaveLength(2);
    expect(screen.queryByText('Насос Н-4')).not.toBeInTheDocument();
  });

  it('shows a retry action after a failed request', async () => {
    const fetchMock = vi.fn()
      .mockRejectedValueOnce(new TypeError('Failed to fetch'))
      .mockResolvedValueOnce(response(dashboard));
    vi.stubGlobal('fetch', fetchMock);

    render(<Dashboard />);
    expect(await screen.findByRole('alert')).toHaveTextContent('Failed to fetch');
    fireEvent.click(screen.getByRole('button', { name: 'Повторить' }));

    expect(await screen.findByText('128')).toBeInTheDocument();
    expect(screen.queryByRole('alert')).not.toBeInTheDocument();
  });
});
