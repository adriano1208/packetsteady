<script lang="ts">
  import { onDestroy, onMount } from 'svelte';
  import { X, GitCompareArrows } from 'lucide-svelte';

  import { client } from '../api/client';
  import { session } from '../state/session.svelte';
  import { theme } from '../state/theme.svelte';
  import type { CompareRunsResponse } from '../types';
  import { loadECharts, type EChartsInstance, type EChartsModule } from '../utils/echarts';
  import { formatMs, formatPct, formatShortDate } from '../utils/format';

  let runAId = $state('');
  let runBId = $state('');
  let data = $state<CompareRunsResponse | null>(null);
  let loading = $state(false);
  let errorMsg = $state<string | null>(null);
  let chartEl = $state<HTMLDivElement | null>(null);
  let chart = $state.raw<EChartsInstance | null>(null);
  let echartsMod = $state.raw<EChartsModule | null>(null);

  onMount(() => {
    void loadECharts().then((ec) => {
      echartsMod = ec;
    });
  });

  $effect(() => {
    if (session.showCompareModal && session.runs.length >= 2) {
      if (!runBId || !session.runs.some((r) => r.id === runBId)) {
        runBId = session.runs[0].id;
      }
      if (!runAId || !session.runs.some((r) => r.id === runAId) || runAId === runBId) {
        runAId = session.runs[1].id;
      }
    }
  });

  $effect(() => {
    if (!session.showCompareModal || !runAId || !runBId || runAId === runBId) return;
    loading = true;
    errorMsg = null;
    client
      .compareRuns(runAId, runBId)
      .then((res) => {
        data = res;
      })
      .catch((err) => {
        errorMsg = err instanceof Error ? err.message : 'Failed to compare runs';
      })
      .finally(() => {
        loading = false;
      });
  });

  $effect(() => {
    const dark = theme.isDark;
    if (!session.showCompareModal || !chartEl || !data || !echartsMod) return;
    if (!chart) {
      chart = echartsMod.init(chartEl, undefined, { renderer: 'canvas' });
    }
    const maxLen = Math.max(data.samplesA.length, data.samplesB.length);
    const xLabels = Array.from({ length: maxLen }, (_, i) => `#${i + 1}`);
    const seriesA = data.samplesA.map((s) => (s.status === 'ok' ? s.rttMs : null));
    const seriesB = data.samplesB.map((s) => (s.status === 'ok' ? s.rttMs : null));
    const axisLine = dark ? '#1e2d4a' : '#cbd5e1';
    const axisLabel = dark ? '#64748b' : '#475569';
    const colorA = dark ? '#22d3ee' : '#0891b2';
    const colorB = dark ? '#f59e0b' : '#d97706';

    chart.setOption({
      animation: false,
      backgroundColor: 'transparent',
      grid: { top: 20, right: 16, bottom: 28, left: 48 },
      tooltip: {
        trigger: 'axis',
        backgroundColor: dark ? 'rgba(11,18,33,0.95)' : 'rgba(255,255,255,0.97)',
        borderColor: axisLine,
        textStyle: {
          color: dark ? '#e2e8f0' : '#0f172a',
          fontFamily: 'JetBrains Mono Variable, JetBrains Mono, monospace',
          fontSize: 11,
        },
      },
      xAxis: {
        type: 'category',
        data: xLabels,
        axisLine: { lineStyle: { color: axisLine } },
        axisLabel: { color: axisLabel, fontSize: 10 },
      },
      yAxis: {
        type: 'value',
        min: 0,
        axisLabel: { color: axisLabel, fontSize: 10, formatter: '{value} ms' },
        splitLine: {
          lineStyle: { color: dark ? 'rgba(30,45,74,0.5)' : 'rgba(203,213,225,0.8)', type: 'dashed' },
        },
      },
      series: [
        {
          name: `Run A (${data.runA.config.targetHost})`,
          type: 'line',
          data: seriesA,
          showSymbol: false,
          lineStyle: { color: colorA, width: 2 },
          itemStyle: { color: colorA },
        },
        {
          name: `Run B (${data.runB.config.targetHost})`,
          type: 'line',
          data: seriesB,
          showSymbol: false,
          lineStyle: { color: colorB, width: 2 },
          itemStyle: { color: colorB },
        },
      ],
    });
  });

  function close() {
    session.showCompareModal = false;
  }

  onDestroy(() => {
    chart?.dispose();
  });

  function deltaBadge(
    val: number | null,
    higherIsBetter = false,
    suffix = ' ms',
  ): { text: string; cls: string } {
    if (val === null || Number.isNaN(val)) return { text: '—', cls: 'text-slate-500 dark:text-slate-400' };
    if (Math.abs(val) < 0.05) return { text: `0${suffix}`, cls: 'text-slate-500 dark:text-slate-400' };
    const sign = val > 0 ? '+' : '';
    const improved = higherIsBetter ? val > 0 : val < 0;
    return {
      text: `${sign}${val.toFixed(1)}${suffix}`,
      cls: improved ? 'text-emerald-600 dark:text-emerald-300' : 'text-rose-600 dark:text-rose-300',
    };
  }

  const ratingDelta = $derived(data ? deltaBadge(data.deltas.ratingDelta, true, ' pts') : null);
  const meanDelta = $derived(data ? deltaBadge(data.deltas.meanRttDeltaMs, false, ' ms') : null);
  const jitterDelta = $derived(data ? deltaBadge(data.deltas.jitterDeltaMs, false, ' ms') : null);
  const stdDelta = $derived(data ? deltaBadge(data.deltas.stdDevDeltaMs, false, ' ms') : null);
  const p99Delta = $derived(data ? deltaBadge(data.deltas.p99RttDeltaMs, false, ' ms') : null);
  const lossDelta = $derived(data ? deltaBadge(data.deltas.packetLossDeltaPct, false, '%') : null);
