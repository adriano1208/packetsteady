<script lang="ts">
  import { onMount } from 'svelte';
  import { Layers, AlertTriangle, Router, Signal, RadioTower, Split } from 'lucide-svelte';

  import { session } from '../state/session.svelte';
  import { theme } from '../state/theme.svelte';
  import type { PingSample } from '../types';
  import { loadECharts, type EChartsInstance, type EChartsModule } from '../utils/echarts';
  import { formatClock } from '../utils/format';

  let containerEl = $state<HTMLDivElement | null>(null);
  let chart = $state.raw<EChartsInstance | null>(null);
  let echartsMod = $state.raw<EChartsModule | null>(null);
  let visibleTick = $state(0);
  let lastLayoutKey = '';
  let lastDrawAt = 0;
  let pendingTimer: ReturnType<typeof setTimeout> | null = null;
  const clockCache = new Map<number, string>();

  function round2(n: number): number {
    return Math.round(n * 100) / 100;
  }

  function cachedClock(ts: number): string {
    let label = clockCache.get(ts);
    if (label === undefined) {
      if (clockCache.size > 6000) clockCache.clear();
      label = formatClock(ts);
      clockCache.set(ts, label);
    }
    return label;
  }

  const hasGatewayData = $derived(session.hasGatewaySamples);
  const hasMeshNodeData = $derived(session.hasMeshNodeSamples);
  const hasWifiSignalData = $derived(session.hasWifiSignalSamples);
  const gwSummary = $derived(session.analysis?.gateway ?? null);
  const attribution = $derived(session.analysis?.attribution ?? null);

  const faultSegments = $derived.by(() => {
    const a = attribution;
    if (!a || a.totalSpikes === 0) return [];
    const total = a.totalSpikes;
    const raw = [
      { key: 'client', label: 'Client Wi-Fi', count: a.clientWifiSpikes, color: 'bg-orange-500', text: 'text-orange-700 dark:text-orange-300' },
      { key: 'backhaul', label: 'Mesh Backhaul', count: a.meshBackhaulSpikes, color: 'bg-fuchsia-500', text: 'text-fuchsia-700 dark:text-fuchsia-300' },
      { key: 'local', label: 'Local Wi-Fi/Mesh', count: a.localMeshSpikes, color: 'bg-amber-500', text: 'text-amber-700 dark:text-amber-300' },
      { key: 'isp', label: 'ISP / WAN', count: a.ispWanSpikes, color: 'bg-sky-500', text: 'text-sky-700 dark:text-sky-300' },
      { key: 'unattr', label: 'Unattributed', count: a.unattributedSpikes, color: 'bg-slate-400', text: 'text-slate-600 dark:text-slate-400' },
    ];
    return raw
      .filter((s) => s.count > 0)
      .map((s) => ({
        ...s,
        pct: Math.round((s.count / total) * 100),
      }));
  });

  function computeChartSeries(
    samples: PingSample[],
    aliasMap: Record<string, string>,
    windowSize = 15,
  ) {
    const times: string[] = [];
    const rttPoints: (number | null)[] = [];
    const gwPoints: (number | null)[] = [];
    const nodePoints: (number | null)[] = [];
    const wanPoints: (number | null)[] = [];
    const signalPoints: (number | null)[] = [];
    const meanPoints: (number | null)[] = [];
    const bandBase: (number | null)[] = [];
    const bandSpread: (number | null)[] = [];
    const dropIndices: { idx: number; sample: PingSample }[] = [];
    const roamMarkLines: { xAxis: number; label: { formatter: string } }[] = [];

    const winBuf = new Float64Array(windowSize);
    let winCount = 0;
    let winHead = 0;
    let winSum = 0;
    let maxRtt = 10;
    let prevBssid: string | null = null;

    for (let i = 0; i < samples.length; i++) {
      const s = samples[i];
      times.push(cachedClock(s.timestampMs));

      if (s.status === 'ok' && s.rttMs !== null) {
        const val = round2(s.rttMs);
        rttPoints.push(val);
        if (val > maxRtt) maxRtt = val;
        if (winCount === windowSize) {
          winSum -= winBuf[winHead];
        } else {
          winCount++;
        }
        winBuf[winHead] = val;
        winHead = (winHead + 1) % windowSize;
        winSum += val;
      } else {
        rttPoints.push(null);
        dropIndices.push({ idx: i, sample: s });
      }

      if (s.gatewayStatus === 'ok' && s.gatewayRttMs !== null && s.gatewayRttMs !== undefined) {
        const gwVal = round2(s.gatewayRttMs);
        gwPoints.push(gwVal);
        if (gwVal > maxRtt) maxRtt = gwVal;
        if (s.status === 'ok' && s.rttMs !== null) {
          wanPoints.push(round2(Math.max(0, s.rttMs - s.gatewayRttMs)));
        } else {
          wanPoints.push(null);
        }
      } else {
        gwPoints.push(null);
        wanPoints.push(null);
      }

      if (s.meshNodeStatus === 'ok' && s.meshNodeRttMs !== null && s.meshNodeRttMs !== undefined) {
        const nodeVal = round2(s.meshNodeRttMs);
        nodePoints.push(nodeVal);
        if (nodeVal > maxRtt) maxRtt = nodeVal;
      } else {
        nodePoints.push(null);
      }

      signalPoints.push(
        s.wifiSignalDbm !== null && s.wifiSignalDbm !== undefined ? s.wifiSignalDbm : null,
      );

      if (s.wifiBssid) {
        if (prevBssid && prevBssid !== s.wifiBssid) {
          const name = aliasMap[s.wifiBssid.toUpperCase()] ?? s.wifiBssid.slice(-5);
          roamMarkLines.push({
            xAxis: i,
            label: { formatter: `Roam → ${name}` },
          });
        }
        prevBssid = s.wifiBssid;
      }

      if (winCount >= 2) {
        const mean = winSum / winCount;
        let sqSum = 0;
        for (let j = 0; j < winCount; j++) {
          const d = winBuf[j] - mean;
          sqSum += d * d;
        }
        const sd = Math.sqrt(Math.max(0, sqSum / (winCount - 1)));
        const lower = Math.max(0, mean - sd);
        const upper = mean + sd;
        meanPoints.push(round2(mean));
        bandBase.push(round2(lower));
        bandSpread.push(round2(upper - lower));
      } else if (winCount === 1) {
        const only = round2(winSum);
        meanPoints.push(only);
        bandBase.push(only);
        bandSpread.push(0);
      } else {
        meanPoints.push(null);
        bandBase.push(null);
        bandSpread.push(null);
      }
    }

    const dropMarkerY = round2(maxRtt * 1.08);
    const dropPoints = dropIndices.map(({ idx }) => [idx, dropMarkerY]);
    const dropMarkLines = dropIndices.slice(-120).map(({ idx }) => ({ xAxis: idx }));

    return {
      times,
      rttPoints,
      gwPoints,
      nodePoints,
      wanPoints,
      signalPoints,
      meanPoints,
      bandBase,
      bandSpread,
      dropPoints,
      dropMarkLines,
      roamMarkLines,
    };
  }

  onMount(() => {
    let cancelled = false;
    let observer: ResizeObserver | null = null;

    const onVisibility = () => {
      if (!document.hidden) {
        visibleTick++;
      }
    };
    document.addEventListener('visibilitychange', onVisibility);

    void loadECharts().then((ec) => {
      if (cancelled || !containerEl) return;
      echartsMod = ec;
      const instance = ec.init(containerEl, undefined, { renderer: 'canvas' });
      chart = instance;
      observer = new ResizeObserver(() => {
        instance.resize();
      });
      observer.observe(containerEl);
    });

    return () => {
      cancelled = true;
      document.removeEventListener('visibilitychange', onVisibility);
      if (pendingTimer !== null) {
        clearTimeout(pendingTimer);
        pendingTimer = null;
      }
      observer?.disconnect();
      chart?.dispose();
      chart = null;
    };
  });

  function renderChart(
    ec: EChartsModule,
    instance: EChartsInstance,
    samples: PingSample[],
    aliases: Record<string, string>,
    dark: boolean,
    showBand: boolean,
    showDrops: boolean,
    showGw: boolean,
    showNode: boolean,
    showWan: boolean,
    showSig: boolean,
    showRoams: boolean,
    needsNotMerge: boolean,
  ) {
    const {
      times,
      rttPoints,
      gwPoints,
      nodePoints,
      wanPoints,
      signalPoints,
      meanPoints,
      bandBase,
      bandSpread,
      dropPoints,
      dropMarkLines,
      roamMarkLines,
    } = computeChartSeries(samples, aliases);

    const primaryColor = dark ? '#22d3ee' : '#0891b2';
    const gwColor = dark ? '#34d399' : '#059669';
    const nodeColor = dark ? '#e879f9' : '#c026d3';
    const wanColor = dark ? '#818cf8' : '#4f46e5';
    const meanColor = dark ? 'rgba(245, 158, 11, 0.78)' : 'rgba(217, 119, 6, 0.85)';
    const sigColor = dark ? 'rgba(192, 132, 252, 0.75)' : 'rgba(147, 51, 234, 0.75)';
    const axisLineColor = dark ? '#1e2d4a' : '#cbd5e1';
    const axisLabelColor = dark ? '#64748b' : '#475569';
    const splitLineColor = dark ? 'rgba(30, 45, 74, 0.55)' : 'rgba(203, 213, 225, 0.8)';
    const tooltipBg = dark ? 'rgba(11, 18, 33, 0.96)' : 'rgba(255, 255, 255, 0.97)';
    const tooltipBorder = dark ? '#1e2d4a' : '#cbd5e1';
    const tooltipText = dark ? '#e2e8f0' : '#0f172a';
    const tooltipMuted = dark ? '#94a3b8' : '#64748b';

    const series: Record<string, unknown>[] = [];

    if (showBand) {
      series.push(
        {
          name: 'Band Base',
          type: 'line',
          data: bandBase,
          stack: 'stability-band',
          symbol: 'none',
          lineStyle: { opacity: 0 },
          silent: true,
          tooltip: { show: false },
          z: 1,
        },
        {
          name: 'Typical Range',
          type: 'line',
          data: bandSpread,
          stack: 'stability-band',
          symbol: 'none',
          lineStyle: { opacity: 0 },
          areaStyle: {
            color: dark ? 'rgba(56, 189, 248, 0.12)' : 'rgba(14, 165, 233, 0.13)',
          },
          silent: true,
          tooltip: { show: false },
          z: 1,
        },
        {
          name: 'Rolling Avg',
          type: 'line',
          data: meanPoints,
          symbol: 'none',
          smooth: 0.25,
          lineStyle: {
            color: meanColor,
            width: 1.5,
            type: 'dashed',
          },
          z: 3,
        },
      );
    }

    const markLineData: Record<string, unknown>[] = [];
    if (showDrops) {
      for (const d of dropMarkLines) {
        markLineData.push({
          ...d,
          lineStyle: { color: 'rgba(244, 63, 94, 0.55)', width: 1.5, type: 'dashed' },
          label: { show: false },
        });
      }
    }
    if (showRoams) {
      for (const r of roamMarkLines) {
        markLineData.push({
          xAxis: r.xAxis,
          lineStyle: { color: dark ? '#a78bfa' : '#7c3aed', width: 2, type: 'solid' },
          label: {
            show: true,
            position: 'insideEndTop',
            formatter: r.label.formatter,
            color: '#f5f3ff',
            backgroundColor: dark ? 'rgba(76, 29, 149, 0.88)' : 'rgba(109, 40, 217, 0.9)',
            padding: [3, 6],
            borderRadius: 4,
            fontSize: 10,
            fontFamily: 'JetBrains Mono Variable, JetBrains Mono, monospace',
          },
        });
      }
    }

    series.push({
      name: 'Primary RTT',
      type: 'line',
      yAxisIndex: 0,
      data: rttPoints,
      connectNulls: false,
      showSymbol: samples.length <= 80,
      symbol: 'circle',
      symbolSize: 4,
      smooth: 0.12,
      itemStyle: { color: primaryColor },
      lineStyle: { color: primaryColor, width: 2 },
      areaStyle: showBand
        ? undefined
        : {
            color: new ec.graphic.LinearGradient(0, 0, 0, 1, [
              {
                offset: 0,
                color: dark ? 'rgba(34, 211, 238, 0.24)' : 'rgba(8, 145, 178, 0.18)',
              },
              { offset: 1, color: 'rgba(34, 211, 238, 0.01)' },
            ]),
          },
      markLine:
        markLineData.length > 0
          ? {
              symbol: ['none', 'none'],
              silent: true,
              animation: false,
              data: markLineData,
            }
          : undefined,
      z: 4,
    });

    if (showGw) {
      series.push({
        name: 'Router RTT',
        type: 'line',
        yAxisIndex: 0,
        data: gwPoints,
        connectNulls: false,
        showSymbol: false,
        smooth: 0.12,
        itemStyle: { color: gwColor },
        lineStyle: { color: gwColor, width: 1.8 },
        z: 4,
      });
    }

    if (showNode) {
      series.push({
        name: 'Mesh Node RTT',
        type: 'line',
        yAxisIndex: 0,
        data: nodePoints,
        connectNulls: false,
        showSymbol: false,
        smooth: 0.12,
        itemStyle: { color: nodeColor },
        lineStyle: { color: nodeColor, width: 1.8 },
        z: 4,
      });
    }

    if (showWan) {
      series.push({
        name: 'Pure WAN Delta',
        type: 'line',
        yAxisIndex: 0,
        data: wanPoints,
        connectNulls: false,
        showSymbol: false,
        smooth: 0.12,
        itemStyle: { color: wanColor },
        lineStyle: { color: wanColor, width: 1.5, type: 'dotted' },
        z: 3,
      });
    }

    if (showSig) {
      series.push({
        name: 'Wi-Fi Signal (dBm)',
        type: 'line',
        yAxisIndex: 1,
        data: signalPoints,
        connectNulls: true,
        showSymbol: false,
        smooth: 0.2,
        itemStyle: { color: sigColor },
        lineStyle: { color: sigColor, width: 1.5, type: 'dashed' },
        z: 2,
      });
    }

    if (showDrops && dropPoints.length > 0) {
      series.push({
        name: 'Dropped Packet',
        type: 'scatter',
        yAxisIndex: 0,
        data: dropPoints,
        symbol: 'diamond',
        symbolSize: 9,
        itemStyle: {
          color: '#f43f5e',
          borderColor: dark ? '#ffe4e6' : '#ffffff',
          borderWidth: 1,
        },
        z: 5,
      });
    }

    const yAxes: Record<string, unknown>[] = [
      {
        type: 'value',
        min: 0,
        splitNumber: 5,
        axisLabel: {
          color: axisLabelColor,
          fontFamily: 'JetBrains Mono Variable, JetBrains Mono, monospace',
          fontSize: 11,
          formatter: '{value} ms',
        },
        splitLine: {
          lineStyle: { color: splitLineColor, type: 'dashed' },
        },
      },
    ];

    if (showSig) {
      yAxes.push({
        type: 'value',
        min: -90,
        max: -20,
        splitLine: { show: false },
        axisLabel: {
          color: dark ? '#a78bfa' : '#7c3aed',
          fontFamily: 'JetBrains Mono Variable, JetBrains Mono, monospace',
          fontSize: 10,
          formatter: '{value} dBm',
        },
      });
    }

    instance.setOption(
      {
        animation: false,
        backgroundColor: 'transparent',
        grid: {
          top: 22,
          right: showSig ? 60 : 18,
          bottom: 56,
          left: 52,
        },
        tooltip: {
          trigger: 'axis',
          backgroundColor: tooltipBg,
          borderColor: tooltipBorder,
          borderWidth: 1,
          textStyle: {
            color: tooltipText,
            fontFamily: 'JetBrains Mono Variable, JetBrains Mono, monospace',
            fontSize: 11.5,
          },
          axisPointer: {
            type: 'cross',
            lineStyle: { color: axisLineColor, type: 'dashed' },
            crossStyle: { color: axisLineColor },
          },
          formatter: (params: unknown) => {
            const list = Array.isArray(params) ? params : [];
            if (list.length === 0) return '';
            const idx = list[0].dataIndex as number;
            const s = samples[idx];
            if (!s) return '';
            const clock = formatClock(s.timestampMs);

            const rows: string[] = [
              `<div style="color:${tooltipMuted};margin-bottom:5px">Seq #${s.seq} · ${clock}</div>`,
            ];

            if (s.status !== 'ok' || s.rttMs === null) {
              rows.push(
                `<div style="color:#f43f5e;font-weight:600">● PACKET DROPPED (${s.status.toUpperCase()})</div>`,
              );
            } else {
              rows.push(
                `<div style="display:flex;justify-content:space-between;gap:14px"><span style="color:${primaryColor}">● Primary</span><strong>${s.rttMs.toFixed(2)} ms</strong></div>`,
              );
            }

            if (s.meshNodeRttMs !== null && s.meshNodeRttMs !== undefined) {
              rows.push(
                `<div style="display:flex;justify-content:space-between;gap:14px;margin-top:2px"><span style="color:${nodeColor}">● Mesh Node</span><strong>${s.meshNodeRttMs.toFixed(2)} ms</strong></div>`,
              );
            }

            if (s.gatewayRttMs !== null && s.gatewayRttMs !== undefined) {
              rows.push(
                `<div style="display:flex;justify-content:space-between;gap:14px;margin-top:2px"><span style="color:${gwColor}">● Router</span><strong>${s.gatewayRttMs.toFixed(2)} ms</strong></div>`,
              );
              if (s.meshNodeRttMs !== null && s.meshNodeRttMs !== undefined) {
                const bh = Math.max(0, s.gatewayRttMs - s.meshNodeRttMs);
                rows.push(
                  `<div style="display:flex;justify-content:space-between;gap:14px;margin-top:2px"><span style="color:${nodeColor};opacity:0.85">··· Backhaul</span><span>+${bh.toFixed(2)} ms</span></div>`,
                );
              }
              if (s.rttMs !== null) {
                const wan = Math.max(0, s.rttMs - s.gatewayRttMs);
                rows.push(
                  `<div style="display:flex;justify-content:space-between;gap:14px;margin-top:2px"><span style="color:${wanColor}">··· Pure WAN</span><span>${wan.toFixed(2)} ms</span></div>`,
                );
              }
            }

            const meanVal = meanPoints[idx];
            if (meanVal !== null && showBand) {
              rows.push(
                `<div style="display:flex;justify-content:space-between;gap:14px;margin-top:2px"><span style="color:#d97706">--- Rolling Avg</span><span>${meanVal.toFixed(2)} ms</span></div>`,
              );
            }

            if (s.wifiBssid || s.wifiSignalDbm !== null) {
              const nodeName = s.wifiBssid
                ? (aliases[s.wifiBssid.toUpperCase()] ?? s.wifiBssid)
                : '';
              const sig =
                s.wifiSignalDbm !== null && s.wifiSignalDbm !== undefined
                  ? `${s.wifiSignalDbm} dBm`
                  : '';
              const band = s.wifiBand ? ` · ${s.wifiBand}` : '';
              rows.push(
                `<div style="margin-top:5px;padding-top:4px;border-top:1px solid ${tooltipBorder};color:${dark ? '#c4b5fd' : '#6d28d9'};font-size:10.5px">${nodeName}${band}${sig ? ` (${sig})` : ''}</div>`,
              );
            }

            return `<div style="min-width:190px">${rows.join('')}</div>`;
          },
        },
        xAxis: {
          type: 'category',
          data: times,
          boundaryGap: false,
          axisLine: { lineStyle: { color: axisLineColor } },
          axisLabel: {
            color: axisLabelColor,
            fontFamily: 'JetBrains Mono Variable, JetBrains Mono, monospace',
            fontSize: 11,
          },
        },
        yAxis: yAxes,
        dataZoom: [
          { type: 'inside', throttle: 60 },
          {
            type: 'slider',
            height: 22,
            bottom: 8,
            borderColor: axisLineColor,
            backgroundColor: dark ? '#070d19' : '#f1f5f9',
            fillerColor: dark ? 'rgba(34, 211, 238, 0.14)' : 'rgba(8, 145, 178, 0.14)',
            handleStyle: { color: primaryColor, borderColor: primaryColor },
            dataBackground: {
              lineStyle: { color: primaryColor, opacity: 0.45 },
              areaStyle: { color: dark ? 'rgba(56, 189, 248, 0.12)' : 'rgba(14, 165, 233, 0.14)' },
            },
            textStyle: { color: axisLabelColor, fontSize: 10 },
          },
        ],
        series,
      },
      { notMerge: needsNotMerge, lazyUpdate: true },
    );
  }

  $effect(() => {
    void session.samplesVersion;
    void visibleTick;
    const samples = session.samples;
    const aliases = session.aliasMap;
    const dark = theme.isDark;
    const showBand = session.showStabilityBand;
    const showDrops = session.showDropMarkers;
    const showGw = session.showGatewaySeries && hasGatewayData;
    const showNode = session.showMeshNodeSeries && hasMeshNodeData;
    const showWan = session.showPureWanSeries && hasGatewayData;
    const showSig = session.showWifiSignal && hasWifiSignalData;
    const showRoams = session.showRoamMarkers;
    const isRunning = session.isRunning;
    const runId = session.selectedRun?.id ?? '';

    const instance = chart;
    const ec = echartsMod;
    if (!instance || !ec || document.hidden) return;

    const layoutKey = `${runId}|${dark}|${showBand}|${showDrops}|${showGw}|${showNode}|${showWan}|${showSig}|${showRoams}`;
    const needsNotMerge = layoutKey !== lastLayoutKey;

    const execute = () => {
      pendingTimer = null;
      lastDrawAt = performance.now();
      lastLayoutKey = layoutKey;
      renderChart(
        ec,
        instance,
        samples,
        aliases,
        dark,
        showBand,
        showDrops,
        showGw,
        showNode,
        showWan,
        showSig,
        showRoams,
        needsNotMerge,
      );
    };

    if (pendingTimer !== null) {
      clearTimeout(pendingTimer);
      pendingTimer = null;
    }

    const elapsed = performance.now() - lastDrawAt;
    if (!isRunning || needsNotMerge || elapsed >= 650) {
      execute();
    } else {
      pendingTimer = setTimeout(execute, 650 - elapsed);
    }
  });
