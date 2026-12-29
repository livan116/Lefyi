import assert from "node:assert/strict";
import test from "node:test";

const origin = "http://127.0.0.1:3110";
test("Flutter shell and demo API share a guarded local origin", async () => {
  const shell = await fetch(origin);
  assert.equal(shell.status, 200);
  assert.match(await shell.text(), /<title>Lefyi<\/title>/);
  for (const asset of [
    "flutter_bootstrap.js",
    "main.dart.js",
    "canvaskit/canvaskit.wasm",
  ]) {
    const res = await fetch(origin + "/" + asset, { method: "HEAD" });
    assert.equal(res.status, 200, asset);
    assert.match(res.headers.get("content-type"), /javascript|wasm/);
  }
  const api = origin + "/api/v1/";
  assert.equal(
    (
      await fetch(api + "demo/owner", {
        method: "POST",
        headers: { Origin: "https://example.org" },
      })
    ).status,
    403,
  );
  assert.equal((await fetch(api + "me/branches")).status, 401);
  for (const role of ["student", "owner", "staff"]) {
    const login = await fetch(api + "demo/" + role, {
      method: "POST",
      headers: { Origin: origin },
    });
    assert.equal(login.status, 201);
    const headers = { Authorization: "Bearer " + (await login.json()).token };
    const directory = await fetch(api + "me/branches", { headers });
    assert.equal(directory.status, 200);
    const branch = (await directory.json()).branches.find(
      (b) => b.name === "Central",
    );
    assert.equal(branch.role, role);
    const report = await fetch(api + "me/branches/" + branch.id + "/focus", {
      headers,
    });
    assert.equal(report.status, role === "student" ? 200 : 403);
    assert.equal(report.headers.get("cache-control"), "no-store");
  }
});
