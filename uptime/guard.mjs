#!/usr/bin/env node
// Keeps an Always Free OCI instance from looking idle.
//
// Oracle may reclaim an Always Free instance when, over 7 days, the 95th-percentile CPU, network and
// (A1 only) memory utilisation are ALL under 20%. Keeping any one metric above 20% should be enough;
// this script drives two of them (memory and CPU). Confirm on the instance's own Monitoring metrics.
//
//   node guard.mjs memory        hold a share of RAM until stopped (long-running service)
//   node guard.mjs cpu           burn idle-priority CPU for a while, then exit (run from a timer)
//   node guard.mjs status        print local numbers; exits 1 if memory hold is below the target
//
// No dependencies. Settings come from environment variables (see ops/README.md).

import { readFileSync } from "node:fs";
import os from "node:os";
import { Worker, isMainThread, workerData } from "node:worker_threads";

const MiB = 1024 * 1024;
const num = (name, fallback) => {
  const v = Number(process.env[name]);
  return Number.isFinite(v) && v > 0 ? v : fallback;
};

function memInfo() {
  const text = readFileSync("/proc/meminfo", "utf8");
  const kb = (key) => Number(new RegExp(`^${key}:\\s+(\\d+) kB`, "m").exec(text)?.[1] ?? NaN);
  return { totalMiB: kb("MemTotal") / 1024, availableMiB: kb("MemAvailable") / 1024 };
}

function log(msg) {
  console.log(`${new Date().toISOString()} guard ${msg}`);
}

function memoryTargetMiB() {
  const { totalMiB, availableMiB } = memInfo();
  const wanted = (totalMiB * num("GUARD_MEMORY_PERCENT", 30)) / 100;
  // Never starve the real services: leave at least GUARD_MEMORY_RESERVE_MIB available.
  const reserve = num("GUARD_MEMORY_RESERVE_MIB", 1024);
  return Math.max(0, Math.floor(Math.min(wanted, availableMiB - reserve)));
}

async function holdMemory() {
  const target = memoryTargetMiB();
  if (target < 64) {
    log(`not enough free memory to hold a useful share (target ${target} MiB); exiting`);
    process.exit(1);
  }
  const chunks = [];
  for (let i = 0; i < target; i += 64) {
    chunks.push(Buffer.alloc(Math.min(64, target - i) * MiB, 1)); // alloc + fill touches the pages
  }
  log(`holding ${target} MiB`);
  // Touch one byte per page now and then so the pages stay resident.
  setInterval(() => {
    for (const c of chunks) for (let o = 0; o < c.length; o += 4096) c[o] = (c[o] + 1) & 0xff;
  }, 60_000);
  const stop = () => process.exit(0);
  process.on("SIGTERM", stop);
  process.on("SIGINT", stop);
}

function burnCpu() {
  const seconds = num("GUARD_CPU_BURST_SECONDS", 600);
  const threads = Math.max(1, Math.floor(num("GUARD_CPU_THREADS", os.availableParallelism())));
  log(`burning ${threads} thread(s) for ${seconds}s`);
  const workers = Array.from({ length: threads }, () => new Worker(new URL(import.meta.url), { workerData: { seconds } }));
  let done = 0;
  for (const w of workers) {
    w.on("exit", () => {
      if (++done === threads) log("burst finished");
    });
  }
}

function status() {
  const { totalMiB, availableMiB } = memInfo();
  const usedPct = ((totalMiB - availableMiB) / totalMiB) * 100;
  const target = (num("GUARD_MEMORY_PERCENT", 30) / 100) * totalMiB;
  log(`memory total ${totalMiB.toFixed(0)} MiB, available ${availableMiB.toFixed(0)} MiB, used ${usedPct.toFixed(1)}%`);
  log(`load average ${os.loadavg().map((n) => n.toFixed(2)).join(" ")} on ${os.availableParallelism()} CPU(s)`);
  // Memory in use by the whole machine, not only by the guard, is what OCI sees.
  if (usedPct < 20) {
    log(`WARNING: used memory is under 20% (hold target is about ${target.toFixed(0)} MiB)`);
    process.exit(1);
  }
}

if (!isMainThread) {
  const end = Date.now() + workerData.seconds * 1000;
  let x = 0;
  while (Date.now() < end) x = (x + Math.sqrt(Date.now() % 9973)) % 1e9;
} else {
  const mode = process.argv[2];
  if (mode === "memory") await holdMemory();
  else if (mode === "cpu") burnCpu();
  else if (mode === "status") status();
  else {
    console.error("usage: node guard.mjs memory|cpu|status");
    process.exit(2);
  }
}
