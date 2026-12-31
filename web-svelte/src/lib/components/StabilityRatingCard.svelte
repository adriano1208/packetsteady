<script lang="ts">
  import {
    Award,
    TrendingUp,
    TrendingDown,
    Minus,
    Video,
    Gamepad2,
    Tv,
    Info,
  } from 'lucide-svelte';
  import { session } from '../state/session.svelte';
  import { theme } from '../state/theme.svelte';
  import type { WorkloadStatus } from '../types';

  const summary = $derived(session.selectedRun?.summary);
  const rating = $derived(summary?.rating);
  const hasData = $derived((summary?.sent ?? 0) > 0 && rating !== undefined);

  const radius = 42;
  const circumference = 2 * Math.PI * radius;

  const scorePct = $derived(hasData && rating ? Math.max(0, Math.min(100, rating.score)) : 0);
  const dashOffset = $derived(circumference * (1 - scorePct / 100));

  const tone = $derived.by(() => {
    const s = scorePct;
    const dark = theme.isDark;
    if (!hasData) {
      return {
        stroke: dark ? '#334155' : '#cbd5e1',
        text: 'text-slate-500 dark:text-slate-400',
        pill: 'bg-slate-200 dark:bg-slate-800 text-slate-600 dark:text-slate-300 border-slate-300 dark:border-slate-700',
        glow: '',
      };
    }
    if (s >= 88) {
      return {
        stroke: dark ? '#34d399' : '#10b981',
        text: 'text-emerald-700 dark:text-emerald-300',
        pill: 'bg-emerald-500/15 text-emerald-700 dark:text-emerald-300 border-emerald-500/35',
        glow: dark ? 'drop-shadow-[0_0_8px_rgba(52,211,153,0.35)]' : '',
      };
    }
    if (s >= 78) {
      return {
        stroke: dark ? '#22d3ee' : '#0891b2',
        text: 'text-cyan-700 dark:text-cyan-300',
        pill: 'bg-cyan-500/15 text-cyan-800 dark:text-cyan-200 border-cyan-500/35',
        glow: dark ? 'drop-shadow-[0_0_8px_rgba(34,211,238,0.35)]' : '',
      };
    }
    if (s >= 60) {
      return {
        stroke: dark ? '#f59e0b' : '#d97706',
        text: 'text-amber-700 dark:text-amber-300',
        pill: 'bg-amber-500/15 text-amber-800 dark:text-amber-200 border-amber-500/35',
        glow: dark ? 'drop-shadow-[0_0_8px_rgba(245,158,11,0.35)]' : '',
      };
    }
    if (s >= 40) {
      return {
        stroke: '#f97316',
        text: 'text-orange-700 dark:text-orange-300',
        pill: 'bg-orange-500/15 text-orange-800 dark:text-orange-200 border-orange-500/35',
        glow: '',
      };
    }
    return {
      stroke: '#f43f5e',
      text: 'text-rose-700 dark:text-rose-300',
      pill: 'bg-rose-500/15 text-rose-700 dark:text-rose-200 border-rose-500/35',
      glow: dark ? 'drop-shadow-[0_0_8px_rgba(244,63,94,0.35)]' : '',
    };
  });

  function barColor(score: number): string {
    if (score >= 88) return 'bg-emerald-500 dark:bg-emerald-400';
    if (score >= 75) return 'bg-cyan-500 dark:bg-cyan-400';
    if (score >= 55) return 'bg-amber-500 dark:bg-amber-400';
    if (score >= 35) return 'bg-orange-500 dark:bg-orange-400';
    return 'bg-rose-500';
  }

  function workloadBadge(status: WorkloadStatus): { label: string; cls: string } {
    switch (status) {
      case 'excellent':
        return {
          label: 'Great',
          cls: 'bg-emerald-500/15 text-emerald-700 dark:text-emerald-300 border-emerald-500/30',
        };
      case 'good':
        return {
          label: 'Good',
          cls: 'bg-cyan-500/15 text-cyan-800 dark:text-cyan-200 border-cyan-500/30',
        };
      case 'fair':
        return {
          label: 'Fair',
          cls: 'bg-amber-500/15 text-amber-800 dark:text-amber-200 border-amber-500/30',
        };
      default:
        return {
          label: 'Poor',
          cls: 'bg-rose-500/15 text-rose-700 dark:text-rose-300 border-rose-500/30',
        };
    }
  }

  const videoBadge = $derived(rating ? workloadBadge(rating.readiness.videoCalls) : null);
  const gamingBadge = $derived(rating ? workloadBadge(rating.readiness.gaming) : null);
  const streamingBadge = $derived(rating ? workloadBadge(rating.readiness.streaming) : null);

  const sparklinePoints = $derived.by(() => {
    const pts = session.ratingHistory;
    if (pts.length < 2) return '';
    const w = 136;
    const h = 24;
    const minVal = Math.max(0, Math.min(...pts) - 5);
    const maxVal = Math.min(100, Math.max(...pts) + 5);
    const range = Math.max(10, maxVal - minVal);
    return pts
      .map((val, i) => {
        const x = (i / (pts.length - 1)) * w;
        const y = h - ((val - minVal) / range) * (h - 4) - 2;
        return `${x.toFixed(1)},${y.toFixed(1)}`;
      })
      .join(' ');
  });
