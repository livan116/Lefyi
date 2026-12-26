import assert from "node:assert/strict";
import { performance } from "node:perf_hooks";

const base = "http://127.0.0.1:3100/api/v1/";
const login = await fetch(base + "demo/owner", { method: "POST" });
assert.equal(login.status, 201);
const { token } = await login.json();
const headers = { Authorization: "Bearer " + token };
const times = [];
try {
  for (let i = 0; i < 31; i++) {
    const start = performance.now();
    const res = await fetch(base + "me/branches", { headers });
    assert.equal(res.status, 200);
    const { branches } = await res.json();
    assert.equal(branches.length, 2);
    if (i > 0) times.push(performance.now() - start);
  }
  times.sort((a, b) => a - b);
  const percentile = (p) => times[Math.ceil(times.length * p) - 1].toFixed(1);
  console.log(
    `Local HTTP, 2 grants, 30 sequential reads after warm-up. p50 ${percentile(0.5)} ms, p95 ${percentile(0.95)} ms.`,
  );
} finally {
  await fetch(base + "demo", { method: "DELETE", headers });
}
