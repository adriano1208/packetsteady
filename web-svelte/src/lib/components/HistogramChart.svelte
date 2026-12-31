<script lang="ts">
  import { onMount } from 'svelte';
  import { BarChart3 } from 'lucide-svelte';

  import { session } from '../state/session.svelte';
  import { theme } from '../state/theme.svelte';
  import { loadECharts, type EChartsInstance } from '../utils/echarts';
  import { formatMs } from '../utils/format';

  let containerEl = $state<HTMLDivElement | null>(null);
  let chart = $state.raw<EChartsInstance | null>(null);
  let visibleTick = $state(0);
  let lastDrawAt = 0;
  let lastThemeKey = '';
  let pendingTimer: ReturnType<typeof setTimeout> | null = null;

  const summary = $derived(session.selectedRun?.summary);
  const hasOkSamples = $derived(session.hasOkSamples);

  function buildHistogram(rtts: number[], binCount = 14) {
    if (rtts.length === 0) return { labels: [] as string[], counts: [] as number[] };
    const min = Math.min(...rtts);
    const max = Math.max(...rtts);
    if (max - min < 0.05) {
      return {
        labels: [`${min.toFixed(1)} ms`],
        counts: [rtts.length],
      };
    }

    const bins = Math.min(binCount, Math.max(5, Math.ceil(Math.sqrt(rtts.length))));
    const width = (max - min) / bins;
    const counts = new Array<number>(bins).fill(0);

    for (const v of rtts) {
      const idx = Math.min(bins - 1, Math.floor((v - min) / width));
      counts[idx]++;
    }

    const labels = counts.map((_, i) => {
      const lo = min + i * width;
      const hi = lo + width;
      return `${lo.toFixed(1)}–${hi.toFixed(1)}`;
    });

    return { labels, counts };
  }

  onMount(() => {
    let cancelled = false;
    let observer: ResizeObserver | null = null;

    const onVisibility = () => {
      if (!document.hidden) {
        visibleTick++;
      }
    };
    document.addEventListener('visibilitychange', onVisibility);

    void loadECharts().then((ec) => {
      if (cancelled || !containerEl) return;
      const instance = ec.init(containerEl, undefined, { renderer: 'canvas' });
      chart = instance;
      observer = new ResizeObserver(() => instance.resize());
      observer.observe(containerEl);
    });

    return () => {
      cancelled = true;
      document.removeEventListener('visibilitychange', onVisibility);
      if (pendingTimer !== null) {
        clearTimeout(pendingTimer);
        pendingTimer = null;
      }
      observer?.disconnect();
      chart?.dispose();
      chart = null;
    };
  });

  function renderHistogram(instance: EChartsInstance, dark: boolean, rtts: number[], notMerge: boolean) {

    const { labels, counts } = buildHistogram(rtts);
    const total = counts.length || 1;
    const axisLineColor = dark ? '#1e2d4a' : '#cbd5e1';
    const axisLabelColor = dark ? '#64748b' : '#475569';
    const splitLineColor = dark ? 'rgba(30, 45, 74, 0.5)' : 'rgba(203, 213, 225, 0.8)';

    instance.setOption(
      {
        animation: false,
        backgroundColor: 'transparent',
        grid: {
          top: 14,
          right: 12,
          bottom: 30,
          left: 40,
        },
        tooltip: {
          trigger: 'axis',
          axisPointer: { type: 'shadow' },
          backgroundColor: dark ? 'rgba(11, 18, 33, 0.96)' : 'rgba(255, 255, 255, 0.97)',
          borderColor: axisLineColor,
          textStyle: {
            color: dark ? '#e2e8f0' : '#0f172a',
            fontFamily: 'JetBrains Mono Variable, JetBrains Mono, monospace',
            fontSize: 11,
          },
          formatter: (params: unknown) => {
            const list = Array.isArray(params) ? params : [];
            if (!list.length) return '';
            const p = list[0];
            const pct = rtts.length > 0 ? ((p.value / rtts.length) * 100).toFixed(1) : '0';
            return `${p.name} ms<br/><strong>${p.value}</strong> packets (${pct}%)`;
          },
        },
        xAxis: {
          type: 'category',
          data: labels,
          axisLine: { lineStyle: { color: axisLineColor } },
          axisLabel: {
            color: axisLabelColor,
            fontFamily: 'JetBrains Mono Variable, JetBrains Mono, monospace',
            fontSize: 10,
            interval: 'auto',
          },
        },
        yAxis: {
          type: 'value',
          minInterval: 1,
          axisLabel: {
            color: axisLabelColor,
            fontFamily: 'JetBrains Mono Variable, JetBrains Mono, monospace',
            fontSize: 10,
          },
          splitLine: {
            lineStyle: { color: splitLineColor, type: 'dashed' },
          },
        },
        series: [
          {
            type: 'bar',
            barCategoryGap: '18%',
            data: counts.map((val, idx) => {
              const ratio = idx / total;
              const color =
                ratio > 0.78
                  ? dark
                    ? '#f59e0b'
                    : '#d97706'
                  : ratio > 0.55
                    ? dark
                      ? '#38bdf8'
                      : '#0284c7'
                    : dark
                      ? '#22d3ee'
                      : '#0891b2';
              return {
                value: val,
                itemStyle: {
                  color,
                  borderRadius: [4, 4, 0, 0],
                },
              };
            }),
          },
        ],
      },
      { notMerge, lazyUpdate: true },
    );
  }

  $effect(() => {
    void session.samplesVersion;
    void visibleTick;
    const dark = theme.isDark;
    const samples = session.samples;
    const isRunning = session.isRunning;
    const runId = session.selectedRun?.id ?? '';
    const instance = chart;

    if (!instance || document.hidden) return;

    const themeKey = `${runId}|${dark}`;
    const notMerge = themeKey !== lastThemeKey;

    const execute = () => {
      pendingTimer = null;
      lastDrawAt = performance.now();
      lastThemeKey = themeKey;
      const rtts: number[] = [];
      for (let i = 0; i < samples.length; i++) {
        const s = samples[i];
        if (s.status === 'ok' && s.rttMs !== null) rtts.push(s.rttMs);
      }
      renderHistogram(instance, dark, rtts, notMerge);
    };

    if (pendingTimer !== null) {
      clearTimeout(pendingTimer);
      pendingTimer = null;
    }

    const elapsed = performance.now() - lastDrawAt;
    if (!isRunning || notMerge || elapsed >= 2000) {
      execute();
    } else {
      pendingTimer = setTimeout(execute, 2000 - elapsed);
    }
  });