</script>

<section
  class="ps-card rounded-2xl border p-4 shadow-sm dark:shadow-xl dark:shadow-black/20 space-y-3.5"
>
  <!-- Header -->
  <div class="flex items-center justify-between gap-2 pb-2.5 border-b border-slate-200 dark:border-slate-800/80">
    <div class="flex items-center gap-1.5">
      <Award class="w-4 h-4 text-cyan-600 dark:text-cyan-400" />
      <h2 class="text-sm font-semibold text-slate-900 dark:text-white">Stability Rating</h2>
    </div>
    {#if session.isRunning}
      <span
        class="inline-flex items-center gap-1 px-1.5 py-0.5 rounded-full bg-cyan-500/15 border border-cyan-500/30 text-[10px] font-mono text-cyan-700 dark:text-cyan-300"
        title="Blends 75% full-run stability with 25% recent 60-ping momentum"
      >
        <span class="w-1.5 h-1.5 rounded-full bg-cyan-500 dark:bg-cyan-400 animate-pulse"></span>
        LIVE · {rating?.sampleCount ?? 0} pings
      </span>
    {:else}
      <span class="text-[10px] font-mono text-slate-500">
        {hasData && rating ? `${rating.sampleCount} pings scored` : 'Weighted 0–100'}
      </span>
    {/if}
  </div>

  <!-- Compact Hero: Gauge + Grade + Trend + Sparkline side-by-side -->
  <div class="flex items-center gap-3.5">
    <div class="relative w-24 h-24 shrink-0 flex items-center justify-center">
      <svg class="w-24 h-24 -rotate-90" viewBox="0 0 100 100" aria-hidden="true">
        <circle
          cx="50"
          cy="50"
          r={radius}
          stroke={theme.isDark ? '#16223a' : '#e2e8f0'}
          stroke-width="8"
          fill="none"
        />
        <circle
          cx="50"
          cy="50"
          r={radius}
          stroke={tone.stroke}
          stroke-width="8"
          stroke-linecap="round"
          fill="none"
          stroke-dasharray={circumference}
          stroke-dashoffset={dashOffset}
          class="transition-all duration-500 ease-out {tone.glow}"
        />
      </svg>

      <div class="absolute inset-0 flex flex-col items-center justify-center">
        <span class="text-2xl font-bold font-mono tabular-nums text-slate-900 dark:text-white leading-none">
          {hasData && rating ? rating.score.toFixed(0) : '—'}
        </span>
        <span class="text-[9px] font-mono text-slate-500 mt-0.5">/ 100</span>
      </div>
    </div>

    <div class="min-w-0 flex-1 space-y-1.5">
      <div class="flex items-center gap-1.5">
        <span class="px-2 py-0.5 rounded-md text-xs font-bold font-mono border {tone.pill}">
          {hasData && rating ? rating.tier : '—'}
        </span>
        <span class="text-sm font-semibold truncate {tone.text}">
          {hasData && rating ? rating.label : 'Waiting'}
        </span>
      </div>

      {#if hasData && rating}
        <div class="flex items-center gap-1.5 text-[11px] font-mono tabular-nums">
          {#if rating.trend === 'improving'}
            <span class="inline-flex items-center gap-0.5 text-emerald-600 dark:text-emerald-300">
              <TrendingUp class="w-3 h-3" />
              +{Math.abs(rating.trendDelta).toFixed(1)}
            </span>
          {:else if rating.trend === 'declining'}
            <span class="inline-flex items-center gap-0.5 text-rose-600 dark:text-rose-300">
              <TrendingDown class="w-3 h-3" />
              -{Math.abs(rating.trendDelta).toFixed(1)}
            </span>
          {:else}
            <span class="inline-flex items-center gap-0.5 text-slate-500 dark:text-slate-400">
              <Minus class="w-3 h-3" />
              Steady
            </span>
          {/if}
          <span class="text-slate-400 dark:text-slate-600">·</span>
          <span
            class="text-slate-500 dark:text-slate-400"
            title="Score over the last {rating.windowSize} pings (blended 25% with 75% full-run score of {rating.overallScore.toFixed(0)})"
          >
            Recent {rating.windowSize}: <strong class="text-slate-800 dark:text-slate-200">{rating.recentScore.toFixed(0)}</strong>
          </span>
        </div>

        {#if sparklinePoints}
          <svg width="136" height="24" viewBox="0 0 136 24" class="overflow-visible">
            <polyline
              fill="none"
              stroke={tone.stroke}
              stroke-width="1.8"
              stroke-linecap="round"
              stroke-linejoin="round"
              points={sparklinePoints}
            />
          </svg>
        {/if}
      {/if}
    </div>
  </div>

  <!-- Weighted Factor Breakdown Bars -->
  <div class="space-y-2 pt-1">
    {#if hasData && rating && rating.factors.length > 0}
      {#each rating.factors as factor (factor.key)}
        <div class="space-y-0.5">
          <div class="flex items-center justify-between text-[11px] gap-1.5">
            <span class="text-slate-700 dark:text-slate-300 truncate">
              {factor.label}
              <span class="text-[10px] font-mono text-slate-400 dark:text-slate-500">({factor.weightPct}%)</span>
            </span>
            <span class="font-mono tabular-nums shrink-0 text-slate-500 dark:text-slate-400 text-[10px]">
              {factor.metricDisplay} · <strong class="text-slate-900 dark:text-white text-[11px]">{factor.score.toFixed(0)}</strong>
            </span>
          </div>
          <div class="h-1.5 w-full rounded-full bg-slate-200 dark:bg-[#070d19] overflow-hidden">
            <div
              class="h-full rounded-full transition-all duration-300 {barColor(factor.score)}"
              style="width: {Math.max(2, Math.min(100, factor.score))}%"
            ></div>
          </div>
        </div>
      {/each}
    {:else}
      <div class="ps-inset rounded-lg border p-3 text-center text-[11px] text-slate-500">
        Weighted factors stream live once a test starts.
      </div>
    {/if}
  </div>

  <!-- Compact 3-up Workload Readiness -->
  {#if hasData && videoBadge && gamingBadge && streamingBadge}
    <div class="grid grid-cols-3 gap-1.5 pt-1 border-t border-slate-200 dark:border-slate-800/70">
      <div class="ps-inset rounded-lg border p-2 text-center space-y-1">
        <div class="flex items-center justify-center gap-1 text-[10px] text-slate-500 dark:text-slate-400">
          <Video class="w-3 h-3 text-sky-600 dark:text-sky-400" />
          Calls
        </div>
        <span class="inline-block px-1.5 py-0.5 rounded text-[10px] font-medium border {videoBadge.cls}">
          {videoBadge.label}
        </span>
      </div>
      <div class="ps-inset rounded-lg border p-2 text-center space-y-1">
        <div class="flex items-center justify-center gap-1 text-[10px] text-slate-500 dark:text-slate-400">
          <Gamepad2 class="w-3 h-3 text-violet-600 dark:text-violet-400" />
          Gaming
        </div>
        <span class="inline-block px-1.5 py-0.5 rounded text-[10px] font-medium border {gamingBadge.cls}">
          {gamingBadge.label}
        </span>
      </div>
      <div class="ps-inset rounded-lg border p-2 text-center space-y-1">
        <div class="flex items-center justify-center gap-1 text-[10px] text-slate-500 dark:text-slate-400">
          <Tv class="w-3 h-3 text-amber-600 dark:text-amber-400" />
          Stream
        </div>
        <span class="inline-block px-1.5 py-0.5 rounded text-[10px] font-medium border {streamingBadge.cls}">
          {streamingBadge.label}
        </span>
      </div>
    </div>
  {/if}

  <!-- Compact Insight -->
  <div class="ps-inset rounded-xl border px-2.5 py-2 text-[11px] text-slate-600 dark:text-slate-300 flex items-start gap-2">
    <Info class="w-3.5 h-3.5 text-cyan-600 dark:text-cyan-400 shrink-0 mt-0.5" />
    <p class="leading-snug">
      {hasData && rating
        ? rating.insight
        : 'Start a test to evaluate stability factors and live connection readiness.'}
    </p>
  </div>
</section>
