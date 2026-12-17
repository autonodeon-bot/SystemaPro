import { describe, expect, it } from 'vitest';
import { inspectionDrawing } from '../components/inspections/inspectionUtils';

describe('inspection drawing filters', () => {
  it('distinguishes an image from legacy and current source drawings', () => {
    const photo = { control_scheme_image: 'diagram.jpg' };
    expect(inspectionDrawing(photo).kind).toBe('photo');
    expect(inspectionDrawing({ ...photo, base_vessel_scheme: { geometry: { nozzles: [] } } }).kind).toBe('editable');
    expect(inspectionDrawing({ scheme_geometry: { schema_version: 2 } }).label).toBe('Чертёж');
    expect(inspectionDrawing({ base_vessel_scheme: { geometry: {}, image_path: 'base.jpg' } }).kind).toBe('photo');
  });
  it('ignores malformed data', () => {
    for (const data of [null, 1, {}, { scheme_geometry: [] }, { control_scheme_image: ' ' }]) {
      expect(inspectionDrawing(data).kind).toBe('none');
    }
  });
});
