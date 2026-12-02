import { describe, expect, it } from 'vitest';
import { applyLibrary, recommendedNozzlePoints, chooseConflict, clone, mergeVessel, newVessel, orientHeadNames, pointTemplate } from './vesselDocument';
import { unit } from './vesselEditor';
describe('vessel shared contract', () => {
  it('uses the meeting DN boundary and keeps cover points separate from its nozzles', () => {
    expect([100,110,117,149,150,219].map(recommendedNozzlePoints)).toEqual([2,2,2,2,4,4]);
    expect(recommendedNozzlePoints(null)).toBeNull();
    const g=newVessel(), shell=g.parts.find(p=>p.kind==='shell')!;
    const coverId=applyLibrary(g,'cover',shell);
    expect(g.control_points.filter(p=>p.owner_id===coverId && !p.archived)).toHaveLength(6);
    const children=g.elements.filter(e=>e.parent_id===coverId);
    expect(children).toHaveLength(2);
    expect(children.every(e=>g.control_points.filter(p=>p.owner_id===e.id).length===4)).toBe(true);
  });
  it('merges independent entities and asks for overlapping edits', () => {
    const base = newVessel(), a = clone(base), b = clone(base);
    a.parts[0].designation = 'Local A'; b.parts[1].designation = 'Server B';
    const first = mergeVessel(base, a, b);
    expect(first.conflicts).toHaveLength(0); expect(first.merged.parts.map(p => p.designation)).toContain('Local A');
    b.parts[0].designation = 'Server A';
    const next = mergeVessel(base, a, b); expect(next.conflicts).toHaveLength(1);
    chooseConflict(next.merged, next.conflicts[0], next.conflicts[0].local);
    expect(next.merged.parts.find(p => p.id === a.parts[0].id)?.designation).toBe('Local A');
  });
  it('merges independent fields of one entity without a conflict', () => {
    const base = newVessel(), a = clone(base), b = clone(base);
    a.parts[0].designation = 'Local A';
    b.parts[0].dimensions.diameter_mm = 1200;
    const next = mergeVessel(base, a, b);
    expect(next.conflicts).toHaveLength(0);
    expect(next.merged.parts[0].designation).toBe('Local A');
    expect(next.merged.parts[0].dimensions.diameter_mm).toBe(1200);
  });
  it('resolves a nested field without losing independent server additions', () => {
    const base = newVessel(), a = clone(base), b = clone(base);
    a.parts[0].dimensions.diameter_mm = 1100;
    b.parts[0].dimensions.diameter_mm = 1200;
    b.parts[0].dimensions.thickness_mm = 12;
    const next = mergeVessel(base, a, b);
    expect(next.conflicts).toHaveLength(1);
    expect(next.conflicts[0].path).toEqual(['dimensions', 'diameter_mm']);
    chooseConflict(next.merged, next.conflicts[0], next.conflicts[0].local);
    expect(next.merged.parts[0].dimensions.diameter_mm).toBe(1100);
    expect(next.merged.parts[0].dimensions.thickness_mm).toBe(12);
  });
  it('resolves field deletion without replacing the entity', () => {
    const base = newVessel(), a = clone(base), b = clone(base);
    delete a.parts[0].designation;
    b.parts[0].designation = 'Server A';
    b.parts[0].dimensions.diameter_mm = 1300;
    const next = mergeVessel(base, a, b);
    expect(next.conflicts).toHaveLength(1);
    expect(next.conflicts[0].localPresent).toBe(false);
    chooseConflict(next.merged, next.conflicts[0], undefined);
    expect(next.merged.parts[0]).not.toHaveProperty('designation');
    expect(next.merged.parts[0].dimensions.diameter_mm).toBe(1300);
  });
  it('archives template points and restores stable IDs', () => {
    const g = newVessel(), shell = g.parts.find(p => p.kind === 'shell')!;
    pointTemplate(g, shell, 12); const ids = g.control_points.map(p => p.id);
    pointTemplate(g, shell, 4); expect(g.control_points.filter(p => !p.archived)).toHaveLength(4);
    pointTemplate(g, shell, 12); expect(g.control_points.map(p => p.id)).toEqual(ids);
    expect(g.control_points.filter(p => !p.archived)).toHaveLength(12);
  });
  it('lays six cover points left to right between the fittings', () => {
    const g = newVessel(), shell = g.parts.find(p => p.kind === 'shell')!;
    const cover = applyLibrary(g, 'cover', shell);
    const points = g.control_points.filter(p => p.owner_id === cover);
    expect(points.map(p => [p.placement.u, p.placement.v])).toEqual(
      Array.from({ length: 6 }, (_, i) => [(i + 1) / 7, .5]));
  });
  it('lays head points on two perpendicular diameters with the Visio convention', () => {
    const g = newVessel(), head = g.parts.find(p => p.side === 'A')!;
    head.dimensions = { diameter_mm: 2000 };
    pointTemplate(g, head, 12);
    const points = g.control_points.filter(p => !p.archived);
    expect(points).toHaveLength(12);
    expect(points.filter(p => p.placement.v === .5)).toHaveLength(6);
    expect(points.filter(p => p.placement.u === .5)).toHaveLength(6);
    expect(points.every(p => p.placement.angle_convention === 'visio-head-2026')).toBe(true);
  });
  it('shifts colliding head points horizontally away from a central manway', () => {
    const g = newVessel(), head = g.parts.find(p => p.side === 'B')!;
    head.dimensions = { diameter_mm: 2000 };
    g.elements.push({ id: 'manway', kind: 'manway', parent_id: head.id, designation: 'Л', dimensions: { diameter_mm: 600 }, placement: { mode: 'schematic', u: .5, v: .5, angle_convention: 'visio-head-2026' } });
    pointTemplate(g, head, 12);
    const points = g.control_points.filter(p => !p.archived);
    expect(points.every(p => Math.hypot(p.placement.u - .5, p.placement.v - .5) >= .175 - 1e-9)).toBe(true);
    expect(points.some(p => p.placement.v !== .5 && p.placement.u !== .5)).toBe(true);
  });
  it('recalculates a template without moving preserved measured points', () => {
    const g = newVessel(), head = g.parts.find(p => p.side === 'A')!;
    pointTemplate(g, head, 12);
    const first = g.control_points[0];
    first.placement = { mode: 'schematic', u: .41, v: .5, angle_convention: 'visio-head-2026' };
    const measured = clone(first.placement), ids = g.control_points.map(p => p.id);
    pointTemplate(g, head, 6, new Set([first.id]));
    expect(first.placement).toEqual(measured);
    expect(g.control_points.map(p => p.id)).toEqual(ids);
    expect(g.control_points.filter(p => !p.archived)).toHaveLength(6);
  });
  it('migrates legacy physical head angles without changing their projection', () => {
    for (const side of ['A', 'B']) {
      const g = newVessel(), head = g.parts.find(p => p.side === side)!;
      head.dimensions = { diameter_mm: 2000 };
      g.elements.push({ id: `nozzle-${side}`, kind: 'nozzle', parent_id: head.id, designation: 'П', placement: { mode: 'physical', radius_projection_mm: 500, theta_deg: side === 'A' ? 0 : 90 } });
      const before = unit(g, g.elements[0]);
      orientHeadNames(g);
      expect(unit(g, g.elements[0]).x).toBeCloseTo(before.x);
      expect(unit(g, g.elements[0]).y).toBeCloseTo(before.y);
      expect(g.elements[0].placement.angle_convention).toBe('visio-head-2026');
      expect(g.revision_history).toHaveLength(1);
    }
  });
});
