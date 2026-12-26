import { test } from "node:test";
import { randomUUID } from "node:crypto";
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
  await t.test(
    "overnight holds serialize, retry, expire and allow adjacency",
    async () => {
      const base = path + "/" + branches[0].id + "/seats";
      const add = (token: string, label: string) =>
        http.post(base).set("Authorization", token).send({ label });
      await add(staff, "A1").expect(403);
      const { id } = (await add(owner, "A1").expect(201)).body;
      await add(owner, "a1").expect(409);
      await add(owner, "A2").expect(201);
      const day = (offset: number) =>
        new Date(Date.now() + offset * 86400000).toISOString().slice(0, 10);
      const span = { start: day(3) + "T23:00", end: day(4) + "T02:00" };
      const list = (token: string) =>
        http.get(base).set("Authorization", token).query(span);
      await list(student).expect(403);
      await http
        .get(path + "/" + other.id + "/seats")
        .set("Authorization", owner)
        .query(span)
        .expect(404);
      await http
        .get(path + "/" + lake + "/seats")
        .set("Authorization", staff)
        .query(span)
        .expect(404);
      assert.equal((await list(staff).expect(200)).body.length, 2);
      const hold = (actor: string, key: string, body = span) =>
        http
          .post(base + "/" + id + "/holds")
          .set("Authorization", actor)
          .set("Idempotency-Key", key)
          .send(body);
      const keys = [randomUUID(), randomUUID()];
      await hold(student, randomUUID()).expect(403);
      await hold(owner, "not-a-key").expect(400);
      await hold(owner, randomUUID(), {
        ...span,
        start: "2027-02-29T23:00",
      }).expect(400);
      const users = [owner, staff];
      const responses = await Promise.all(
        users.map((u, i) => hold(u, keys[i])),
      );
      assert.deepEqual(responses.map((r) => r.status).sort(), [201, 409]);
      const winner = responses.findIndex((r) => r.status === 201);
      const stored = (
        await admin.query(
          "SELECT starts,ends,expires_at FROM reservation WHERE id=$1",
          [responses[winner].body.id],
        )
      ).rows[0];
      assert.equal(
        responses[winner].body.expiresAt,
        stored.expires_at.toISOString(),
      );
      assert.equal(stored.starts.toISOString(), day(3) + "T17:30:00.000Z");
      assert.equal(stored.ends.toISOString(), day(3) + "T20:30:00.000Z");
      const retry = () => hold(users[winner], keys[winner]).expect(201);
      assert.deepEqual((await retry()).body, responses[winner].body);
      await hold(users[winner], keys[winner], {
        ...span,
        end: day(4) + "T05:00",
      }).expect(409);
      await http
        .put(path + "/" + branches[0].id + "/hours")
        .set("Authorization", owner)
        .send({ version: 2, opens: "08:00", closes: "12:00" })
        .expect(409);
      assert.deepEqual(
        (await list(owner)).body.map(
          (s: { available: boolean }) => s.available,
        ),
        [false, true],
      );
      await hold(owner, randomUUID(), {
        start: day(4) + "T01:00",
        end: day(4) + "T03:00",
      }).expect(409);
      await hold(owner, randomUUID(), {
        start: span.end,
        end: day(4) + "T05:00",
      }).expect(201);
      await hold(owner, randomUUID(), {
        start: span.end,
        end: day(4) + "T07:00",
      }).expect(422);
      await admin.query(
        "UPDATE reservation SET expires_at=now()-interval '1 minute' WHERE id=$1",
        [responses[winner].body.id],
      );
      assert.equal((await retry()).body.status, "expired");
      await hold(staff, randomUUID()).expect(201);
    },
  );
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
