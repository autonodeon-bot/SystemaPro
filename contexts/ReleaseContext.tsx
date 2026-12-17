import { createContext, useContext, useEffect, useState, type ReactNode } from 'react';
import { API_BASE, MOBILE_APK_URL, MOBILE_APP_BUILD, MOBILE_APP_VERSION } from '../constants';

const bundledRelease = {
  version: MOBILE_APP_VERSION,
  build: MOBILE_APP_BUILD,
  downloadUrl: MOBILE_APK_URL,
};

const ReleaseContext = createContext(bundledRelease);
export const useRelease = () => useContext(ReleaseContext);

export function ReleaseProvider({ children }: { children: ReactNode }) {
  const [release, setRelease] = useState(bundledRelease);

  useEffect(() => {
    let active: AbortController | undefined;
    async function refresh() {
      active?.abort();
      const request = new AbortController();
      active = request;
      try {
        const response = await fetch(`${API_BASE}/api/mobile/version`, {
          cache: 'no-store', signal: request.signal,
        });
        if (!response.ok) return;
        const data = await response.json();
        if (typeof data.version !== 'string' || !/^\d+\.\d+\.\d+$/.test(data.version)
            || !/^\d+$/.test(String(data.build)) || typeof data.download_url !== 'string') return;
        const url = new URL(data.download_url, window.location.origin);
        if (!['https:', 'http:'].includes(url.protocol) || request.signal.aborted) return;
        setRelease({ version: data.version, build: String(data.build), downloadUrl: url.href });
      } catch {
        // Keep the last available release while offline.
      }
    }
    function onVisibilityChange() {
      if (document.visibilityState === 'visible') void refresh();
    }
    void refresh();
    document.addEventListener('visibilitychange', onVisibilityChange);
    return () => {
      active?.abort();
      document.removeEventListener('visibilitychange', onVisibilityChange);
    };
  }, []);

  return <ReleaseContext.Provider value={release}>{children}</ReleaseContext.Provider>;
}
