<script lang="ts">
  import { History, Search, X, Download, Trash2, ExternalLink } from 'lucide-svelte';
  import { client } from '../api/client';
  import { session } from '../state/session.svelte';
  import type { TestRun } from '../types';
  import { formatMs, formatPct, formatShortDate, gradeMeta } from '../utils/format';

  let allRuns = $state<TestRun[]>([]);
  let loading = $state(false);
  let search = $state('');
  let statusFilter = $state<'all' | 'completed' | 'stopped' | 'running'>('all');

  $effect(() => {
    if (!session.showHistoryModal) return;
    loading = true;
    client
      .listRuns(200)
      .then((list) => {
        allRuns = list;
      })
      .finally(() => {
        loading = false;
      });
  });

  const filteredRuns = $derived.by(() => {
    const q = search.trim().toLowerCase();
    return allRuns.filter((r) => {
      if (statusFilter !== 'all' && r.status !== statusFilter) return false;
      if (!q) return true;
      return (
        r.config.targetHost.toLowerCase().includes(q) ||
        (r.config.gatewayHost?.toLowerCase().includes(q) ?? false) ||
        (r.wifiSsid?.toLowerCase().includes(q) ?? false) ||
        r.config.protocol.toLowerCase().includes(q)
      );
    });
  });

  async function openRun(id: string) {
    session.showHistoryModal = false;
    await session.selectRun(id);
  }

  async function removeRun(id: string) {
    await session.deleteRun(id);
    allRuns = allRuns.filter((r) => r.id !== id);
  }

  function close() {
    session.showHistoryModal = false;
  }
</script>

