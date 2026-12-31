<script lang="ts">
  import { History, Trash2, Download, ChevronRight } from 'lucide-svelte';
  import { session } from '../state/session.svelte';
  import { client } from '../api/client';
  import { formatMs, formatPct, formatShortDate, gradeMeta } from '../utils/format';

  const RECENT_LIMIT = 3;
  const recentRuns = $derived(session.runs.slice(0, RECENT_LIMIT));
  const extraCount = $derived(Math.max(0, session.runs.length - RECENT_LIMIT));

  async function handleDelete(e: MouseEvent, id: string) {
    e.stopPropagation();
    await session.deleteRun(id);
  }
</script>

<aside class="ps-card flex-1 rounded-2xl border p-4 flex flex-col shadow-sm dark:shadow-none">
  <div class="flex items-center justify-between pb-2.5 border-b border-slate-200 dark:border-slate-800/80">
    <h2 class="text-sm font-semibold text-slate-900 dark:text-white flex items-center gap-2">
      <History class="w-4 h-4 text-cyan-600 dark:text-cyan-400" />
      Recent History
    </h2>
    <div class="flex items-center gap-2">
      <span class="text-[11px] font-mono text-slate-500">
        {session.runs.length} saved
      </span>
      {#if session.runs.length > 0}
        <button
          type="button"
          onclick={() => (session.showClearConfirmModal = true)}
          title="Delete all saved history and start fresh"
          class="inline-flex items-center gap-1 px-1.5 py-0.5 rounded-md text-[10px] font-medium text-rose-600 dark:text-rose-400 hover:bg-rose-500/15 border border-transparent hover:border-rose-500/30 transition cursor-pointer"
        >
          <Trash2 class="w-3 h-3" />
          Clear
        </button>
      {/if}
    </div>
  </div>

  {#if session.runs.length === 0}
    <div class="flex flex-col items-center justify-center text-center py-8 px-3">
      <p class="text-xs font-medium text-slate-600 dark:text-slate-400">No saved runs yet</p>
      <p class="text-[11px] text-slate-500 mt-1">
        Every stability audit is persisted automatically to SQLite so you can revisit and export it anytime.
      </p>
    </div>
  {:else}
    <div class="mt-3 space-y-2">
      {#each recentRuns as run (run.id)}
        <div
          role="button"
          tabindex="0"
          onclick={() => session.selectRun(run.id)}
          onkeydown={(e) => e.key === 'Enter' && session.selectRun(run.id)}
          class="group rounded-xl p-2.5 border text-left transition cursor-pointer {session.selectedRun?.id === run.id
            ? 'bg-cyan-500/10 border-cyan-500/50 shadow-xs'
            : 'ps-inset hover:border-slate-300 dark:hover:border-slate-700'}"
        >
          <div class="flex items-start justify-between gap-2">
            <div class="min-w-0">
              <div class="flex items-center gap-1.5">
                <span
                  class="w-2 h-2 rounded-full shrink-0 {gradeMeta(run.summary.grade).dotClass} {run.status === 'running' ? 'animate-pulse' : ''}"
                ></span>
                <span class="text-xs font-mono font-semibold text-slate-900 dark:text-white truncate">
                  {run.config.targetHost}
                </span>
                {#if run.summary.sent > 0}
                  <span class="px-1.5 py-0.5 rounded bg-slate-200/80 dark:bg-slate-800/90 text-[10px] font-mono text-cyan-800 dark:text-cyan-300 shrink-0">
                    {run.summary.rating.tier} · {run.summary.rating.score.toFixed(0)}
                  </span>
                {/if}
              </div>
              <p class="text-[10px] text-slate-500 mt-0.5">
                {formatShortDate(run.startedAtMs)} · {run.status}
              </p>
            </div>

            <div class="flex items-center gap-0.5 opacity-70 group-hover:opacity-100 transition">
              <button
                type="button"
                onclick={(e) => {
                  e.stopPropagation();
                  void session.exportRun('csv', run.id);
                }}
                title="Export CSV"
                class="p-1 rounded-md text-slate-500 dark:text-slate-400 hover:text-cyan-600 dark:hover:text-cyan-300 hover:bg-slate-200/70 dark:hover:bg-slate-800 cursor-pointer"
              >
                <Download class="w-3.5 h-3.5" />
              </button>
              <button
                type="button"
                onclick={(e) => handleDelete(e, run.id)}
                title="Delete run"
                class="p-1 rounded-md text-slate-500 dark:text-slate-400 hover:text-rose-600 dark:hover:text-rose-400 hover:bg-slate-200/70 dark:hover:bg-slate-800 cursor-pointer"
              >
                <Trash2 class="w-3.5 h-3.5" />
              </button>
            </div>
          </div>

          <div class="mt-2 grid grid-cols-3 gap-1.5 text-[11px] font-mono tabular-nums">
            <div class="rounded-md bg-slate-100 dark:bg-slate-900/90 px-2 py-1">
              <div class="text-[9px] text-slate-500">AVG</div>
              <div class="text-slate-800 dark:text-slate-200">{formatMs(run.summary.meanRttMs)}ms</div>
            </div>
            <div
              class="rounded-md bg-slate-100 dark:bg-slate-900/90 px-2 py-1"
              title="Standard deviation (lower means steadier pings)"
            >
              <div class="text-[9px] text-slate-500">STD DEV</div>
              <div class="text-violet-700 dark:text-violet-300">{formatMs(run.summary.stdDevMs)}ms</div>
            </div>
            <div class="rounded-md bg-slate-100 dark:bg-slate-900/90 px-2 py-1">
              <div class="text-[9px] text-slate-500">LOSS</div>
              <div class={run.summary.dropped > 0 ? 'text-rose-600 dark:text-rose-300' : 'text-emerald-600 dark:text-emerald-300'}>
                {formatPct(run.summary.packetLossPct)}
              </div>
            </div>
          </div>
        </div>
      {/each}
    </div>

    <button
      type="button"
      onclick={() => (session.showHistoryModal = true)}
      class="mt-auto pt-3 w-full"
    >
      <span
        class="w-full py-2 px-3 rounded-xl ps-inset border text-xs font-medium text-slate-700 dark:text-slate-200 hover:border-cyan-500/50 hover:text-cyan-700 dark:hover:text-cyan-300 inline-flex items-center justify-center gap-1 transition cursor-pointer"
      >
        {#if extraCount > 0}
          View all {session.runs.length} runs (+{extraCount} more)
        {:else}
          Browse full history ({session.runs.length})
        {/if}
        <ChevronRight class="w-3.5 h-3.5" />
      </span>
    </button>
  {/if}
</aside>
