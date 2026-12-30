import type { StabilityGrade } from '../types';

export function formatMs(value: number | null | undefined, digits = 1): string {
  if (value === null || value === undefined || Number.isNaN(value)) return '—';
  if (value < 1) return value.toFixed(2);
  return value.toFixed(digits);
}

export function formatPct(value: number | null | undefined): string {
  if (value === null || value === undefined || Number.isNaN(value)) return '—';
  return `${value.toFixed(value === 0 ? 0 : 2)}%`;
}

export function formatDurationMs(ms: number | null | undefined): string {
  if (ms === null || ms === undefined || ms < 0) return '—';
  const totalSec = Math.round(ms / 1000);
  const hrs = Math.floor(totalSec / 3600);
  const mins = Math.floor((totalSec % 3600) / 60);
  const secs = totalSec % 60;
  if (hrs > 0) {
    return `${hrs}:${String(mins).padStart(2, '0')}:${String(secs).padStart(2, '0')}`;
  }
  return `${String(mins).padStart(2, '0')}:${String(secs).padStart(2, '0')}`;
}

export function formatClock(timestampMs: number): string {
  return new Intl.DateTimeFormat(undefined, {
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
    hour12: false,
  }).format(new Date(timestampMs));
}

export function formatShortDate(timestampMs: number): string {
  return new Intl.DateTimeFormat(undefined, {
    month: 'short',
    day: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
    hour12: false,
  }).format(new Date(timestampMs));
}

export function gradeMeta(grade: StabilityGrade): {
  label: string;
  badgeClass: string;
  dotClass: string;
} {
  switch (grade) {
    case 'steady':
      return {
        label: 'Steady',
        badgeClass:
          'bg-emerald-500/15 text-emerald-700 dark:text-emerald-300 border-emerald-500/30',
        dotClass: 'bg-emerald-500 dark:bg-emerald-400',
      };
    case 'minor-jitter':
      return {
        label: 'Minor Jitter',
        badgeClass: 'bg-amber-500/15 text-amber-700 dark:text-amber-300 border-amber-500/30',
        dotClass: 'bg-amber-500 dark:bg-amber-400',
      };
    case 'unstable':
      return {
        label: 'Unstable',
        badgeClass: 'bg-orange-500/15 text-orange-700 dark:text-orange-300 border-orange-500/30',
        dotClass: 'bg-orange-500 dark:bg-orange-400',
      };
    case 'degraded':
      return {
        label: 'Degraded',
        badgeClass: 'bg-rose-500/15 text-rose-700 dark:text-rose-300 border-rose-500/30',
        dotClass: 'bg-rose-500 dark:bg-rose-400',
      };
    default:
      return {
        label: 'Waiting',
        badgeClass:
          'bg-slate-500/15 text-slate-600 dark:text-slate-300 border-slate-400/35 dark:border-slate-600/40',
        dotClass: 'bg-slate-400',
      };
  }
}
