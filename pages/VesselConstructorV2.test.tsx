import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import VesselConstructorV2 from './VesselConstructorV2';
import VesselSchemeConstructor from './VesselSchemeConstructor';
import { newVessel } from '../utils/vesselDocument';
const localStorageMock = (() => {
  const values = new Map<string, string>();
  return {
    clear: () => values.clear(),
    getItem: (key: string) => values.get(key) ?? null,
    key: (index: number) => [...values.keys()][index] ?? null,
    get length() { return values.size; },
    removeItem: (key: string) => { values.delete(key); },
    setItem: (key: string, value: string) => { values.set(key, value); },
  };
})();
beforeEach(() => {
  vi.stubGlobal('localStorage', localStorageMock);
  localStorage.clear();
  vi.stubGlobal('fetch', vi.fn(async (_url, options) => {
    const geometry = options?.body ? JSON.parse(options.body).geometry : newVessel();
    return { ok: true, json: async () => ({ geometry, diagnostics: [], data: { base_vessel_scheme: { geometry } } }), blob: async () => new Blob(['<svg/>']), text: async () => '<svg/>' };
  }));
  URL.createObjectURL = vi.fn(() => 'blob:test'); URL.revokeObjectURL = vi.fn();
});
afterEach(() => { cleanup(); vi.unstubAllGlobals(); });
it('stores dimension visibility and selected detail sheets without changing geometry', () => {
  render(<VesselConstructorV2 equipmentId="test" inspectionId="" onBack={() => {}} />);
  const before=JSON.parse(localStorage.getItem('vessel-v2:test')!).geometry;
  fireEvent.click(screen.getByRole('button', { name: '5. Проверка' }));
  fireEvent.click(screen.getByLabelText('Размерные выноски'));
  fireEvent.click(screen.getByLabelText(before.parts[0].designation));
  const after=JSON.parse(localStorage.getItem('vessel-v2:test')!).geometry;
  expect(after.print_settings.show_dimensions).toBe(false);
  expect(after.print_settings.detail_ids).toEqual([before.parts[0].id]);
  expect(after.parts).toEqual(before.parts);
});
it('places an individual nozzle on the selected head with decimal-comma coordinates', async () => {
  render(<VesselConstructorV2 equipmentId="test" inspectionId="" onBack={() => {}} />);
  fireEvent.click(screen.getByRole('button', { name: '3. Элементы' }));
  fireEvent.click(screen.getByRole('button', { name: 'Штуцер' }));
  fireEvent.change(screen.getByLabelText('Координаты'), { target: { value: 'physical' } });
  const radius = screen.getByLabelText('Радиус проекции, мм'); fireEvent.change(radius, { target: { value: '350,5' } }); fireEvent.blur(radius);
  await waitFor(() => { const g = JSON.parse(localStorage.getItem('vessel-v2:test')!).geometry; expect(g.elements[0].placement.radius_projection_mm).toBe(350.5); expect(g.elements[0].parent_id).toBe(g.parts[0].id); });
  expect(screen.getByRole('img', { name: 'Редактор чертежа: выбор и перенос объектов' }).innerHTML).not.toContain('NaN');
  expect(screen.getByRole('status')).toHaveTextContent('Сначала задайте диаметр детали');
});
it('undo restores element ownership without modifying the original server snapshot', () => {
  render(<VesselConstructorV2 equipmentId="test" inspectionId="" onBack={() => {}} />);
  fireEvent.click(screen.getByRole('button', { name: '3. Элементы' }));
  fireEvent.click(screen.getByRole('button', { name: 'Штуцер' }));
  fireEvent.click(screen.getByRole('button', { name: 'Отменить' }));
  const draft = JSON.parse(localStorage.getItem('vessel-v2:test')!); expect(draft.geometry.elements).toHaveLength(0); expect(draft.base.elements).toHaveLength(0);
});
it.each(['inspection', 'inspection_id'])('loads a saved inspection through the %s query parameter', async (parameter) => {
  render(<MemoryRouter initialEntries={[`/vessel-scheme-constructor?equipment_id=test&${parameter}=inspection-1`]}><VesselSchemeConstructor /></MemoryRouter>);
  await waitFor(() => expect(screen.getByRole('status')).toHaveTextContent('Загружено с сервера'));
  expect(fetch).toHaveBeenCalledWith(expect.stringContaining('/inspections/inspection-1'), expect.objectContaining({ method: 'GET' }));
});
