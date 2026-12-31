<script lang="ts">
  import { Radio, Repeat, Zap, CheckCircle2 } from 'lucide-svelte';
  import { session } from '../state/session.svelte';
  import type { AnomalyKind } from '../types';
  import { formatClock } from '../utils/format';

  const analysis = $derived(session.analysis);
  const anomalies = $derived(analysis?.anomalies ?? []);
  const periodicity = $derived(analysis?.periodicity ?? null);

  function kindBadge(kind: AnomalyKind): { label: string; cls: string } {
    switch (kind) {
      case 'client-wifi-spike':
        return {
          label: 'Client Wi-Fi',
          cls: 'bg-orange-500/15 text-orange-800 dark:text-orange-300 border-orange-500/35',
        };
      case 'mesh-backhaul-spike':
        return {
          label: 'Mesh Backhaul',
          cls: 'bg-fuchsia-500/15 text-fuchsia-800 dark:text-fuchsia-300 border-fuchsia-500/35',
        };
      case 'mesh-wifi-spike':
        return {
          label: 'Mesh / Wi-Fi',
          cls: 'bg-amber-500/15 text-amber-800 dark:text-amber-300 border-amber-500/35',
        };
      case 'isp-wan-spike':
        return {
          label: 'ISP / WAN',
          cls: 'bg-sky-500/15 text-sky-800 dark:text-sky-300 border-sky-500/35',
        };
      case 'wifi-roam':
        return {
          label: 'Node Roam',
          cls: 'bg-violet-500/15 text-violet-800 dark:text-violet-200 border-violet-500/40',
        };
      case 'band-switch':
        return {
          label: 'Band Switch',
          cls: 'bg-purple-500/15 text-purple-800 dark:text-purple-200 border-purple-500/35',
        };
      case 'weak-signal':
        return {
          label: 'Weak Signal',
          cls: 'bg-orange-500/15 text-orange-800 dark:text-orange-300 border-orange-500/35',
        };
      case 'drop-burst':
        return {
          label: 'Drop Burst',
          cls: 'bg-rose-500/20 text-rose-800 dark:text-rose-200 border-rose-500/45',
        };
      case 'packet-drop':
        return {
          label: 'Drop',
          cls: 'bg-rose-500/15 text-rose-700 dark:text-rose-300 border-rose-500/35',
        };
      default:
        return {
          label: 'Spike',
          cls: 'bg-amber-500/15 text-amber-800 dark:text-amber-200 border-amber-500/30',
        };
    }
  }
</script>

<div class="ps-card rounded-2xl border p-4 sm:p-5 h-full min-h-72 flex flex-col gap-3 shadow-sm dark:shadow-none">
  <div class="flex flex-wrap items-center justify-between gap-2 shrink-0">
    <div>
      <h2 class="text-sm font-semibold text-slate-900 dark:text-white flex items-center gap-2">
        <Zap class="w-4 h-4 text-amber-600 dark:text-amber-400" />
        Anomaly &amp; Mesh Event Log
      </h2>
      <p class="text-xs text-slate-500 dark:text-slate-400 mt-0.5">
        Auto-detected spikes, Mesh vs. ISP attribution, drops &amp; roaming
      </p>
    </div>

    <div class="flex items-center gap-2 text-[11px] font-mono text-slate-500 dark:text-slate-400">
      {#if analysis && analysis.uniqueBssids.length > 0}
        <span class="ps-inset inline-flex items-center gap-1 px-2 py-0.5 rounded border text-violet-700 dark:text-violet-300">
          <Radio class="w-3 h-3" />
          {analysis.uniqueBssids.length} AP{analysis.uniqueBssids.length === 1 ? '' : 's'}
        </span>
      {/if}
      <span>{anomalies.length} event{anomalies.length === 1 ? '' : 's'}</span>
    </div>
  </div>

  <!-- Periodicity / Background Wi-Fi Scan Detector Banner -->
  {#if periodicity && periodicity.detected}
    <div
      class="shrink-0 rounded-xl bg-amber-500/10 border border-amber-500/40 px-3 py-2 text-xs text-amber-900 dark:text-amber-200 flex items-start gap-2"
    >
      <Repeat class="w-4 h-4 text-amber-600 dark:text-amber-400 shrink-0 mt-0.5" />
      <div class="min-w-0">
        <div class="font-semibold text-amber-950 dark:text-amber-100">
          Rhythmic Spike Pattern (~{periodicity.estimatedIntervalSecs?.toFixed(0)}s cycle)
        </div>
        <p class="text-[11px] text-amber-800 dark:text-amber-200/85 mt-0.5 leading-snug">
          {periodicity.message}
        </p>
      </div>
    </div>
  {/if}

  {#if anomalies.length === 0}
    <div class="ps-inset flex-1 rounded-xl border px-4 text-center flex flex-col items-center justify-center gap-1.5">
      <CheckCircle2 class="w-5 h-5 text-emerald-600 dark:text-emerald-400/80" />
      <p class="text-xs font-medium text-slate-700 dark:text-slate-300">No stability anomalies detected</p>
      <p class="text-[11px] text-slate-500 max-w-xs">
        Spikes (≥ 3× median), packet drops, weak signals, and mesh node roams appear here live.
      </p>
    </div>
  {:else}
    <div class="relative flex-1 min-h-44">
      <div class="absolute inset-0 space-y-1.5 overflow-y-auto pr-1">
        {#each anomalies as evt (`${evt.seq}-${evt.kind}`)}
          <div
            class="ps-inset rounded-xl border px-3 py-2 flex items-start justify-between gap-3 text-xs {evt.severity === 'critical'
              ? 'border-rose-500/40!'
              : evt.severity === 'warning'
                ? 'border-amber-500/35!'
                : ''}"
          >
            <div class="min-w-0 space-y-0.5">
              <div class="flex flex-wrap items-center gap-2">
                <span
                  class="px-1.5 py-0.5 rounded text-[10px] font-semibold border {kindBadge(evt.kind).cls}"
                >
                  {kindBadge(evt.kind).label}
                </span>
                <span class="font-medium text-slate-900 dark:text-slate-100">{evt.title}</span>
              </div>
              <p class="text-[11px] text-slate-500 dark:text-slate-400 leading-snug">{evt.detail}</p>
            </div>

            <div class="text-right font-mono text-[10px] text-slate-500 shrink-0 tabular-nums">
              <div>{formatClock(evt.timestampMs)}</div>
              <div>seq #{evt.seq}</div>
            </div>
          </div>
        {/each}
      </div>
    </div>
  {/if}
</div>
