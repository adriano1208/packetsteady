import { Channel, invoke } from '@tauri-apps/api/core';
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
 * - Web mode: talks to `backend-rust` or `backend-csharp` over HTTP REST + Server-Sent Events (SSE).
 * - Desktop mode (Tauri v2): talks directly to in-process `packetsteady-core` via IPC `invoke()` + `Channel`.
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
  exportRun(id: string, format: 'csv' | 'json'): Promise<boolean>;
}

export function isTauriRuntime(): boolean {
  return typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window;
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

    async exportRun(id: string, format: 'csv' | 'json') {
      const a = document.createElement('a');
      a.href = api(`/api/tests/${encodeURIComponent(id)}/export?format=${format}`);
      a.download = '';
      document.body.appendChild(a);
      a.click();
      a.remove();
      return true;
    },
  };
}

type TauriTestEvent = SampleEventPayload | FinishedEventPayload;
type TauriBufferbloatEvent =
  | { type: 'point'; point: BufferbloatPoint }
  | { type: 'completed'; result: BufferbloatResult }
  | { type: 'error'; message: string };

export function createTauriTransport(): PacketSteadyTransport {
  return {
    health: () => invoke<HealthResponse>('health'),
    wifi: () => invoke<WifiSnapshot | null>('get_wifi'),
    listAliases: () => invoke<BssidAlias[]>('list_aliases'),
    upsertAlias: (bssid, alias) => invoke<BssidAlias>('upsert_alias', { bssid, alias }),
    deleteAlias: (bssid) => invoke<void>('delete_alias', { bssid }),
    listRuns: (limit = 50) => invoke<TestRun[]>('list_runs', { limit }),
    getRun: (id) => invoke<TestRun>('get_run', { id }),
    startTest: (config) => invoke<TestRun>('start_test', { config }),
    stopTest: (id) => invoke<TestRun>('stop_test', { id }),
    deleteRun: (id) => invoke<void>('delete_run', { id }),
    clearAllRuns: (clearAliases = false) =>
      invoke<{ deletedRuns: number }>('clear_all_runs', { clearAliases }),
    getSamples: (id, maxPoints) =>
      invoke<PingSample[]>('get_samples', { id, maxPoints: maxPoints ?? null }),
    getAnalysis: (id) => invoke<RunAnalysis>('get_analysis', { id }),
    compareRuns: (idA, idB) => invoke<CompareRunsResponse>('compare_runs', { idA, idB }),

    subscribe(id: string, callbacks: StreamCallbacks, afterSeq = 0) {
      let active = true;
      let subscriptionId: string | null = null;
      const onEvent = new Channel<TauriTestEvent>();

      onEvent.onmessage = (evt) => {
        if (!active) return;
        if (evt.type === 'sample') {
          callbacks.onSample(evt);
        } else if (evt.type === 'finished') {
          active = false;
          callbacks.onFinished(evt);
        }
      };

      invoke<string>('subscribe_test', { id, afterSeq, onEvent })
        .then((subId) => {
          if (!active) {
            void invoke('unsubscribe_stream', { subscriptionId: subId }).catch(() => {});
          } else {
            subscriptionId = subId;
          }
        })
        .catch((err) => {
          if (active) {
            callbacks.onError?.(new CustomEvent('tauri-error', { detail: err }));
          }
        });

      return () => {
        active = false;
        if (subscriptionId) {
          const toCancel = subscriptionId;
          subscriptionId = null;
          void invoke('unsubscribe_stream', { subscriptionId: toCancel }).catch(() => {});
        }
      };
    },

    streamBufferbloat(target: string, callbacks: BufferbloatCallbacks) {
      let active = true;
      let subscriptionId: string | null = null;
      const onEvent = new Channel<TauriBufferbloatEvent>();

      onEvent.onmessage = (evt) => {
        if (!active) return;
        if (evt.type === 'point') {
          callbacks.onPoint(evt.point);
        } else if (evt.type === 'completed') {
          active = false;
          callbacks.onCompleted(evt.result);
        } else if (evt.type === 'error') {
          active = false;
          callbacks.onError(evt.message);
        }
      };

      invoke<string>('stream_bufferbloat', { target, onEvent })
        .then((subId) => {
          if (!active) {
            void invoke('unsubscribe_stream', { subscriptionId: subId }).catch(() => {});
          } else {
            subscriptionId = subId;
          }
        })
        .catch((err) => {
          if (active) {
            callbacks.onError(err instanceof Error ? err.message : String(err));
          }
        });

      return () => {
        active = false;
        if (subscriptionId) {
          const toCancel = subscriptionId;
          subscriptionId = null;
          void invoke('unsubscribe_stream', { subscriptionId: toCancel }).catch(() => {});
        }
      };
    },

    exportRun: (id, format) => invoke<boolean>('export_run', { id, format }),
  };
}

export const client: PacketSteadyTransport = isTauriRuntime()
  ? createTauriTransport()
  : createWebTransport();
