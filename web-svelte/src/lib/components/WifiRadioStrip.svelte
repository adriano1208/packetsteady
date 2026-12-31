<script lang="ts">
  import { Wifi, Pencil, Check, X, Signal, RadioTower, AlertTriangle } from 'lucide-svelte';
  import { session } from '../state/session.svelte';

  let editingAlias = $state(false);
  let aliasDraft = $state('');
  let savingAlias = $state(false);

  const wifi = $derived(session.wifi);
  const currentAlias = $derived(
    wifi?.bssid ? (session.aliasMap[wifi.bssid.toUpperCase()] ?? wifi.nodeAlias) : null,
  );

  const signalMeta = $derived.by(() => {
    const dbm = wifi?.signalDbm;
    if (dbm === null || dbm === undefined) {
      return {
        label: '—',
        cls: 'text-slate-500 dark:text-slate-400',
        barCls: 'bg-slate-400 dark:bg-slate-600',
        pct: 0,
        warn: false,
      };
    }
    const pct = Math.max(8, Math.min(100, Math.round(((dbm + 90) / 60) * 100)));
    if (dbm >= -55)
      return {
        label: 'Excellent',
        cls: 'text-emerald-600 dark:text-emerald-300',
        barCls: 'bg-emerald-500 dark:bg-emerald-400',
        pct,
        warn: false,
      };
    if (dbm >= -67)
      return {
        label: 'Good',
        cls: 'text-cyan-600 dark:text-cyan-300',
        barCls: 'bg-cyan-500 dark:bg-cyan-400',
        pct,
        warn: false,
      };
    if (dbm >= -74)
      return {
        label: 'Fair',
        cls: 'text-amber-600 dark:text-amber-300',
        barCls: 'bg-amber-500 dark:bg-amber-400',
        pct,
        warn: false,
      };
    return {
      label: 'Weak / Sticky',
      cls: 'text-rose-600 dark:text-rose-300',
      barCls: 'bg-rose-500 dark:bg-rose-400',
      pct,
      warn: true,
    };
  });

  function beginEdit() {
    if (!wifi?.bssid) return;
    aliasDraft = currentAlias ?? '';
    editingAlias = true;
  }

  async function saveAlias(e: SubmitEvent) {
    e.preventDefault();
    if (!wifi?.bssid) return;
    savingAlias = true;
    try {
      const trimmed = aliasDraft.trim();
      if (trimmed) {
        await session.saveAlias(wifi.bssid, trimmed);
      } else {
        await session.removeAlias(wifi.bssid);
      }
      editingAlias = false;
    } finally {
      savingAlias = false;
    }
  }
</script>

