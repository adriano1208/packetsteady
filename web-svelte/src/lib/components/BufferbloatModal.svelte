<script lang="ts">
  import { onDestroy, onMount } from 'svelte';
  import { X, Gauge, Play, Loader2 } from 'lucide-svelte';

  import { client } from '../api/client';
  import { session } from '../state/session.svelte';
  import { theme } from '../state/theme.svelte';
  import type { BufferbloatPhase, BufferbloatPoint, BufferbloatResult } from '../types';
  import { loadECharts, type EChartsInstance, type EChartsModule } from '../utils/echarts';

  let target = $state('1.1.1.1');
  let running = $state(false);
  let currentPhase = $state<BufferbloatPhase | null>(null);
  let points = $state<BufferbloatPoint[]>([]);
  let result = $state<BufferbloatResult | null>(null);
  let errorMsg = $state<string | null>(null);
  let chartEl = $state<HTMLDivElement | null>(null);
  let chart = $state.raw<EChartsInstance | null>(null);
  let echartsMod = $state.raw<EChartsModule | null>(null);
  let unsub: (() => void) | null = null;

  onMount(() => {
    void loadECharts().then((ec) => {
      echartsMod = ec;
    });
  });

  function startTest() {
    stopStream();
    running = true;
    errorMsg = null;
    result = null;
    points = [];
    currentPhase = 'idle';

    unsub = client.streamBufferbloat(target.trim() || '1.1.1.1', {
      onPoint: (pt) => {
        currentPhase = pt.phase;
        points = [...points, pt];
      },
      onCompleted: (res) => {
        result = res;
        running = false;
        currentPhase = null;
        unsub = null;
      },
      onError: (msg) => {
        errorMsg = msg;
        running = false;
        currentPhase = null;
        unsub = null;
      },
    });
  }

  function stopStream() {
    if (unsub) {
      unsub();
      unsub = null;
    }
    running = false;
  }

  function close() {
    stopStream();
    session.showBufferbloatModal = false;
  }

  onDestroy(() => {
    stopStream();
    chart?.dispose();
  });

  $effect(() => {
    const dark = theme.isDark;
    if (!session.showBufferbloatModal || !chartEl || !echartsMod) return;
    if (!chart) {
      chart = echartsMod.init(chartEl, undefined, { renderer: 'canvas' });
    }
    const labels = points.map((p) => `#${p.seq}`);
    const idleSeries = points.map((p) => (p.phase === 'idle' ? p.rttMs : null));
    const loadSeries = points.map((p) => (p.phase === 'loaded' ? p.rttMs : null));
    const recSeries = points.map((p) => (p.phase === 'recovery' ? p.rttMs : null));
    const axisLine = dark ? '#1e2d4a' : '#cbd5e1';
    const axisLabel = dark ? '#64748b' : '#475569';

    chart.setOption({
      animation: false,
      backgroundColor: 'transparent',
      grid: { top: 18, right: 16, bottom: 28, left: 48 },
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
        data: labels,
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
        { name: 'Idle', type: 'line', data: idleSeries, connectNulls: false, lineStyle: { color: dark ? '#22d3ee' : '#0891b2', width: 2 }, itemStyle: { color: dark ? '#22d3ee' : '#0891b2' }, showSymbol: false },
        { name: 'Under Load', type: 'line', data: loadSeries, connectNulls: false, lineStyle: { color: '#f59e0b', width: 2.5 }, itemStyle: { color: '#f59e0b' }, showSymbol: false },
        { name: 'Recovery', type: 'line', data: recSeries, connectNulls: false, lineStyle: { color: '#10b981', width: 2 }, itemStyle: { color: '#10b981' }, showSymbol: false },
      ],
    });
  });

  function gradeColor(grade: string): string {
    if (grade === 'A+' || grade === 'A')
      return 'text-emerald-700 dark:text-emerald-300 bg-emerald-500/15 border-emerald-500/35';
    if (grade === 'B')
      return 'text-cyan-800 dark:text-cyan-200 bg-cyan-500/15 border-cyan-500/35';
    if (grade === 'C')
      return 'text-amber-800 dark:text-amber-200 bg-amber-500/15 border-amber-500/35';
    return 'text-rose-700 dark:text-rose-200 bg-rose-500/15 border-rose-500/35';
  }
</script>

