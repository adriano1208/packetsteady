<script lang="ts">
  import { Activity, ArrowDownUp, Gauge, ShieldAlert, Sigma, Waves } from 'lucide-svelte';
  import { session } from '../state/session.svelte';
  import { formatMs, formatPct, gradeMeta } from '../utils/format';

  const summary = $derived(session.selectedRun?.summary);
  const grade = $derived(gradeMeta(summary?.grade ?? 'pending'));
</script>

<section class="grid grid-cols-2 sm:grid-cols-3 lg:grid-cols-6 gap-2.5">
  <!-- 1. Live / Last Ping -->
  <div class="ps-card rounded-xl border px-3 py-2.5 flex flex-col justify-between shadow-xs dark:shadow-none">
    <div class="flex items-center justify-between text-[11px] text-slate-500 dark:text-slate-400 gap-1">
      <span class="flex items-center gap-1 truncate">
        <Activity class="w-3 h-3 text-cyan-600 dark:text-cyan-400 shrink-0" />
        Live
      </span>
      <span class="px-1.5 py-0.5 text-[9px] font-semibold rounded-full border shrink-0 {grade.badgeClass}">
        {grade.label}
      </span>
    </div>
    <div class="mt-1.5 flex items-baseline gap-1 font-mono tabular-nums">
      <span class="text-xl font-semibold text-slate-900 dark:text-white">
        {formatMs(summary?.lastRttMs)}
      </span>
      <span class="text-[11px] text-slate-500 dark:text-slate-400">ms</span>
    </div>
    <p class="mt-0.5 text-[10px] text-slate-500 font-mono tabular-nums truncate">
      {summary ? `${summary.received}/${summary.sent} ok` : 'Idle'}
    </p>
  </div>

  <!-- 2. Mean & Median -->
  <div class="ps-card rounded-xl border px-3 py-2.5 flex flex-col justify-between shadow-xs dark:shadow-none">
    <div class="flex items-center justify-between text-[11px] text-slate-500 dark:text-slate-400">
      <span class="flex items-center gap-1">
        <Gauge class="w-3 h-3 text-sky-600 dark:text-sky-400" />
        Average
      </span>
      <span class="text-[10px] font-mono text-slate-400 dark:text-slate-500">Mean</span>
    </div>
    <div class="mt-1.5 flex items-baseline gap-1 font-mono tabular-nums">
      <span class="text-xl font-semibold text-sky-700 dark:text-sky-200">
        {formatMs(summary?.meanRttMs)}
      </span>
      <span class="text-[11px] text-slate-500 dark:text-slate-400">ms</span>
    </div>
    <p
      class="mt-0.5 text-[10px] text-slate-500 font-mono tabular-nums"
      title="Half of all pings were faster than this median"
    >
      Median: <span class="text-slate-700 dark:text-slate-300">{formatMs(summary?.p50RttMs)} ms</span>
    </p>
  </div>

  <!-- 3. Min / Max -->
  <div class="ps-card rounded-xl border px-3 py-2.5 flex flex-col justify-between shadow-xs dark:shadow-none">
    <div class="flex items-center justify-between text-[11px] text-slate-500 dark:text-slate-400">
      <span class="flex items-center gap-1">
        <ArrowDownUp class="w-3 h-3 text-emerald-600 dark:text-emerald-400" />
        Min / Max
      </span>
    </div>
    <div class="mt-1.5 flex items-baseline gap-1 font-mono tabular-nums">
      <span class="text-lg font-semibold text-emerald-600 dark:text-emerald-300">
        {formatMs(summary?.minRttMs)}
      </span>
      <span class="text-slate-400 dark:text-slate-600 text-xs">/</span>
      <span class="text-lg font-semibold text-amber-600 dark:text-amber-300">
        {formatMs(summary?.maxRttMs)}
      </span>
      <span class="text-[10px] text-slate-500 dark:text-slate-400">ms</span>
    </div>
    <p
      class="mt-0.5 text-[10px] text-slate-500 font-mono tabular-nums truncate"
      title="95% and 99% of pings were faster than these values"
    >
      P95 {formatMs(summary?.p95RttMs)} · P99 {formatMs(summary?.p99RttMs)}
    </p>
  </div>

  <!-- 4. Standard Deviation -->
  <div
    class="ps-card rounded-xl border px-3 py-2.5 flex flex-col justify-between shadow-xs dark:shadow-none"
    title="How widely ping times swing around the average — lower means a steadier connection"
  >
    <div class="flex items-center justify-between text-[11px] text-slate-500 dark:text-slate-400">
      <span class="flex items-center gap-1">
        <Sigma class="w-3 h-3 text-violet-600 dark:text-violet-400" />
        Std Dev
      </span>
      <span class="text-[10px] text-slate-400 dark:text-slate-500">Spread</span>
    </div>
    <div class="mt-1.5 flex items-baseline gap-1 font-mono tabular-nums">
      <span class="text-xl font-semibold text-violet-700 dark:text-violet-200">
        {formatMs(summary?.stdDevMs)}
      </span>
      <span class="text-[11px] text-slate-500 dark:text-slate-400">ms</span>
    </div>
    <p class="mt-0.5 text-[10px] text-slate-500 truncate">
      Swing around avg
    </p>
  </div>

  <!-- 5. Jitter -->
  <div
    class="ps-card rounded-xl border px-3 py-2.5 flex flex-col justify-between shadow-xs dark:shadow-none"
    title="Variation in ping delay between back-to-back packets — key for calls and gaming"
  >
    <div class="flex items-center justify-between text-[11px] text-slate-500 dark:text-slate-400">
      <span class="flex items-center gap-1">
        <Waves class="w-3 h-3 text-amber-600 dark:text-amber-400" />
        Jitter
      </span>
      <span class="text-[10px] text-slate-400 dark:text-slate-500">Variance</span>
    </div>
    <div class="mt-1.5 flex items-baseline gap-1 font-mono tabular-nums">
      <span class="text-xl font-semibold text-amber-700 dark:text-amber-200">
        {formatMs(summary?.jitterMs)}
      </span>
      <span class="text-[11px] text-slate-500 dark:text-slate-400">ms</span>
    </div>
    <p class="mt-0.5 text-[10px] text-slate-500 font-mono tabular-nums">
      Avg jump: <span class="text-slate-700 dark:text-slate-300">{formatMs(summary?.meanAbsDeltaMs)} ms</span>
    </p>
  </div>

  <!-- 6. Packet Loss -->
  <div
    class="ps-card rounded-xl border px-3 py-2.5 flex flex-col justify-between transition shadow-xs dark:shadow-none {summary && summary.dropped > 0
      ? 'border-rose-500/50! shadow-md shadow-rose-500/15'
      : ''}"
  >
    <div class="flex items-center justify-between text-[11px] text-slate-500 dark:text-slate-400">
      <span class="flex items-center gap-1">
        <ShieldAlert
          class="w-3 h-3 {summary && summary.dropped > 0 ? 'text-rose-500 dark:text-rose-400' : 'text-emerald-600 dark:text-emerald-400'}"
        />
        Loss
      </span>
    </div>
    <div class="mt-1.5 flex items-baseline gap-1 font-mono tabular-nums">
      <span
        class="text-xl font-semibold {summary && summary.dropped > 0
          ? 'text-rose-600 dark:text-rose-300'
          : 'text-emerald-600 dark:text-emerald-300'}"
      >
        {summary ? formatPct(summary.packetLossPct) : '—'}
      </span>
    </div>
    <p class="mt-0.5 text-[10px] text-slate-500 font-mono tabular-nums truncate">
      {#if summary}
        {summary.dropped} lost · streak {summary.maxDropStreak}
      {:else}
        0 lost
      {/if}
    </p>
  </div>
</section>
