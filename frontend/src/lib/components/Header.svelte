<script lang="ts">
  import {
    Download,
    Radio,
    WifiOff,
    Gauge,
    GitCompareArrows,
    Monitor,
    Sun,
    Moon,
  } from 'lucide-svelte';
  import { session } from '../state/session.svelte';
  import { theme, type ThemeMode } from '../state/theme.svelte';

  const csvUrl = $derived(session.exportUrl('csv'));
  const jsonUrl = $derived(session.exportUrl('json'));

  const themeOptions: { mode: ThemeMode; label: string }[] = [
    { mode: 'system', label: 'System' },
    { mode: 'light', label: 'Light' },
    { mode: 'dark', label: 'Dark' },
  ];
</script>

<header class="ps-header border-b backdrop-blur-md sticky top-0 z-20">
  <div class="max-w-400 mx-auto px-3 sm:px-5 h-14 flex items-center justify-between gap-4">
    <!-- Brand -->
    <div class="flex items-center gap-3">
      <div
        class="w-9 h-9 rounded-xl bg-linear-to-br from-cyan-500/20 via-slate-100 dark:via-slate-900 to-amber-500/20 border border-cyan-500/35 flex items-center justify-center shadow-sm"
      >
        <svg viewBox="0 0 32 32" class="w-5 h-5" fill="none" aria-hidden="true">
          <rect x="3" y="5" width="4" height="4" rx="1" fill="#0ea5e9" />
          <rect x="3" y="12" width="4" height="4" rx="1" fill="#f59e0b" />
          <rect x="3" y="19" width="4" height="4" rx="1" fill="#0ea5e9" />
          <path
            d="M7 7h6c2 0 3 2 5 2h4M7 14h15M7 21h5c2 0 3-3 5-3h5"
            stroke="#0ea5e9"
            stroke-width="1.6"
            stroke-linecap="round"
            opacity="0.85"
          />
          <rect x="19" y="23" width="2.5" height="5" rx="0.8" fill="#0ea5e9" />
          <rect x="23" y="19" width="2.5" height="9" rx="0.8" fill="#f59e0b" />
          <rect x="27" y="15" width="2.5" height="13" rx="0.8" fill="#06b6d4" />
        </svg>
      </div>
      <div>
        <h1 class="text-base font-bold tracking-tight text-slate-900 dark:text-white">
          PacketSteady
        </h1>
        <p class="text-[11px] text-slate-500 dark:text-slate-400 hidden md:block">
          Deep network stability, mesh roaming &amp; latency auditing
        </p>
      </div>
    </div>

    <!-- Right tools + theme + status -->
    <div class="flex items-center gap-2">
      <!-- Bufferbloat quick diagnostic -->
      <button
        type="button"
        disabled={!session.backendOnline}
        onclick={() => (session.showBufferbloatModal = true)}
        class="inline-flex items-center gap-1.5 px-2.5 py-1.5 text-xs font-medium rounded-lg bg-slate-100 hover:bg-slate-200/80 dark:bg-slate-800/80 dark:hover:bg-slate-700/80 text-slate-700 dark:text-slate-200 border border-slate-200 dark:border-slate-700/80 transition cursor-pointer disabled:opacity-40"
        title="Run a ~11s Idle vs. Loaded Bufferbloat test"
      >
        <Gauge class="w-3.5 h-3.5 text-amber-600 dark:text-amber-400" />
        <span class="hidden sm:inline">Bufferbloat</span>
      </button>

      <!-- Compare 2 runs -->
      <button
        type="button"
        disabled={session.runs.length < 2}
        onclick={() => (session.showCompareModal = true)}
        class="inline-flex items-center gap-1.5 px-2.5 py-1.5 text-xs font-medium rounded-lg bg-slate-100 hover:bg-slate-200/80 dark:bg-slate-800/80 dark:hover:bg-slate-700/80 text-slate-700 dark:text-slate-200 border border-slate-200 dark:border-slate-700/80 transition cursor-pointer disabled:opacity-40 disabled:cursor-not-allowed"
        title={session.runs.length < 2 ? 'Save at least 2 runs to compare A/B' : 'Compare 2 saved runs side-by-side'}
      >
        <GitCompareArrows class="w-3.5 h-3.5 text-violet-600 dark:text-violet-400" />
        <span class="hidden sm:inline">Compare</span>
      </button>

      {#if session.selectedRun && session.samples.length > 0}
        <div class="hidden xl:flex items-center gap-1.5">
          {#if csvUrl}
            <a
              href={csvUrl}
              download
              class="inline-flex items-center gap-1 px-2.5 py-1.5 text-xs font-medium rounded-lg bg-slate-100 hover:bg-slate-200/80 dark:bg-slate-800/80 dark:hover:bg-slate-700/80 text-slate-700 dark:text-slate-200 border border-slate-200 dark:border-slate-700/80 transition"
            >
              <Download class="w-3.5 h-3.5 text-cyan-600 dark:text-cyan-400" />
              CSV
            </a>
          {/if}
          {#if jsonUrl}
            <a
              href={jsonUrl}
              download
              class="inline-flex items-center gap-1 px-2.5 py-1.5 text-xs font-medium rounded-lg bg-slate-100 hover:bg-slate-200/80 dark:bg-slate-800/80 dark:hover:bg-slate-700/80 text-slate-700 dark:text-slate-200 border border-slate-200 dark:border-slate-700/80 transition"
            >
              <Download class="w-3.5 h-3.5 text-amber-600 dark:text-amber-400" />
              JSON
            </a>
          {/if}
        </div>
      {/if}

      <!-- 3-Way Theme Toggle (System / Light / Dark) -->
      <div
        class="inline-flex items-center p-0.5 rounded-lg bg-slate-100 dark:bg-slate-900/90 border border-slate-200 dark:border-slate-800"
        role="group"
        aria-label="Theme preference"
      >
        {#each themeOptions as opt}
          <button
            type="button"
            onclick={() => theme.setMode(opt.mode)}
            title={`Theme: ${opt.label}${opt.mode === 'system' ? ` (${theme.resolved})` : ''}`}
            class="inline-flex items-center gap-1 px-2 py-1 rounded-md text-[11px] font-medium transition cursor-pointer {theme.mode === opt.mode
              ? 'bg-white dark:bg-slate-800 text-slate-900 dark:text-white shadow-xs'
              : 'text-slate-500 hover:text-slate-800 dark:text-slate-400 dark:hover:text-slate-200'}"
          >
            {#if opt.mode === 'system'}
              <Monitor class="w-3.5 h-3.5" />
            {:else if opt.mode === 'light'}
              <Sun class="w-3.5 h-3.5" />
            {:else}
              <Moon class="w-3.5 h-3.5" />
            {/if}
            <span class="hidden lg:inline">{opt.label}</span>
          </button>
        {/each}
      </div>

      {#if session.backendOnline && session.health}
        <div
          class="inline-flex items-center gap-1.5 px-2.5 py-1.5 rounded-lg bg-slate-100 dark:bg-slate-900/90 border border-slate-200 dark:border-slate-800 text-xs text-slate-700 dark:text-slate-300"
          title="Rust packetsteady-core engine active"
        >
          <span class="relative flex h-2 w-2">
            <span
              class="animate-ping absolute inline-flex h-full w-full rounded-full bg-emerald-400 opacity-60"
            ></span>
            <span class="relative inline-flex rounded-full h-2 w-2 bg-emerald-500 dark:bg-emerald-400"></span>
          </span>
          <Radio class="w-3.5 h-3.5 text-cyan-600 dark:text-cyan-400" />
          <span class="font-mono text-[11px] hidden md:inline">
            {session.health.probeMode === 'native-icmp' ? 'Native ICMP' : 'System Ping'}
          </span>
        </div>
      {:else}
        <div
          class="inline-flex items-center gap-1.5 px-2.5 py-1.5 rounded-lg bg-rose-500/15 border border-rose-500/30 text-xs text-rose-700 dark:text-rose-300"
        >
          <WifiOff class="w-3.5 h-3.5" />
          <span>Offline</span>
        </div>
      {/if}
    </div>
  </div>
</header>