{#if session.showHistoryModal}
  <div class="fixed inset-0 z-50 bg-black/60 backdrop-blur-sm flex items-center justify-center p-4">
    <div
      class="ps-card w-full max-w-5xl rounded-2xl border shadow-2xl overflow-hidden max-h-[88vh] flex flex-col"
    >
      <!-- Header -->
      <div
        class="px-5 py-4 border-b border-slate-200 dark:border-slate-800 flex items-center justify-between gap-3"
      >
        <div class="flex items-center gap-2">
          <History class="w-5 h-5 text-cyan-600 dark:text-cyan-400" />
          <div>
            <h2 class="text-sm font-semibold text-slate-900 dark:text-white">
              All Saved Stability Runs
            </h2>
            <p class="text-[11px] text-slate-500 dark:text-slate-400">
              Showing {filteredRuns.length} of {allRuns.length} persisted SQLite test runs
            </p>
          </div>
        </div>
        <div class="flex items-center gap-2">
          {#if allRuns.length > 0}
            <button
              type="button"
              onclick={() => (session.showClearConfirmModal = true)}
              class="inline-flex items-center gap-1.5 px-2.5 py-1.5 rounded-lg bg-rose-500/15 hover:bg-rose-500/25 text-rose-700 dark:text-rose-300 border border-rose-500/35 text-xs font-medium transition cursor-pointer"
            >
              <Trash2 class="w-3.5 h-3.5" />
              Delete All
            </button>
          {/if}
          <button
            type="button"
            onclick={close}
            class="p-1.5 rounded-lg text-slate-500 hover:text-slate-900 dark:text-slate-400 dark:hover:text-white hover:bg-slate-200/70 dark:hover:bg-slate-800 cursor-pointer"
          >
            <X class="w-4 h-4" />
          </button>
        </div>
      </div>

      <!-- Search & Filter Bar -->
      <div
        class="px-5 py-3 border-b border-slate-200 dark:border-slate-800/80 flex flex-wrap items-center gap-2.5"
      >
        <div class="relative flex-1 min-w-50">
          <Search class="w-3.5 h-3.5 text-slate-400 absolute left-3 top-1/2 -translate-y-1/2" />
          <input
            type="text"
            bind:value={search}
            placeholder="Filter by target IP, host, protocol, or Wi-Fi SSID…"
            class="ps-inset w-full h-9 pl-8 pr-3 rounded-xl border text-xs text-slate-900 dark:text-white placeholder:text-slate-400 focus:outline-none focus:border-cyan-500/60"
          />
        </div>

        <div class="flex items-center gap-1">
          {#each ['all', 'completed', 'stopped', 'running'] as st}
            <button
              type="button"
              onclick={() => (statusFilter = st as typeof statusFilter)}
              class="px-2.5 py-1.5 rounded-lg text-xs capitalize border transition cursor-pointer {statusFilter === st
                ? 'bg-cyan-500/15 border-cyan-500/50 text-cyan-800 dark:text-cyan-200'
                : 'ps-inset text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-white'}"
            >
              {st}
            </button>
          {/each}
        </div>
      </div>

      <!-- Table -->
      <div class="flex-1 overflow-y-auto">
        {#if loading}
          <div class="py-16 text-center text-xs text-slate-500">Loading saved runs…</div>
        {:else if filteredRuns.length === 0}
          <div class="py-16 text-center text-xs text-slate-500">
            No saved runs match your filter.
          </div>
        {:else}
          <table class="w-full text-left border-collapse text-xs">
            <thead
              class="sticky top-0 bg-slate-100 dark:bg-slate-900/95 border-b border-slate-200 dark:border-slate-800 text-[10px] font-mono uppercase tracking-wider text-slate-500"
            >
              <tr>
                <th class="py-2.5 px-4">Target</th>
                <th class="py-2.5 px-3">Started</th>
                <th class="py-2.5 px-3">Rating</th>
                <th class="py-2.5 px-3 text-right">Avg</th>
                <th class="py-2.5 px-3 text-right">Std Dev</th>
                <th class="py-2.5 px-3 text-right">Jitter</th>
                <th class="py-2.5 px-3 text-right">P99</th>
                <th class="py-2.5 px-3 text-right">Loss</th>
                <th class="py-2.5 px-4 text-right">Actions</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-200/80 dark:divide-slate-800/70 font-mono tabular-nums">
              {#each filteredRuns as run (run.id)}
                <tr
                  class="transition hover:bg-slate-100/80 dark:hover:bg-slate-800/40 {session.selectedRun?.id === run.id
                    ? 'bg-cyan-500/8'
                    : ''}"
                >
                  <td class="py-2.5 px-4">
                    <div class="flex items-center gap-2">
                      <span
                        class="w-2 h-2 rounded-full shrink-0 {gradeMeta(run.summary.grade).dotClass} {run.status === 'running' ? 'animate-pulse' : ''}"
                      ></span>
                      <div>
                        <div class="font-semibold text-slate-900 dark:text-white flex items-center gap-1.5">
                          <span>{run.config.targetHost}</span>
                          <span class="px-1 py-0.5 rounded bg-slate-200 dark:bg-slate-800 text-[9px] uppercase text-slate-600 dark:text-slate-300">
                            {run.config.protocol}
                          </span>
                        </div>
                        <div class="text-[10px] text-slate-500 font-sans">
                          {run.summary.sent} pings
                          {#if run.config.gatewayHost}
                            · vs {run.config.gatewayHost}
                          {/if}
                          {#if run.wifiSsid}
                            · {run.wifiSsid}
                          {/if}
                        </div>
                      </div>
                    </div>
                  </td>
                  <td class="py-2.5 px-3 text-slate-600 dark:text-slate-400 font-sans">
                    <div>{formatShortDate(run.startedAtMs)}</div>
                    <div class="text-[10px] capitalize text-slate-500">{run.status}</div>
                  </td>
                  <td class="py-2.5 px-3">
                    {#if run.summary.sent > 0}
                      <span
                        class="inline-flex items-center gap-1 px-2 py-0.5 rounded-md border text-[11px] font-semibold {gradeMeta(run.summary.grade).badgeClass}"
                      >
                        {run.summary.rating.tier} · {run.summary.rating.score.toFixed(0)}
                      </span>
                    {:else}
                      <span class="text-slate-400">—</span>
                    {/if}
                  </td>
                  <td class="py-2.5 px-3 text-right text-slate-800 dark:text-slate-200">
                    {formatMs(run.summary.meanRttMs)} ms
                  </td>
                  <td class="py-2.5 px-3 text-right text-violet-700 dark:text-violet-300">
                    {formatMs(run.summary.stdDevMs)} ms
                  </td>
                  <td class="py-2.5 px-3 text-right text-amber-700 dark:text-amber-300">
                    {formatMs(run.summary.jitterMs)} ms
                  </td>
                  <td class="py-2.5 px-3 text-right text-slate-700 dark:text-slate-300">
                    {formatMs(run.summary.p99RttMs)} ms
                  </td>
                  <td
                    class="py-2.5 px-3 text-right {run.summary.dropped > 0
                      ? 'text-rose-600 dark:text-rose-300 font-semibold'
                      : 'text-emerald-600 dark:text-emerald-300'}"
                  >
                    {formatPct(run.summary.packetLossPct)}
                  </td>
                  <td class="py-2.5 px-4 text-right">
                    <div class="inline-flex items-center justify-end gap-1">
                      <button
                        type="button"
                        onclick={() => openRun(run.id)}
                        class="inline-flex items-center gap-1 px-2 py-1 rounded-md bg-cyan-500/15 hover:bg-cyan-500/25 text-cyan-800 dark:text-cyan-200 border border-cyan-500/30 text-[11px] font-sans font-medium cursor-pointer"
                      >
                        <ExternalLink class="w-3 h-3" />
                        Inspect
                      </button>
                      <button
                        type="button"
                        onclick={() => void session.exportRun('csv', run.id)}
                        title="Download CSV"
                        class="p-1.5 rounded-md text-slate-500 hover:text-cyan-700 dark:text-slate-400 dark:hover:text-cyan-300 hover:bg-slate-200/70 dark:hover:bg-slate-800 cursor-pointer"
                      >
                        <Download class="w-3.5 h-3.5" />
                      </button>
                      <button
                        type="button"
                        onclick={() => removeRun(run.id)}
                        title="Delete run"
                        class="p-1.5 rounded-md text-slate-500 hover:text-rose-600 dark:text-slate-400 dark:hover:text-rose-400 hover:bg-slate-200/70 dark:hover:bg-slate-800 cursor-pointer"
                      >
                        <Trash2 class="w-3.5 h-3.5" />
                      </button>
                    </div>
                  </td>
                </tr>
              {/each}
            </tbody>
          </table>
        {/if}
      </div>
    </div>
  </div>
{/if}
