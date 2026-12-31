import type * as EChartsCore from 'echarts/core';

export type EChartsModule = typeof EChartsCore;
export type EChartsInstance = EChartsCore.ECharts;

let echartsPromise: Promise<EChartsModule> | null = null;

/**
 * Lazily loads the tree-shaken ECharts bundle in a dedicated async chunk
 * so the initial UI shell renders before ECharts is parsed.
 */
export function loadECharts(): Promise<EChartsModule> {
  if (!echartsPromise) {
    echartsPromise = import('./echarts-bundle').then((m) => m.default);
  }
  return echartsPromise;
}
