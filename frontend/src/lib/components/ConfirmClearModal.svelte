<script lang="ts">
  import { AlertTriangle, Trash2, X, Loader2 } from 'lucide-svelte';
  import { session } from '../state/session.svelte';

  let clearAliases = $state(false);
  let clearing = $state(false);

  async function confirmClear() {
    clearing = true;
    try {
      await session.clearAllRuns(clearAliases);
      clearAliases = false;
    } finally {
      clearing = false;
    }
  }

  function close() {
    if (clearing) return;
    clearAliases = false;
    session.showClearConfirmModal = false;
  }
</script>

{#if session.showClearConfirmModal}
  <div class="fixed inset-0 z-60 bg-black/65 backdrop-blur-sm flex items-center justify-center p-4">
    <div class="ps-card w-full max-w-md rounded-2xl border shadow-2xl overflow-hidden">
      <div class="px-5 py-4 border-b border-slate-200 dark:border-slate-800 flex items-center justify-between gap-3">
        <div class="flex items-center gap-2.5">
          <div class="w-8 h-8 rounded-xl bg-rose-500/15 border border-rose-500/35 flex items-center justify-center text-rose-600 dark:text-rose-400">
            <AlertTriangle class="w-4 h-4" />
          </div>
          <h2 class="text-sm font-semibold text-slate-900 dark:text-white">
            Clear All History?
          </h2>
        </div>
        <button
          type="button"
          onclick={close}
          disabled={clearing}
          class="p-1.5 rounded-lg text-slate-500 hover:text-slate-900 dark:text-slate-400 dark:hover:text-white hover:bg-slate-200/70 dark:hover:bg-slate-800 cursor-pointer disabled:opacity-50"
        >
          <X class="w-4 h-4" />
        </button>
      </div>

      <div class="p-5 space-y-4">
        <p class="text-xs text-slate-600 dark:text-slate-300 leading-relaxed">
          This will permanently delete all
          <strong class="font-mono text-slate-900 dark:text-white">{session.runs.length}</strong>
          saved stability test run{session.runs.length === 1 ? '' : 's'} and their recorded ping samples from SQLite so you can start fresh.
          {#if session.isRunning}
            Your currently running test will also be stopped.
          {/if}
        </p>

        {#if session.aliases.length > 0}
          <label
            class="ps-inset rounded-xl border px-3 py-2.5 flex items-start gap-2.5 cursor-pointer text-xs"
          >
            <input
              type="checkbox"
              bind:checked={clearAliases}
              disabled={clearing}
              class="mt-0.5 accent-rose-500 rounded"
            />
            <div>
              <div class="font-medium text-slate-800 dark:text-slate-200">
                Also reset saved mesh node names ({session.aliases.length})
              </div>
              <div class="text-[11px] text-slate-500 mt-0.5">
                Leave unchecked to keep friendly names like "{session.aliases[0].alias}".
              </div>
            </div>
          </label>
        {/if}

        <div class="flex items-center justify-end gap-2 pt-1">
          <button
            type="button"
            onclick={close}
            disabled={clearing}
            class="h-9 px-3.5 rounded-xl ps-inset border text-xs font-medium text-slate-700 dark:text-slate-200 hover:text-slate-900 dark:hover:text-white transition cursor-pointer disabled:opacity-50"
          >
            Cancel
          </button>
          <button
            type="button"
            onclick={confirmClear}
            disabled={clearing}
            class="h-9 px-4 rounded-xl bg-rose-500 hover:bg-rose-400 text-white font-semibold text-xs inline-flex items-center gap-1.5 shadow-md shadow-rose-500/20 transition cursor-pointer disabled:opacity-60"
          >
            {#if clearing}
              <Loader2 class="w-3.5 h-3.5 animate-spin" />
              Clearing…
            {:else}
              <Trash2 class="w-3.5 h-3.5" />
              Delete All &amp; Start Fresh
            {/if}
          </button>
        </div>
      </div>
    </div>
  </div>
{/if}
