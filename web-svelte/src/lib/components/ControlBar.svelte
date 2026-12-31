<script lang="ts">
  import { Play, Square, SlidersHorizontal, Timer, Globe, Router, Network } from 'lucide-svelte';
  import { session } from '../state/session.svelte';
  import type { ProbeProtocol } from '../types';
  import { formatDurationMs } from '../utils/format';

  let targetHost = $state('1.1.1.1');
  let protocol = $state<ProbeProtocol>('icmp');
  let tcpPort = $state(443);
  let enableGatewayDual = $state(true);
  let gatewayHost = $state('');
  let meshNodeHost = $state(
    typeof window !== 'undefined' ? (window.localStorage.getItem('packetsteady-mesh-node') ?? '') : '',
  );
  let durationPreset = $state<number | 'custom' | null>(60);
  let customDurationSecs = $state(120);
  let intervalMs = $state(1000);
  let timeoutMs = $state(1500);
  let packetSizeBytes = $state(32);
  let showAdvanced = $state(false);

  $effect(() => {
    const gw = session.health?.defaultGateway;
    if (gw && !gatewayHost) {
      gatewayHost = gw;
    }
  });

  $effect(() => {
    if (typeof window !== 'undefined') {
      const trimmed = meshNodeHost.trim();
      if (trimmed) {
        window.localStorage.setItem('packetsteady-mesh-node', trimmed);
      } else {
        window.localStorage.removeItem('packetsteady-mesh-node');
      }
    }
  });

  const durationOptions: { label: string; value: number | null }[] = [
    { label: '30s', value: 30 },
    { label: '1m', value: 60 },
    { label: '5m', value: 300 },
    { label: '15m', value: 900 },
    { label: '1h', value: 3600 },
    { label: 'Continuous', value: null },
  ];

  const intervalOptions = [250, 500, 1000, 2000];

  const protocolOptions: { label: string; value: ProbeProtocol; hint: string }[] = [
    { label: 'ICMP', value: 'icmp', hint: 'Standard ping' },
    { label: 'TCP', value: 'tcp', hint: 'Handshake :443' },
    { label: 'DNS', value: 'dns', hint: 'UDP query :53' },
  ];

  const targetPresets = $derived.by(() => {
    const list: { label: string; host: string; isRouter?: boolean }[] = [];
    if (session.health?.defaultGateway) {
      list.push({
        label: `Router (${session.health.defaultGateway})`,
        host: session.health.defaultGateway,
        isRouter: true,
      });
    }
    list.push(
      { label: '1.1.1.1', host: '1.1.1.1' },
      { label: '8.8.8.8', host: '8.8.8.8' },
      { label: '9.9.9.9', host: '9.9.9.9' },
    );
    return list;
  });

  function resolveDuration(): number | null {
    if (durationPreset === 'custom') {
      return Math.max(5, Math.min(86400 * 7, Number(customDurationSecs) || 60));
    }
    return durationPreset;
  }

  async function handleStart(e: SubmitEvent) {
    e.preventDefault();
    if (session.isRunning) {
      await session.stopTest();
      return;
    }
    const cleanTarget = targetHost.trim();
    const cleanGateway =
      enableGatewayDual && gatewayHost.trim() && gatewayHost.trim() !== cleanTarget
        ? gatewayHost.trim()
        : null;
    const cleanMeshNode =
      enableGatewayDual &&
      meshNodeHost.trim() &&
      meshNodeHost.trim() !== cleanTarget &&
      meshNodeHost.trim() !== cleanGateway
        ? meshNodeHost.trim()
        : null;

    await session.startTest({
      targetHost: cleanTarget,
      durationSecs: resolveDuration(),
      intervalMs,
      timeoutMs,
      packetSizeBytes,
      protocol,
      tcpPort: protocol === 'tcp' ? tcpPort : null,
      gatewayHost: cleanGateway,
      meshNodeHost: cleanMeshNode,
    });
  }
</script>

<section
  class="ps-card h-full rounded-2xl border px-4 py-3 shadow-sm dark:shadow-xl dark:shadow-black/20 flex flex-col justify-center"
