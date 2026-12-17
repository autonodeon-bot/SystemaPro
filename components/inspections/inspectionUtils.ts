import type { Inspection } from './types';

export function inspectionTypeLabel(type?: string): string {
  return ({DIAGNOSTICS:'Диагностика',VISUAL:'Визуальный контроль',NDT:'Неразрушающий контроль',QUESTIONNAIRE:'Опросный лист',EXPERTISE:'Экспертиза',UNSPECIFIED:'Тип не указан'} as Record<string,string>)[type || 'UNSPECIFIED'] || type || 'Тип не указан';
}

export function formatInspectionDate(dateString?: string): string {
  if (!dateString) return 'Не указана';
  try {
    const date = new Date(dateString);
    return date.toLocaleDateString('ru-RU', {
      year: 'numeric',
      month: 'long',
      day: 'numeric',
      hour: '2-digit',
      minute: '2-digit',
    });
  } catch {
    return dateString;
  }
}

export function inspectionHierarchySubtitle(insp: Inspection): string | null {
  const parts = [insp.enterprise_name, insp.branch_name, insp.workshop_name].filter(Boolean);
  return parts.length ? parts.join(' / ') : null;
}

function asObject(value: unknown): Record<string, unknown> | undefined {
  return value && typeof value === 'object' && !Array.isArray(value)
    ? value as Record<string, unknown> : undefined;
}

export type DrawingFilter = 'all' | 'editable' | 'photo' | 'none';

export function inspectionDrawing(data: unknown) {
  const fields = asObject(data);
  const base = asObject(fields?.base_vessel_scheme);
  const geometry = [base?.geometry, fields?.scheme_geometry].map(asObject)
    .find(item => item && Object.keys(item).length > 0);
  if (geometry) {
    return { kind: 'editable', label: geometry.schema_version === 2 ? 'Чертёж' : 'Чертёж прежней версии' };
  }
  if ([fields?.control_scheme_image, base?.image_path].some(path => typeof path === 'string' && path.trim())) {
    return { kind: 'photo', label: 'Схема на фото' };
  }
  return { kind: 'none', label: null };
}
