export type ThemeMode = 'system' | 'light' | 'dark';

const STORAGE_KEY = 'packetsteady-theme';

class ThemeController {
  mode = $state<ThemeMode>('system');
  systemPrefersDark = $state<boolean>(true);

  resolved = $derived<'light' | 'dark'>(
    this.mode === 'system' ? (this.systemPrefersDark ? 'dark' : 'light') : this.mode,
  );

  isDark = $derived(this.resolved === 'dark');

  private mediaQuery: MediaQueryList | null = null;
  private listener: ((e: MediaQueryListEvent) => void) | null = null;

  init() {
    if (typeof window === 'undefined') return;

    const saved = window.localStorage.getItem(STORAGE_KEY);
    if (saved === 'system' || saved === 'light' || saved === 'dark') {
      this.mode = saved;
    }

    this.mediaQuery = window.matchMedia('(prefers-color-scheme: dark)');
    this.systemPrefersDark = this.mediaQuery.matches;

    this.listener = (e: MediaQueryListEvent) => {
      this.systemPrefersDark = e.matches;
      this.applyDom();
    };
    this.mediaQuery.addEventListener('change', this.listener);
    this.applyDom();
  }

  setMode(next: ThemeMode) {
    this.mode = next;
    if (typeof window !== 'undefined') {
      window.localStorage.setItem(STORAGE_KEY, next);
    }
    this.applyDom();
  }

  cycle() {
    const order: ThemeMode[] = ['system', 'light', 'dark'];
    const idx = order.indexOf(this.mode);
    this.setMode(order[(idx + 1) % order.length]);
  }

  applyDom() {
    if (typeof document === 'undefined') return;
    const dark = this.isDark;
    document.documentElement.classList.toggle('dark', dark);
    document.documentElement.dataset.theme = dark ? 'dark' : 'light';
  }

  destroy() {
    if (this.mediaQuery && this.listener) {
      this.mediaQuery.removeEventListener('change', this.listener);
      this.listener = null;
    }
  }
}

export const theme = new ThemeController();
