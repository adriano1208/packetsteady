<script lang="ts">
  import { onMount } from 'svelte';
  import { invoke } from '@tauri-apps/api/core';
  import { AlertCircle } from 'lucide-svelte';

  import Header from './lib/components/Header.svelte';
  import WifiRadioStrip from './lib/components/WifiRadioStrip.svelte';
  import ControlBar from './lib/components/ControlBar.svelte';
  import KpiStrip from './lib/components/KpiStrip.svelte';
  import StabilityRatingCard from './lib/components/StabilityRatingCard.svelte';
  import StabilityChart from './lib/components/StabilityChart.svelte';
  import HistogramChart from './lib/components/HistogramChart.svelte';
  import AnomalyFeed from './lib/components/AnomalyFeed.svelte';
  import RunHistory from './lib/components/RunHistory.svelte';
  import { session } from './lib/state/session.svelte';
  import { theme } from './lib/state/theme.svelte';

  function dismissBootLoader() {
    const el = document.getElementById('ps-boot-loader');
    if (!el || el.classList.contains('ps-boot-hidden')) return;
    el.classList.add('ps-boot-hidden');
    window.setTimeout(() => el.remove(), 220);
  }

  onMount(() => {
    theme.init();
    if (typeof window !== 'undefined' && '__TAURI_INTERNALS__' in window) {
      void invoke('show_main_window').catch(() => {});
    }

    const fallbackTimer = window.setTimeout(dismissBootLoader, 1500);
    void session.init().finally(() => {
      window.clearTimeout(fallbackTimer);
      requestAnimationFrame(dismissBootLoader);
    });

    return () => {
      window.clearTimeout(fallbackTimer);
      theme.destroy();
      session.destroy();
    };
  });
</script>

<div class="min-h-screen flex flex-col">
  <Header />

  <main class="flex-1 max-w-400 w-full mx-auto px-3 sm:px-5 py-3.5 space-y-3.5">
    {#if session.error}
      <div
        class="rounded-xl bg-rose-500/10 border border-rose-500/35 px-4 py-2.5 text-xs text-rose-700 dark:text-rose-200 flex items-center justify-between gap-3"
      >
        <div class="flex items-center gap-2">
          <AlertCircle class="w-4 h-4 text-rose-500 dark:text-rose-400 shrink-0" />
          <span>{session.error}</span>
        </div>
        <button
          type="button"
          onclick={() => (session.error = null)}
          class="text-rose-700 dark:text-rose-300 hover:underline text-xs cursor-pointer"
        >
          Dismiss
        </button>
      </div>
    {/if}

    <!-- Compact Top Bento Row: Controls (left) + Live Mesh Radio Card (right) -->
    <div class="grid grid-cols-1 xl:grid-cols-12 gap-3.5 items-stretch">
      <div class={session.wifi?.connected ? 'xl:col-span-9' : 'xl:col-span-12'}>
        <ControlBar />
      </div>
      {#if session.wifi?.connected}
        <div class="xl:col-span-3">
          <WifiRadioStrip />
        </div>
      {/if}
    </div>

    <!-- Main Cockpit Bento Grid: KPIs + Live Chart + Uniform Diagnostics (left 9) | Live Rating + 5-Run History (right 3) -->
    <div class="grid grid-cols-1 xl:grid-cols-12 gap-3.5 items-stretch">
      <div class="xl:col-span-9 flex flex-col gap-3.5">
        <KpiStrip />
        <StabilityChart />
        <div class="flex-1 grid grid-cols-1 lg:grid-cols-12 gap-3.5 items-stretch">
          <div class="lg:col-span-6 h-full">
            <HistogramChart />
          </div>
          <div class="lg:col-span-6 h-full">
            <AnomalyFeed />
          </div>
        </div>
      </div>

      <div class="xl:col-span-3 flex flex-col gap-3.5">
        <StabilityRatingCard />
        <RunHistory />
      </div>
    </div>
  </main>

  {#if session.showBufferbloatModal}
    {#await import('./lib/components/BufferbloatModal.svelte') then { default: BufferbloatModal }}
      <BufferbloatModal />
    {/await}
  {/if}
  {#if session.showCompareModal}
    {#await import('./lib/components/CompareRunsModal.svelte') then { default: CompareRunsModal }}
      <CompareRunsModal />
    {/await}
  {/if}
  {#if session.showHistoryModal}
    {#await import('./lib/components/HistoryModal.svelte') then { default: HistoryModal }}
      <HistoryModal />
    {/await}
  {/if}
  {#if session.showClearConfirmModal}
    {#await import('./lib/components/ConfirmClearModal.svelte') then { default: ConfirmClearModal }}
      <ConfirmClearModal />
    {/await}
  {/if}
</div>
