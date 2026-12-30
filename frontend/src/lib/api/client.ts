import type {
  BssidAlias,
  BufferbloatCallbacks,
  BufferbloatPoint,
  BufferbloatResult,
  CompareRunsResponse,
  FinishedEventPayload,
  HealthResponse,
  PingSample,
  RunAnalysis,
  SampleEventPayload,
  StreamCallbacks,
  TestConfig,
  TestRun,
  WifiSnapshot,
} from '../types';

/**
 * Isolated backend transport boundary.
 *
 * Today: talks to `packetsteady-api` over HTTP REST + Server-Sent Events (SSE).
 * Tomorrow (Tauri desktop): swap only this module to call Tauri `invoke()` + `listen()`.
 */
export interface PacketSteadyTransport {
  health(): Promise<HealthResponse>;
  wifi(): Promise<WifiSnapshot | null>;
  listAliases(): Promise<BssidAlias[]>;
  upsertAlias(bssid: string, alias: string): Promise<BssidAlias>;
  deleteAlias(bssid: string): Promise<void>;
  listRuns(limit?: number): Promise<TestRun[]>;
  getRun(id: string): Promise<TestRun>;
  startTest(config: TestConfig): Promise<TestRun>;
  stopTest(id: string): Promise<TestRun>;
  deleteRun(id: string): Promise<void>;
  clearAllRuns(clearAliases?: boolean): Promise<{ deletedRuns: number }>;
  getSamples(id: string, maxPoints?: number): Promise<PingSample[]>;
  getAnalysis(id: string): Promise<RunAnalysis>;
  compareRuns(idA: string, idB: string): Promise<CompareRunsResponse>;
  subscribe(id: string, callbacks: StreamCallbacks, afterSeq?: number): () => void;
  streamBufferbloat(target: string, callbacks: BufferbloatCallbacks): () => void;
  exportUrl(id: string, format: 'csv' | 'json'): string;
}

async function handleJson<T>(res: Response): Promise<T> {
  if (!res.ok) {
    let message = `Request failed (${res.status})`;
    try {
      const data = await res.json();
      if (data && typeof data.error === 'string') {
        message = data.error;
      }
    } catch {
      // ignore non-json error body
    }
    throw new Error(message);
  }
  return (await res.json()) as T;
}

export function createWebTransport(baseUrl = ''): PacketSteadyTransport {
  const api = (path: string) => `${baseUrl}${path}`;

  return {
    async health() {
      const res = await fetch(api('/api/health'));
      return handleJson<HealthResponse>(res);
    },

    async wifi() {
      const res = await fetch(api('/api/wifi'));
      return handleJson<WifiSnapshot | null>(res);
    },

    async listAliases() {
      const res = await fetch(api('/api/nodes'));
      return handleJson<BssidAlias[]>(res);
    },

    async upsertAlias(bssid: string, alias: string) {
      const res = await fetch(api(`/api/nodes/${encodeURIComponent(bssid)}`), {
        method: 'PUT',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ alias }),
      });
      return handleJson<BssidAlias>(res);
    },

    async deleteAlias(bssid: string) {
      const res = await fetch(api(`/api/nodes/${encodeURIComponent(bssid)}`), {
        method: 'DELETE',
      });
      if (!res.ok && res.status !== 204) {
        await handleJson(res);
      }
    },

    async listRuns(limit = 50) {
      const res = await fetch(api(`/api/tests?limit=${limit}`));
      return handleJson<TestRun[]>(res);
    },

    async getRun(id: string) {
      const res = await fetch(api(`/api/tests/${encodeURIComponent(id)}`));
      return handleJson<TestRun>(res);
    },

    async startTest(config: TestConfig) {
      const res = await fetch(api('/api/tests'), {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(config),
      });
      return handleJson<TestRun>(res);
    },

    async stopTest(id: string) {
      const res = await fetch(api(`/api/tests/${encodeURIComponent(id)}/stop`), {
        method: 'POST',
      });
      return handleJson<TestRun>(res);
    },

    async deleteRun(id: string) {
      const res = await fetch(api(`/api/tests/${encodeURIComponent(id)}`), {
        method: 'DELETE',
      });
      if (!res.ok && res.status !== 204) {
        await handleJson(res);
      }
    },

    async clearAllRuns(clearAliases = false) {
      const qs = clearAliases ? '?clearAliases=true' : '';
      const res = await fetch(api(`/api/tests${qs}`), {
        method: 'DELETE',
      });
      return handleJson<{ deletedRuns: number }>(res);
    },

    async getSamples(id: string, maxPoints?: number) {
      const qs = maxPoints ? `?maxPoints=${maxPoints}` : '';
      const res = await fetch(api(`/api/tests/${encodeURIComponent(id)}/samples${qs}`));
      return handleJson<PingSample[]>(res);
    },

    async getAnalysis(id: string) {
      const res = await fetch(api(`/api/tests/${encodeURIComponent(id)}/analysis`));
      return handleJson<RunAnalysis>(res);
    },

    async compareRuns(idA: string, idB: string) {
      const res = await fetch(
        api(`/api/compare?a=${encodeURIComponent(idA)}&b=${encodeURIComponent(idB)}`),
      );
      return handleJson<CompareRunsResponse>(res);
    },

    subscribe(id: string, callbacks: StreamCallbacks, afterSeq = 0) {
      const source = new EventSource(
        api(`/api/tests/${encodeURIComponent(id)}/stream?afterSeq=${afterSeq}`),
      );

      source.addEventListener('sample', (evt) => {
        try {
          const parsed = JSON.parse((evt as MessageEvent).data) as SampleEventPayload;
          callbacks.onSample(parsed);
        } catch {
          // ignore malformed frames
        }
      });

      source.addEventListener('finished', (evt) => {
        try {
          const parsed = JSON.parse((evt as MessageEvent).data) as FinishedEventPayload;
          callbacks.onFinished(parsed);
        } finally {
          source.close();
        }
      });

      source.onerror = (err) => {
        callbacks.onError?.(err);
      };

      return () => {
        source.close();
      };
    },

    streamBufferbloat(target: string, callbacks: BufferbloatCallbacks) {
      const source = new EventSource(
        api(`/api/bufferbloat/stream?target=${encodeURIComponent(target)}`),
      );

      source.addEventListener('point', (evt) => {
        try {
          const parsed = JSON.parse((evt as MessageEvent).data) as { point: BufferbloatPoint };
          callbacks.onPoint(parsed.point);
        } catch {
          // ignore
        }
      });

      source.addEventListener('completed', (evt) => {
        try {
          const parsed = JSON.parse((evt as MessageEvent).data) as { result: BufferbloatResult };
          callbacks.onCompleted(parsed.result);
        } finally {
          source.close();
        }
      });

      source.addEventListener('error', (evt) => {
        const msgEvt = evt as MessageEvent;
        if (msgEvt.data) {
          try {
            const parsed = JSON.parse(msgEvt.data) as { message: string };
            callbacks.onError(parsed.message);
          } catch {
            callbacks.onError('Bufferbloat stream error');
          }
          source.close();
        }
      });

      source.onerror = () => {
        source.close();
      };

      return () => source.close();
    },

    exportUrl(id: string, format: 'csv' | 'json') {
      return api(`/api/tests/${encodeURIComponent(id)}/export?format=${format}`);
    },
  };
}

export const client = createWebTransport();