{#if session.showBufferbloatModal}
  <div class="fixed inset-0 z-50 bg-black/60 backdrop-blur-sm flex items-center justify-center p-4">
    <div class="ps-card w-full max-w-2xl rounded-2xl border shadow-2xl overflow-hidden">
      <div class="px-5 py-4 border-b border-slate-200 dark:border-slate-800 flex items-center justify-between">
        <div class="flex items-center gap-2">
          <Gauge class="w-5 h-5 text-amber-600 dark:text-amber-400" />
          <div>
            <h2 class="text-sm font-semibold text-slate-900 dark:text-white">
              Bufferbloat (Under-Load Latency) Test
            </h2>
            <p class="text-[11px] text-slate-500 dark:text-slate-400">
              Measures how much your router/mesh latency inflates during an active 6s download burst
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

      <div class="p-5 space-y-4">
        <div class="flex flex-wrap items-center gap-2.5">
          <input
            type="text"
            bind:value={target}
            disabled={running}
            placeholder="Target IP (e.g. 1.1.1.1)"
            class="ps-inset flex-1 min-w-40 h-9 px-3 rounded-xl border text-xs font-mono text-slate-900 dark:text-white focus:outline-none focus:border-amber-500/60"
          />
          <button
            type="button"
            onclick={startTest}
            disabled={running}
            class="h-9 px-4 rounded-xl bg-amber-500 hover:bg-amber-400 text-white dark:text-slate-950 font-semibold text-xs inline-flex items-center gap-1.5 transition cursor-pointer disabled:opacity-60"
          >
            {#if running}
              <Loader2 class="w-3.5 h-3.5 animate-spin" />
              Running ({currentPhase ?? 'starting'}…)
            {:else}
              <Play class="w-3.5 h-3.5 fill-current" />
              Run ~11s Test
            {/if}
          </button>
        </div>

        <div class="grid grid-cols-3 gap-2 text-[11px] font-mono">
          <div class="rounded-lg px-3 py-1.5 border {currentPhase === 'idle' ? 'bg-cyan-500/15 border-cyan-500/60 text-cyan-800 dark:text-cyan-200' : 'ps-inset text-slate-500'}">
            1. Idle Baseline (3s)
          </div>
          <div class="rounded-lg px-3 py-1.5 border {currentPhase === 'loaded' ? 'bg-amber-500/15 border-amber-500/60 text-amber-800 dark:text-amber-200' : 'ps-inset text-slate-500'}">
            2. Download Load (6s)
          </div>
          <div class="rounded-lg px-3 py-1.5 border {currentPhase === 'recovery' ? 'bg-emerald-500/15 border-emerald-500/60 text-emerald-800 dark:text-emerald-200' : 'ps-inset text-slate-500'}">
            3. Recovery (2s)
          </div>
        </div>

        {#if errorMsg}
          <div class="rounded-xl bg-rose-500/10 border border-rose-500/35 px-3 py-2 text-xs text-rose-700 dark:text-rose-200">
            {errorMsg}
          </div>
        {/if}

        <div class="ps-inset rounded-xl border p-2 h-55">
          <div bind:this={chartEl} class="w-full h-full"></div>
        </div>

        {#if result}
          <div class="ps-inset rounded-xl border p-4 space-y-3">
            <div class="flex flex-wrap items-center justify-between gap-3">
              <div class="flex items-center gap-3">
                <span class="px-3 py-1 rounded-xl text-xl font-bold font-mono border {gradeColor(result.grade)}">
                  {result.grade}
                </span>
                <div>
                  <div class="text-xs font-semibold text-slate-900 dark:text-white">Bufferbloat Grade</div>
                  <div class="text-[11px] text-slate-600 dark:text-slate-400">{result.verdict}</div>
                </div>
              </div>
            </div>

            <div class="grid grid-cols-2 sm:grid-cols-4 gap-2 text-xs font-mono tabular-nums">
              <div class="rounded-lg bg-slate-100 dark:bg-slate-900/90 p-2.5">
                <div class="text-[10px] text-slate-500">IDLE MEDIAN</div>
                <div class="text-cyan-700 dark:text-cyan-300 font-semibold">{result.idleP50Ms?.toFixed(1) ?? '—'} ms</div>
              </div>
              <div class="rounded-lg bg-slate-100 dark:bg-slate-900/90 p-2.5">
                <div class="text-[10px] text-slate-500">LOADED MEDIAN</div>
                <div class="text-amber-700 dark:text-amber-300 font-semibold">{result.loadedP50Ms?.toFixed(1) ?? '—'} ms</div>
              </div>
              <div class="rounded-lg bg-slate-100 dark:bg-slate-900/90 p-2.5">
                <div class="text-[10px] text-slate-500">INFLATION</div>
                <div class="text-rose-700 dark:text-rose-300 font-semibold">+{result.latencyIncreaseMs?.toFixed(1) ?? '—'} ms</div>
              </div>
              <div class="rounded-lg bg-slate-100 dark:bg-slate-900/90 p-2.5">
                <div class="text-[10px] text-slate-500">LOAD RATE</div>
                <div class="text-emerald-700 dark:text-emerald-300 font-semibold">{result.downloadMbps.toFixed(1)} Mbps</div>
              </div>
            </div>
          </div>
        {/if}
      </div>
    </div>
  </div>
{/if}