</script>

<div class="ps-card rounded-2xl border p-4 sm:p-5 h-full min-h-72 flex flex-col gap-3 shadow-sm dark:shadow-none">
  <div class="flex flex-wrap items-center justify-between gap-2 shrink-0">
    <div>
      <h2 class="text-sm font-semibold text-slate-900 dark:text-white flex items-center gap-2">
        <BarChart3 class="w-4 h-4 text-amber-600 dark:text-amber-400" />
        Latency Distribution
      </h2>
      <p class="text-xs text-slate-500 dark:text-slate-400 mt-0.5">
        Tight clustering = steady line · long right tail = spikes
      </p>
    </div>

    <div class="flex items-center gap-1.5 font-mono text-[11px] tabular-nums">
      <span
        class="ps-inset px-2 py-1 rounded-lg border text-slate-600 dark:text-slate-300"
        title="Median: half of all pings were faster than this"
      >
        Median <strong class="text-cyan-700 dark:text-cyan-300">{formatMs(summary?.p50RttMs)}</strong>
      </span>
      <span
        class="ps-inset px-2 py-1 rounded-lg border text-slate-600 dark:text-slate-300"
        title="95th percentile: 95% of pings were faster than this"
      >
        P95 <strong class="text-sky-700 dark:text-sky-300">{formatMs(summary?.p95RttMs)}</strong>
      </span>
      <span
        class="ps-inset px-2 py-1 rounded-lg border text-slate-600 dark:text-slate-300"
        title="99th percentile: captures your worst 1% latency spikes"
      >
        P99 <strong class="text-amber-700 dark:text-amber-300">{formatMs(summary?.p99RttMs)}</strong>
      </span>
    </div>
  </div>

  <div class="relative flex-1 min-h-0 w-full">
    <div bind:this={containerEl} class="w-full h-full"></div>
    {#if !hasOkSamples}
      <div class="absolute inset-0 flex items-center justify-center text-xs text-slate-500 pointer-events-none">
        Histogram populates as replies arrive
      </div>
    {/if}
  </div>
</div>
