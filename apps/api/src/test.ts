import { test } from "node:test";
import assert from "node:assert/strict";
import request from "supertest";
import { local } from "./local";
import { DemoIdentity, ManagedIdentity } from "./identity";

test("demo fails closed and managed tokens require a signature", async () => {
  process.env.NODE_ENV = "production";
  assert.throws(() => new DemoIdentity());
  await assert.rejects(
    new ManagedIdentity(
      "https://example.invalid",
      "lefyi",
      "https://example.invalid/keys",
    ).verify("demo:owner"),
  );
});
test("isolated directory and persistent preference", async (t) => {
  process.env.NODE_ENV = "test";
  const { app, store, admin, close } = await local();
  t.after(close);
  const http = request(app.getHttpServer());
  const path = "/api/v1/me/branches";
  const signIn = async (actor: string) =>
    "Bearer " +
    (await http.post("/api/v1/demo/" + actor).expect(201)).body.token;
  const get = (token: string) => http.get(path).set("Authorization", token);
  const choose = (token: string, id: string) =>
    http.put(path + "/" + id).set("Authorization", token);
  const denied = await http
    .get(path)
    .expect(401)
    .expect("cache-control", "no-store");
  assert.deepEqual(denied.body, {
    code: "sign_in_required",
    requestId: denied.headers["x-request-id"],
  });
  await http.post("/api/v1/demo/admin").expect(401);
  const owner = await signIn("owner"),
    staff = await signIn("staff"),
    student = await signIn("student");
  const { branches } = (await get(owner).expect(200)).body;
  assert.equal(branches.length, 2);
  const lake = branches[1].id;
  const other = (await get(student)).body.branches.find(
    (b: { organization: string }) => b.organization === "Lotus Reading Room",
  );
  await choose(owner, other.id).expect(404);
  await t.test(
    "only owners may set hours, with atomic audit and lost-update protection",
    async () => {
      const id = branches[0].id;
      const input = { opens: "20:00", closes: "06:00", version: 1 };
      const save = (token: string, target = id, data = input) =>
        http
          .put(path + "/" + target + "/hours")
          .set("Authorization", token)
          .send(data);
      await save(staff).expect(403);
      await save(student).expect(403);
      await save(owner, other.id).expect(404);
      await save(owner, id, { ...input, opens: "24:00" }).expect(400);
      await save(owner, id, { ...input, opens: input.closes }).expect(400);
      const replies = await Promise.all([save(owner), save(owner)]);
      assert.deepEqual(replies.map((r) => r.status).sort(), [200, 409]);
      const audit = await admin.query(
        "SELECT actor,request_id,version FROM hours_audit",
      );
      assert.deepEqual(audit.rows, [
        {
          actor: "demo:owner",
          request_id: replies.find((r) => r.status === 200)!.headers[
            "x-request-id"
          ],
          version: 2,
        },
      ]);
      const first = (await get(staff)).body.branches[0];
      assert.equal(first.opens, "20:00");
      assert.equal(first.closes, "06:00");
      assert.equal(first.version, 2);
      await assert.rejects(
        store.db.$executeRaw`DELETE FROM hours_audit`,
        /permission denied|42501/i,
      );
    },
  );
  await choose(staff, lake).expect(404);
  await choose(owner, "bad").expect(400);
  await choose(owner, lake).expect(200);
  assert.equal((await get(await signIn("owner"))).body.selected, lake);
  assert.equal((await get(staff)).body.selected, null);
  await t.test("unscoped pooled connection has no visibility", async () => {
    for (const rows of await Promise.all([
      store.db.$queryRaw`SELECT * FROM branch`,
      store.db.$queryRaw`SELECT * FROM branch_access`,
      store.db.preference.findMany(),
    ]))
      assert.deepEqual(rows, []);
    await store.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal','demo:staff',true)`;
      assert.equal(
        (await tx.$queryRaw<unknown[]>`SELECT * FROM branch`).length,
        1,
      );
    });
  });
  await admin.query(
    "UPDATE branch_access SET revoked_at=now() WHERE principal='demo:owner' AND branch_id=$1",
    [lake],
  );
  assert.equal((await get(owner)).body.selected, null);
  await choose(owner, lake).expect(404);
  await t.test(
    "RLS rejects writes with a revoked but existing foreign key",
    async () => {
      await assert.rejects(
        store.db.$transaction(async (tx) => {
          await tx.$queryRaw`SELECT set_config('app.principal','demo:owner',true)`;
          await tx.$executeRaw`UPDATE preference SET branch_id=${lake}::uuid`;
        }),
        /row-level security|42501/i,
      );
    },
  );
  await t.test(
    "concurrent directory reads stay with their principal",
    async () => {
      const roles = ["staff", "student", "owner"] as const;
      await Promise.all(
        Array.from({ length: 12 }, async (_, i) => {
          const role = roles[i % roles.length];
          const { branches } = await store.directory("demo:" + role);
          assert.equal(branches.length, role === "student" ? 2 : 1);
          assert.ok(branches.every((b) => b.role === role));
        }),
      );
    },
  );
  await http.delete("/api/v1/demo").set("Authorization", staff).expect(200);
  await get(staff).expect(401);
});