{#if wifi && wifi.connected}
  <section
    class="ps-card h-full rounded-2xl border px-3.5 py-3 flex flex-col justify-center gap-2.5 text-xs shadow-sm dark:shadow-xl dark:shadow-black/20"
  >
    <!-- Header: SSID + Band + Roam pill -->
    <div class="flex items-center justify-between gap-2">
      <div class="flex items-center gap-1.5 min-w-0">
        <Wifi class="w-3.5 h-3.5 text-cyan-600 dark:text-cyan-400 shrink-0" />
        <span class="font-mono font-semibold text-slate-900 dark:text-white truncate">
          {wifi.ssid ?? wifi.interface}
        </span>
        {#if wifi.band}
          <span
            class="px-1.5 py-0.5 rounded bg-cyan-500/15 border border-cyan-500/30 text-[10px] font-mono text-cyan-700 dark:text-cyan-200 shrink-0"
          >
            {wifi.band}{wifi.channel ? ` · Ch ${wifi.channel}` : ''}
          </span>
        {/if}
      </div>

      {#if session.analysis && session.analysis.roamCount > 0}
        <span
          class="px-1.5 py-0.5 rounded bg-violet-500/15 border border-violet-500/35 text-[10px] font-mono text-violet-700 dark:text-violet-200 shrink-0"
        >
          {session.analysis.roamCount} roam{session.analysis.roamCount === 1 ? '' : 's'}
        </span>
      {:else}
        <span class="text-[10px] font-mono text-slate-500 shrink-0">{wifi.interface}</span>
      {/if}
    </div>

    <!-- Inset Mesh Node Box -->
    <div class="ps-inset rounded-xl border px-2.5 py-2 flex items-center justify-between gap-2">
      {#if editingAlias}
        <form onsubmit={saveAlias} class="flex items-center gap-1 w-full">
          <input
            type="text"
            bind:value={aliasDraft}
            placeholder="e.g. Guest bedroom"
            class="flex-1 min-w-0 h-7 px-2 rounded-md bg-white dark:bg-slate-950 border border-cyan-500/50 text-xs text-slate-900 dark:text-white focus:outline-none"
          />
          <button
            type="submit"
            disabled={savingAlias}
            class="p-1 rounded bg-cyan-500/20 text-cyan-700 dark:text-cyan-300 hover:bg-cyan-500/30 cursor-pointer"
            title="Save node name"
          >
            <Check class="w-3.5 h-3.5" />
          </button>
          <button
            type="button"
            onclick={() => (editingAlias = false)}
            class="p-1 rounded bg-slate-200 dark:bg-slate-800 text-slate-600 dark:text-slate-400 hover:text-slate-900 dark:hover:text-white cursor-pointer"
            title="Cancel"
          >
            <X class="w-3.5 h-3.5" />
          </button>
        </form>
      {:else}
        <div class="flex items-center gap-2 min-w-0">
          <RadioTower class="w-3.5 h-3.5 text-violet-600 dark:text-violet-400 shrink-0" />
          <div class="min-w-0">
            <div class="text-slate-900 dark:text-white font-medium truncate leading-tight">
              {currentAlias ?? 'Unnamed Mesh Node'}
            </div>
            {#if wifi.bssid}
              <div class="font-mono text-[10px] text-slate-500 truncate">{wifi.bssid}</div>
            {/if}
          </div>
        </div>
        {#if wifi.bssid}
          <button
            type="button"
            onclick={beginEdit}
            class="inline-flex items-center gap-1 px-2 py-1 rounded-md bg-slate-200/80 hover:bg-slate-200 dark:bg-slate-800/80 dark:hover:bg-slate-700 text-[10px] text-slate-700 dark:text-slate-300 border border-slate-300/70 dark:border-slate-700/70 transition cursor-pointer shrink-0"
            title="Rename this mesh access point BSSID"
          >
            <Pencil class="w-2.5 h-2.5" />
            {currentAlias ? 'Rename' : 'Name'}
          </button>
        {/if}
      {/if}
    </div>

    <!-- Compact Signal + Link Footer -->
    <div class="space-y-1">
      <div class="flex items-center justify-between gap-2 text-[11px] font-mono tabular-nums">
        <span class="inline-flex items-center gap-1">
          <Signal class="w-3 h-3 {signalMeta.cls}" />
          <strong class={signalMeta.cls}>
            {wifi.signalDbm !== null ? `${wifi.signalDbm} dBm` : '—'}
          </strong>
          <span class="text-slate-500">({signalMeta.label})</span>
          {#if signalMeta.warn}
            <AlertTriangle class="w-3 h-3 text-rose-500 dark:text-rose-400" />
          {/if}
        </span>

        <span class="text-slate-500 dark:text-slate-400">
          <strong class="text-slate-800 dark:text-slate-200">
            {wifi.rxBitrateMbps?.toFixed(0) ?? '—'}/{wifi.txBitrateMbps?.toFixed(0) ?? '—'}
          </strong>
          Mbps
        </span>
      </div>

      <div class="h-1 w-full rounded-full bg-slate-200 dark:bg-[#070d19] overflow-hidden">
        <div
          class="h-full rounded-full transition-all duration-500 {signalMeta.barCls}"
          style="width: {signalMeta.pct}%"
        ></div>
      </div>
    </div>
  </section>
{/if}
