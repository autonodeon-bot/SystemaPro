import { render, screen, waitFor } from '@testing-library/react';
import { afterEach, expect, it, vi } from 'vitest';
import { ReleaseProvider } from '../contexts/ReleaseContext';
import MobileApp from '../pages/MobileApp';

afterEach(() => vi.unstubAllGlobals());

it('updates the displayed release, filename and APK link together from the server', async () => {
  const url = 'https://neftcontrol.ru/mobile/es-td-ngo-4.1.2-123.apk';
  vi.stubGlobal('fetch', vi.fn().mockResolvedValue({
    ok: true, json: async () => ({ version: '4.1.2', build: 123, download_url: url }),
  }));
  render(<ReleaseProvider><MobileApp /></ReleaseProvider>);
  const link = await screen.findByRole('link', { name: /Скачать приложение v4\.1\.2 \(build 123\)/ });
  expect(link.getAttribute('href')).toBe(url);
  expect(link.getAttribute('download')).toBe('es-td-ngo-4.1.2-123.apk');
});

it('keeps the bundled APK available when release metadata is unavailable', async () => {
  const fetchRelease = vi.fn().mockRejectedValue(new Error('offline'));
  vi.stubGlobal('fetch', fetchRelease);
  render(<ReleaseProvider><MobileApp /></ReleaseProvider>);
  await waitFor(() => expect(fetchRelease).toHaveBeenCalledTimes(1));
  const link = screen.getByRole('link', { name: /Скачать приложение v/ });
  expect(link.getAttribute('href')).toContain(link.getAttribute('download'));
});
