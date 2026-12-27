import assert from "node:assert/strict";
import { performance } from "node:perf_hooks";

const base = "http://127.0.0.1:3100/api/v1/";
const login = await fetch(base + "demo/owner", { method: "POST" });
assert.equal(login.status, 201);
const { token } = await login.json();
const headers = { Authorization: "Bearer " + token };
async function measure(label, path, validate) {
  const times = [];
  for (let i = 0; i < 31; i++) {
    const start = performance.now();
    const res = await fetch(base + path, { headers });
    assert.equal(res.status, 200);
    validate(await res.json());
    if (i > 0) times.push(performance.now() - start);
  }
  times.sort((a, b) => a - b);
  const percentile = (p) => times[Math.ceil(times.length * p) - 1].toFixed(1);
  console.log(
    `${label}, local HTTP, 30 sequential reads after warm-up. p50 ${percentile(0.5)} ms, p95 ${percentile(0.95)} ms.`,
  );
}
try {
  let id;
  await measure("Directory (2 grants)", "me/branches", ({ branches }) => {
    assert.equal(branches.length, 2);
    id = branches[0].id;
  });
  await measure("Branch dashboard", `me/branches/${id}/dashboard`, (data) => {
    for (const field of ["seats", "reserved", "present", "entries", "active"]) {
      assert.ok(Number.isInteger(data[field]) && data[field] >= 0);
    }
    assert.ok(data.reserved <= data.seats);
  });
} finally {
  await fetch(base + "demo", { method: "DELETE", headers });
}