</script>

{#if session.showCompareModal}
  <div class="fixed inset-0 z-50 bg-black/60 backdrop-blur-sm flex items-center justify-center p-4">
    <div class="ps-card w-full max-w-4xl rounded-2xl border shadow-2xl overflow-hidden max-h-[92vh] flex flex-col">
      <div class="px-5 py-4 border-b border-slate-200 dark:border-slate-800 flex items-center justify-between">
        <div class="flex items-center gap-2">
          <GitCompareArrows class="w-5 h-5 text-violet-600 dark:text-violet-400" />
          <div>
            <h2 class="text-sm font-semibold text-slate-900 dark:text-white">
              A/B Run Comparison (Before vs. After)
            </h2>
            <p class="text-[11px] text-slate-500 dark:text-slate-400">
              Compare two saved runs to verify mesh node placement, channel changes, or wired vs. wireless backhaul
            </p>
          </div>
        </div>
        <button
          type="button"
          onclick={close}
          class="p-1.5 rounded-lg text-slate-500 hover:text-slate-900 dark:text-slate-400 dark:hover:text-white hover:bg-slate-200/70 dark:hover:bg-slate-800 cursor-pointer"
        >
          <X class="w-4 h-4" />
        </button>
      </div>

      <div class="p-5 space-y-4 overflow-y-auto">
        <div class="grid grid-cols-1 sm:grid-cols-2 gap-3">
          <div class="space-y-1">
            <label for="cmp-a" class="text-[11px] font-mono text-cyan-700 dark:text-cyan-300">RUN A (BASELINE)</label>
            <select
              id="cmp-a"
              bind:value={runAId}
              class="ps-inset w-full h-9 px-3 rounded-xl border border-cyan-500/40! text-xs font-mono text-slate-900 dark:text-white focus:outline-none"
            >
              {#each session.runs as r}
                <option value={r.id}>
                  {r.config.targetHost} · {formatShortDate(r.startedAtMs)} ({r.summary.rating.tier} {r.summary.rating.score.toFixed(0)})
                </option>
              {/each}
            </select>
          </div>

          <div class="space-y-1">
            <label for="cmp-b" class="text-[11px] font-mono text-amber-700 dark:text-amber-300">RUN B (COMPARISON)</label>
            <select
              id="cmp-b"
              bind:value={runBId}
              class="ps-inset w-full h-9 px-3 rounded-xl border border-amber-500/40! text-xs font-mono text-slate-900 dark:text-white focus:outline-none"
            >
              {#each session.runs as r}
                <option value={r.id}>
                  {r.config.targetHost} · {formatShortDate(r.startedAtMs)} ({r.summary.rating.tier} {r.summary.rating.score.toFixed(0)})
                </option>
              {/each}
            </select>
          </div>
        </div>

        {#if errorMsg}
          <div class="rounded-xl bg-rose-500/10 border border-rose-500/35 px-3 py-2 text-xs text-rose-700 dark:text-rose-200">
            {errorMsg}
          </div>
        {/if}

        {#if data && ratingDelta && meanDelta && jitterDelta && stdDelta && p99Delta && lossDelta}
          <div class="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-6 gap-2.5 font-mono tabular-nums text-xs">
            <div class="ps-inset rounded-xl border p-3">
              <div class="text-[10px] text-slate-500">RATING</div>
              <div class="text-sm font-bold mt-1 {ratingDelta.cls}">{ratingDelta.text}</div>
              <div class="text-[10px] text-slate-500 mt-1">
                {data.runA.summary.rating.score.toFixed(0)} → {data.runB.summary.rating.score.toFixed(0)}
              </div>
            </div>
            <div class="ps-inset rounded-xl border p-3">
              <div class="text-[10px] text-slate-500">AVG RTT</div>
              <div class="text-sm font-bold mt-1 {meanDelta.cls}">{meanDelta.text}</div>
              <div class="text-[10px] text-slate-500 mt-1">
                {formatMs(data.runA.summary.meanRttMs)} → {formatMs(data.runB.summary.meanRttMs)}
              </div>
            </div>
            <div class="ps-inset rounded-xl border p-3">
              <div class="text-[10px] text-slate-500">JITTER</div>
              <div class="text-sm font-bold mt-1 {jitterDelta.cls}">{jitterDelta.text}</div>
              <div class="text-[10px] text-slate-500 mt-1">
                {formatMs(data.runA.summary.jitterMs)} → {formatMs(data.runB.summary.jitterMs)}
              </div>
            </div>
            <div class="ps-inset rounded-xl border p-3">
              <div class="text-[10px] text-slate-500">STD DEV</div>
              <div class="text-sm font-bold mt-1 {stdDelta.cls}">{stdDelta.text}</div>
              <div class="text-[10px] text-slate-500 mt-1">
                {formatMs(data.runA.summary.stdDevMs)} → {formatMs(data.runB.summary.stdDevMs)}
              </div>
            </div>
            <div class="ps-inset rounded-xl border p-3">
              <div class="text-[10px] text-slate-500">P99 SPIKES</div>
              <div class="text-sm font-bold mt-1 {p99Delta.cls}">{p99Delta.text}</div>
              <div class="text-[10px] text-slate-500 mt-1">
                {formatMs(data.runA.summary.p99RttMs)} → {formatMs(data.runB.summary.p99RttMs)}
              </div>
            </div>
            <div class="ps-inset rounded-xl border p-3">
              <div class="text-[10px] text-slate-500">LOSS</div>
              <div class="text-sm font-bold mt-1 {lossDelta.cls}">{lossDelta.text}</div>
              <div class="text-[10px] text-slate-500 mt-1">
                {formatPct(data.runA.summary.packetLossPct)} → {formatPct(data.runB.summary.packetLossPct)}
              </div>
            </div>
          </div>

          <div class="ps-inset rounded-xl border p-3">
            <div class="flex items-center justify-between text-[11px] font-mono text-slate-500 dark:text-slate-400 mb-2">
              <span>Overlaid RTT Comparison (aligned by ping sequence)</span>
              <span class="flex items-center gap-3">
                <span class="text-cyan-700 dark:text-cyan-300">● Run A</span>
                <span class="text-amber-700 dark:text-amber-300">● Run B</span>
              </span>
            </div>
            <div bind:this={chartEl} class="w-full h-65"></div>
          </div>
        {:else if loading}
          <div class="py-12 text-center text-xs text-slate-500">Loading comparison…</div>
        {/if}
      </div>
    </div>
  </div>
{/if}