>
  <form onsubmit={handleStart} class="space-y-2.5">
    <div class="grid grid-cols-1 lg:grid-cols-12 gap-2.5 items-end">
      <!-- Target Host -->
      <div class="lg:col-span-4 space-y-1">
        <label for="target-host" class="text-[11px] font-medium text-slate-500 dark:text-slate-400 flex items-center gap-1.5">
          <Globe class="w-3 h-3 text-cyan-600 dark:text-cyan-400" />
          Target Host / IP
        </label>
        <input
          id="target-host"
          type="text"
          bind:value={targetHost}
          disabled={session.isRunning}
          placeholder="1.1.1.1 or router IP or domain"
          class="ps-inset w-full h-9 px-3 rounded-xl border text-xs font-mono text-slate-900 dark:text-white placeholder:text-slate-400 dark:placeholder:text-slate-500 focus:outline-none focus:border-cyan-500/70 focus:ring-2 focus:ring-cyan-500/20 disabled:opacity-55 transition"
          required
        />
      </div>

      <!-- Duration Selector -->
      <div class="lg:col-span-5 space-y-1">
        <span class="text-[11px] font-medium text-slate-500 dark:text-slate-400 flex items-center gap-1.5">
          <Timer class="w-3 h-3 text-amber-600 dark:text-amber-400" />
          Run Time
        </span>
        <div class="flex flex-wrap items-center gap-1">
          {#each durationOptions as opt}
            <button
              type="button"
              disabled={session.isRunning}
              onclick={() => (durationPreset = opt.value)}
              title={opt.value === null ? 'Run continuously until stopped' : `${opt.label} run`}
              class="h-9 px-2.5 rounded-xl text-xs font-medium border transition cursor-pointer disabled:opacity-50 disabled:cursor-not-allowed {durationPreset === opt.value
                ? 'bg-cyan-500/15 border-cyan-500/60 text-cyan-800 dark:text-cyan-200'
                : 'ps-inset text-slate-600 dark:text-slate-300 hover:border-slate-300 dark:hover:border-slate-700 hover:text-slate-900 dark:hover:text-white'}"
            >
              {opt.label}
            </button>
          {/each}
          <button
            type="button"
            disabled={session.isRunning}
            onclick={() => (durationPreset = 'custom')}
            class="h-9 px-2.5 rounded-xl text-xs font-medium border transition cursor-pointer disabled:opacity-50 disabled:cursor-not-allowed {durationPreset === 'custom'
              ? 'bg-cyan-500/15 border-cyan-500/60 text-cyan-800 dark:text-cyan-200'
              : 'ps-inset text-slate-600 dark:text-slate-300 hover:border-slate-300 dark:hover:border-slate-700 hover:text-slate-900 dark:hover:text-white'}"
          >
            Custom
          </button>
          {#if durationPreset === 'custom'}
            <div class="flex items-center gap-1">
              <input
                type="number"
                min="5"
                max="604800"
                bind:value={customDurationSecs}
                disabled={session.isRunning}
                aria-label="Custom duration in seconds"
                class="ps-inset w-16 h-9 px-2 rounded-xl border border-cyan-500/50 text-xs font-mono text-slate-900 dark:text-white focus:outline-none"
              />
              <span class="text-[11px] text-slate-500 dark:text-slate-400">s</span>
            </div>
          {/if}
        </div>
      </div>

      <!-- Actions -->
      <div class="lg:col-span-3 flex items-center gap-2 justify-end">
        <button
          type="button"
          onclick={() => (showAdvanced = !showAdvanced)}
          class="h-9 px-2.5 rounded-xl border text-xs font-medium inline-flex items-center gap-1 transition cursor-pointer {showAdvanced
            ? 'bg-slate-200 dark:bg-slate-800 border-slate-300 dark:border-slate-600 text-slate-900 dark:text-white'
            : 'ps-inset text-slate-600 dark:text-slate-300 hover:text-slate-900 dark:hover:text-white'}"
          title="Probe cadence, timeout & packet size"
        >
          <SlidersHorizontal class="w-3.5 h-3.5" />
          <span class="hidden sm:inline">Tune</span>
        </button>

        {#if session.isRunning}
          <button
            type="submit"
            disabled={session.isStopping}
            class="flex-1 lg:flex-none h-9 px-4 rounded-xl bg-rose-500 hover:bg-rose-400 text-white dark:text-slate-950 font-semibold text-xs inline-flex items-center justify-center gap-1.5 shadow-md shadow-rose-500/20 transition cursor-pointer disabled:opacity-60"
          >
            <Square class="w-3.5 h-3.5 fill-current" />
            {session.isStopping ? 'Stopping…' : 'Stop Test'}
          </button>
        {:else}
          <button
            type="submit"
            disabled={session.isStarting || !session.backendOnline}
            class="flex-1 lg:flex-none h-9 px-4 rounded-xl bg-linear-to-r from-cyan-500 to-sky-500 dark:from-cyan-400 dark:to-sky-400 hover:from-cyan-400 hover:to-sky-400 dark:hover:from-cyan-300 dark:hover:to-sky-300 text-white dark:text-slate-950 font-semibold text-xs inline-flex items-center justify-center gap-1.5 shadow-md shadow-cyan-500/20 transition cursor-pointer disabled:opacity-50 disabled:cursor-not-allowed"
          >
            <Play class="w-3.5 h-3.5 fill-current" />
            {session.isStarting ? 'Starting…' : 'Run Test'}
          </button>
        {/if}
      </div>
    </div>

    <!-- Second Row: Quick Targets + Protocol + Mesh Dual-Target Isolation -->
    <div class="flex flex-wrap items-center justify-between gap-2 pt-2 border-t border-slate-200/80 dark:border-slate-800/60">
      <div class="flex flex-wrap items-center gap-1">
        {#each targetPresets as preset}
          <button
            type="button"
            disabled={session.isRunning}
            onclick={() => (targetHost = preset.host)}
            class="inline-flex items-center gap-1 px-2 py-0.5 rounded-md text-[11px] font-mono border transition cursor-pointer disabled:opacity-50 disabled:cursor-not-allowed {targetHost === preset.host
              ? 'bg-cyan-500/15 border-cyan-500/50 text-cyan-800 dark:text-cyan-200'
              : 'ps-inset text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-slate-200'}"
          >
            {#if preset.isRouter}
              <Router class="w-3 h-3 text-amber-600 dark:text-amber-400" />
            {/if}
            {preset.label}
          </button>
        {/each}
      </div>

      <div class="flex flex-wrap items-center gap-2.5">
        <div class="flex items-center gap-1">
          {#each protocolOptions as opt}
            <button
              type="button"
              disabled={session.isRunning}
              onclick={() => (protocol = opt.value)}
              title={opt.hint}
              class="px-2 py-0.5 rounded-md text-[11px] font-mono border transition cursor-pointer disabled:opacity-50 {protocol === opt.value
                ? 'bg-sky-500/15 border-sky-500/60 text-sky-800 dark:text-sky-200'
                : 'ps-inset text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-white'}"
            >
              {opt.label}
            </button>
          {/each}
          {#if protocol === 'tcp'}
            <input
              type="number"
              min="1"
              max="65535"
              bind:value={tcpPort}
              disabled={session.isRunning}
              aria-label="TCP port"
              class="ps-inset w-14 h-6 px-1.5 rounded-md border border-sky-500/50 text-[11px] font-mono text-slate-900 dark:text-white focus:outline-none"
            />
          {/if}
        </div>

        <div class="flex flex-wrap items-center gap-1.5">
          <label
            class="inline-flex items-center gap-1.5 px-2 py-0.5 rounded-md text-[11px] border cursor-pointer transition {enableGatewayDual
              ? 'bg-emerald-500/15 border-emerald-500/40 text-emerald-800 dark:text-emerald-200'
              : 'ps-inset text-slate-600 dark:text-slate-400'}"
            title="Simultaneously ping your main router (and optional satellite mesh node) to pinpoint Client Wi-Fi vs. Mesh Backhaul vs. ISP spikes"
          >
            <input
              type="checkbox"
              bind:checked={enableGatewayDual}
              disabled={session.isRunning}
              class="accent-emerald-500 rounded"
            />
            <Network class="w-3 h-3 text-emerald-600 dark:text-emerald-400" />
            <span>Multi-Hop</span>
          </label>

          {#if enableGatewayDual}
            <input
              type="text"
              bind:value={gatewayHost}
              disabled={session.isRunning}
              placeholder="Router IP"
              title="Main router / gateway IP"
              aria-label="Main router IP"
              class="ps-inset w-28 h-6 px-2 rounded-md border border-emerald-500/40 text-[11px] font-mono text-emerald-800 dark:text-emerald-100 placeholder:text-slate-400 focus:outline-none disabled:opacity-50"
            />
            <input
              type="text"
              bind:value={meshNodeHost}
              disabled={session.isRunning}
              placeholder="Mesh Node IP (opt)"
              title="Optional satellite mesh node LAN IP (enables 3-hop Client Wi-Fi vs. Mesh Backhaul isolation)"
              aria-label="Optional satellite mesh node IP"
              class="ps-inset w-32 h-6 px-2 rounded-md border border-fuchsia-500/40 text-[11px] font-mono text-fuchsia-800 dark:text-fuchsia-200 placeholder:text-slate-400 focus:outline-none disabled:opacity-50"
            />
          {/if}
        </div>
      </div>
    </div>

    {#if showAdvanced}
      <div class="grid grid-cols-1 sm:grid-cols-3 gap-2.5 pt-2.5 border-t border-slate-200 dark:border-slate-800/80">
        <div class="space-y-1">
          <span class="text-[11px] text-slate-500 dark:text-slate-400">Ping Interval</span>
          <div class="flex gap-1">
            {#each intervalOptions as ms}
              <button
                type="button"
                disabled={session.isRunning}
                onclick={() => (intervalMs = ms)}
                class="flex-1 py-1 rounded-md text-[11px] font-mono border transition cursor-pointer disabled:opacity-50 {intervalMs === ms
                  ? 'bg-cyan-500/15 border-cyan-500/60 text-cyan-800 dark:text-cyan-200'
                  : 'ps-inset text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-white'}"
              >
                {ms >= 1000 ? `${ms / 1000}s` : `${ms}ms`}
              </button>
            {/each}
          </div>
        </div>

        <div class="space-y-1">
          <label for="timeout-ms" class="text-[11px] text-slate-500 dark:text-slate-400">Timeout (ms)</label>
          <input
            id="timeout-ms"
            type="number"
            min="100"
            max="30000"
            step="100"
            bind:value={timeoutMs}
            disabled={session.isRunning}
            class="ps-inset w-full h-8 px-2.5 rounded-md border text-xs font-mono text-slate-900 dark:text-white focus:outline-none focus:border-cyan-500/60 disabled:opacity-50"
          />
        </div>

        <div class="space-y-1">
          <label for="packet-size" class="text-[11px] text-slate-500 dark:text-slate-400">ICMP Payload (bytes)</label>
          <input
            id="packet-size"
            type="number"
            min="8"
            max="1472"
            step="8"
            bind:value={packetSizeBytes}
            disabled={session.isRunning || protocol !== 'icmp'}
            class="ps-inset w-full h-8 px-2.5 rounded-md border text-xs font-mono text-slate-900 dark:text-white focus:outline-none focus:border-cyan-500/60 disabled:opacity-50"
          />
        </div>
      </div>
    {/if}

    {#if session.isRunning && session.selectedRun}
      <div class="pt-1 space-y-1">
        <div class="flex flex-wrap items-center justify-between gap-2 text-[11px] font-mono text-slate-600 dark:text-slate-300 tabular-nums">
          <span class="flex items-center gap-1.5">
            <span class="w-1.5 h-1.5 rounded-full bg-cyan-500 dark:bg-cyan-400 animate-pulse"></span>
            <span class="uppercase px-1 py-0.5 rounded bg-slate-200 dark:bg-slate-800 text-[10px] text-sky-700 dark:text-sky-300">
              {session.selectedRun.config.protocol}
            </span>
            <strong class="text-slate-900 dark:text-white">{session.selectedRun.config.targetHost}</strong>
            {#if session.selectedRun.config.meshNodeHost}
              <span class="text-fuchsia-700 dark:text-fuchsia-300">+ Node ({session.selectedRun.config.meshNodeHost})</span>
            {/if}
            {#if session.selectedRun.config.gatewayHost}
              <span class="text-emerald-700 dark:text-emerald-300">+ Router ({session.selectedRun.config.gatewayHost})</span>
            {/if}
          </span>
          <span>
            {formatDurationMs(session.elapsedMs)}
            {#if session.remainingMs !== null}
              <span class="text-slate-400">/</span> -{formatDurationMs(session.remainingMs)}
            {:else}
              <span class="text-slate-400">·</span> Continuous
            {/if}
          </span>
        </div>
        <div class="w-full h-1 rounded-full bg-slate-200 dark:bg-slate-800 overflow-hidden">
          {#if session.progressPct !== null}
            <div
              class="h-full bg-linear-to-r from-cyan-500 via-sky-500 to-amber-500 transition-all duration-300"
              style="width: {session.progressPct}%"
            ></div>
          {:else}
            <div class="h-full w-1/3 bg-linear-to-r from-transparent via-cyan-500 to-transparent animate-pulse"></div>
          {/if}
        </div>
      </div>
    {/if}
  </form>
</section>