</script>

<div class="ps-card rounded-2xl border p-4 sm:p-5 flex flex-col gap-3 shadow-sm dark:shadow-none">
  <div class="flex flex-wrap items-center justify-between gap-2">
    <div>
      <h2 class="text-sm font-semibold text-slate-900 dark:text-white flex items-center gap-2">
        Live Latency &amp; Stability Timeline
        {#if session.isRunning}
          <span
            class="inline-flex items-center gap-1.5 px-2 py-0.5 rounded-full bg-cyan-500/15 border border-cyan-500/30 text-[10px] font-mono text-cyan-700 dark:text-cyan-300"
          >
            <span class="w-1.5 h-1.5 rounded-full bg-cyan-500 dark:bg-cyan-400"></span>
            STREAMING
          </span>
        {/if}
      </h2>
      <p class="text-xs text-slate-500 dark:text-slate-400 mt-0.5">
        {#if session.selectedRun}
          <span class="font-mono text-slate-800 dark:text-slate-200">{session.selectedRun.config.targetHost}</span>
          {#if session.selectedRun.config.gatewayHost}
            <span class="text-emerald-700 dark:text-emerald-300"> vs Router ({session.selectedRun.config.gatewayHost})</span>
          {/if}
          · {session.sampleCount} samples
        {:else}
          Start a stability test above to stream real-time latency telemetry
        {/if}
      </p>
    </div>

    <!-- Series Toggles -->
    <div class="flex flex-wrap items-center gap-1.5">
      <button
        type="button"
        onclick={() => (session.showStabilityBand = !session.showStabilityBand)}
        title="Show rolling average line and typical ping spread band"
        class="inline-flex items-center gap-1 px-2 py-1 rounded-lg text-[11px] border transition cursor-pointer {session.showStabilityBand
          ? 'bg-cyan-500/15 border-cyan-500/40 text-cyan-800 dark:text-cyan-200'
          : 'ps-inset text-slate-500 dark:text-slate-400 hover:text-slate-900 dark:hover:text-slate-200'}"
      >
        <Layers class="w-3 h-3" />
        Normal Range
      </button>

      {#if hasMeshNodeData}
        <button
          type="button"
          onclick={() => (session.showMeshNodeSeries = !session.showMeshNodeSeries)}
          class="inline-flex items-center gap-1 px-2 py-1 rounded-lg text-[11px] border transition cursor-pointer {session.showMeshNodeSeries
            ? 'bg-fuchsia-500/15 border-fuchsia-500/40 text-fuchsia-800 dark:text-fuchsia-200'
            : 'ps-inset text-slate-500 dark:text-slate-400 hover:text-slate-900 dark:hover:text-slate-200'}"
        >
          <RadioTower class="w-3 h-3" />
          Mesh Node
        </button>
      {/if}

      {#if hasGatewayData}
        <button
          type="button"
          onclick={() => (session.showGatewaySeries = !session.showGatewaySeries)}
          class="inline-flex items-center gap-1 px-2 py-1 rounded-lg text-[11px] border transition cursor-pointer {session.showGatewaySeries
            ? 'bg-emerald-500/15 border-emerald-500/40 text-emerald-800 dark:text-emerald-200'
            : 'ps-inset text-slate-500 dark:text-slate-400 hover:text-slate-900 dark:hover:text-slate-200'}"
        >
          <Router class="w-3 h-3" />
          Router RTT
        </button>

        <button
          type="button"
          onclick={() => (session.showPureWanSeries = !session.showPureWanSeries)}
          class="inline-flex items-center gap-1 px-2 py-1 rounded-lg text-[11px] border transition cursor-pointer {session.showPureWanSeries
            ? 'bg-indigo-500/15 border-indigo-500/40 text-indigo-800 dark:text-indigo-200'
            : 'ps-inset text-slate-500 dark:text-slate-400 hover:text-slate-900 dark:hover:text-slate-200'}"
        >
          <Split class="w-3 h-3" />
          Pure WAN
        </button>
      {/if}

      {#if hasWifiSignalData}
        <button
          type="button"
          onclick={() => (session.showWifiSignal = !session.showWifiSignal)}
          class="inline-flex items-center gap-1 px-2 py-1 rounded-lg text-[11px] border transition cursor-pointer {session.showWifiSignal
            ? 'bg-purple-500/15 border-purple-500/40 text-purple-800 dark:text-purple-200'
            : 'ps-inset text-slate-500 dark:text-slate-400 hover:text-slate-900 dark:hover:text-slate-200'}"
        >
          <Signal class="w-3 h-3" />
          Signal dBm
        </button>

        <button
          type="button"
          onclick={() => (session.showRoamMarkers = !session.showRoamMarkers)}
          class="inline-flex items-center gap-1 px-2 py-1 rounded-lg text-[11px] border transition cursor-pointer {session.showRoamMarkers
            ? 'bg-violet-500/15 border-violet-500/40 text-violet-800 dark:text-violet-200'
            : 'ps-inset text-slate-500 dark:text-slate-400 hover:text-slate-900 dark:hover:text-slate-200'}"
        >
          <RadioTower class="w-3 h-3" />
          Roams
        </button>
      {/if}

      <button
        type="button"
        onclick={() => (session.showDropMarkers = !session.showDropMarkers)}
        class="inline-flex items-center gap-1 px-2 py-1 rounded-lg text-[11px] border transition cursor-pointer {session.showDropMarkers
          ? 'bg-rose-500/15 border-rose-500/40 text-rose-700 dark:text-rose-200'
          : 'ps-inset text-slate-500 dark:text-slate-400 hover:text-slate-900 dark:hover:text-slate-200'}"
      >
        <AlertTriangle class="w-3 h-3" />
        Drops
      </button>
    </div>
  </div>

  <!-- Explicit Inline Color Legend -->
  <div class="flex flex-wrap items-center gap-x-4 gap-y-1 text-[11px] font-mono text-slate-500 dark:text-slate-400">
    <span class="inline-flex items-center gap-1.5 text-cyan-700 dark:text-cyan-300">
      <span class="w-3 h-0.5 rounded bg-cyan-600 dark:bg-cyan-400"></span>
      Primary ({session.selectedRun?.config.targetHost ?? 'Target'})
    </span>
    {#if session.showStabilityBand}
      <span class="inline-flex items-center gap-1.5">
        <span class="w-3 border-t-2 border-dashed border-amber-500/80"></span>
        Avg &amp; Spread
      </span>
    {/if}
    {#if hasMeshNodeData && session.showMeshNodeSeries}
      <span class="inline-flex items-center gap-1.5 text-fuchsia-700 dark:text-fuchsia-300">
        <span class="w-3 h-0.5 rounded bg-fuchsia-600 dark:bg-fuchsia-400"></span>
        Mesh Node ({session.selectedRun?.config.meshNodeHost ?? 'Node'})
      </span>
    {/if}
    {#if hasGatewayData && session.showGatewaySeries}
      <span class="inline-flex items-center gap-1.5 text-emerald-700 dark:text-emerald-300">
        <span class="w-3 h-0.5 rounded bg-emerald-600 dark:bg-emerald-400"></span>
        Router ({session.selectedRun?.config.gatewayHost ?? 'Gateway'})
      </span>
    {/if}
    {#if hasGatewayData && session.showPureWanSeries}
      <span class="inline-flex items-center gap-1.5 text-indigo-700 dark:text-indigo-300">
        <span class="w-3 border-t-2 border-dotted border-indigo-600 dark:border-indigo-400"></span>
        Pure WAN
      </span>
    {/if}
    {#if hasWifiSignalData && session.showWifiSignal}
      <span class="inline-flex items-center gap-1.5 text-purple-700 dark:text-purple-300">
        <span class="w-3 border-t-2 border-dashed border-purple-600 dark:border-purple-400"></span>
        Signal dBm
      </span>
    {/if}
    {#if session.showDropMarkers}
      <span class="inline-flex items-center gap-1.5 text-rose-700 dark:text-rose-300">
        <span class="w-2 h-2 rotate-45 bg-rose-500"></span>
        Drops
      </span>
    {/if}
  </div>

  <!-- 1-Glance Fault Attribution & Hop Isolation Bar -->
  {#if attribution && (gwSummary || attribution.totalSpikes > 0)}
    <div class="ps-inset rounded-xl border px-3 py-2.5 space-y-2">
      <div class="flex flex-wrap items-center justify-between gap-2 text-xs">
        <div class="flex flex-wrap items-center gap-2 min-w-0">
          <span
            class="px-2 py-0.5 rounded-md text-[10px] font-bold uppercase tracking-wider border {attribution.primaryCulprit === 'Healthy'
              ? 'bg-emerald-500/15 text-emerald-700 dark:text-emerald-300 border-emerald-500/35'
              : attribution.primaryCulprit === 'ISP / WAN'
                ? 'bg-sky-500/15 text-sky-800 dark:text-sky-300 border-sky-500/35'
                : attribution.primaryCulprit === 'Mesh Backhaul'
                  ? 'bg-fuchsia-500/15 text-fuchsia-800 dark:text-fuchsia-300 border-fuchsia-500/35'
                  : 'bg-amber-500/15 text-amber-800 dark:text-amber-300 border-amber-500/35'}"
          >
            {attribution.primaryCulprit}
          </span>
          <span class="text-slate-700 dark:text-slate-200 text-[11.5px] leading-snug">
            {attribution.verdict}
          </span>
        </div>

        {#if gwSummary}
          <div class="flex flex-wrap items-center gap-2 font-mono text-[10.5px] tabular-nums text-slate-500 dark:text-slate-400 shrink-0">
            {#if gwSummary.meshNodeMeanRttMs !== null}
              <span>
                Node <strong class="text-fuchsia-700 dark:text-fuchsia-300">{gwSummary.meshNodeMeanRttMs.toFixed(1)}ms</strong>
              </span>
              <span>→</span>
              <span>
                Backhaul <strong class="text-amber-700 dark:text-amber-300">+{gwSummary.backhaulDeltaMeanMs?.toFixed(1) ?? '0.0'}ms</strong>
              </span>
              <span>→</span>
            {/if}
            <span>
              Router <strong class="text-emerald-700 dark:text-emerald-300">{gwSummary.meanRttMs?.toFixed(1) ?? '—'}ms</strong>
            </span>
            <span>→</span>
            <span>
              WAN <strong class="text-indigo-700 dark:text-indigo-300">+{gwSummary.pureWanMeanMs?.toFixed(1) ?? '—'}ms</strong>
            </span>
          </div>
        {/if}
      </div>

      {#if faultSegments.length > 0}
        <div class="space-y-1">
          <div class="h-1.5 w-full rounded-full overflow-hidden flex bg-slate-200 dark:bg-slate-800">
            {#each faultSegments as seg (seg.key)}
              <div
                class="h-full {seg.color} transition-all duration-300"
                style="width: {seg.pct}%"
                title="{seg.label}: {seg.count} spikes ({seg.pct}%)"
              ></div>
            {/each}
          </div>
          <div class="flex flex-wrap items-center gap-x-3 gap-y-0.5 text-[10.5px] font-mono tabular-nums">
            {#each faultSegments as seg (seg.key)}
              <span class="inline-flex items-center gap-1 {seg.text}">
                <span class="w-2 h-2 rounded-full {seg.color}"></span>
                {seg.label}: <strong>{seg.pct}%</strong> ({seg.count})
              </span>
            {/each}
          </div>
        </div>
      {/if}
    </div>
  {/if}

  <div class="relative w-full h-82.5 sm:h-90">
    <div bind:this={containerEl} class="w-full h-full"></div>

    {#if session.sampleCount === 0}
      <div
        class="absolute inset-0 flex flex-col items-center justify-center text-center pointer-events-none px-6"
      >
        <div
          class="ps-inset w-12 h-12 rounded-2xl border flex items-center justify-center mb-3 text-cyan-600 dark:text-cyan-400/70"
        >
          <Layers class="w-6 h-6" />
        </div>
        <p class="text-sm font-medium text-slate-700 dark:text-slate-300">
          {session.isRunning ? 'Waiting for first probe reply…' : 'Ready to audit mesh & network stability'}
        </p>
        <p class="text-xs text-slate-500 mt-1 max-w-md">
          Enable Dual-Target to ping your router and internet side-by-side, isolating local Wi-Fi/mesh backhaul jitter from ISP spikes.
        </p>
      </div>
    {/if}
  </div>
</div>
