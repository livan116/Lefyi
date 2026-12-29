import { test } from "node:test";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { Client } from "pg";
import { randomUUID } from "node:crypto";
import { setTimeout as pause } from "node:timers/promises";
import assert from "node:assert/strict";
import request from "supertest";
import { local, applySchema } from "./local";
import { SandboxPayments } from "./sandbox-payments";
import { Students } from "./students";
import { Tickets } from "./tickets";
import sharp from "sharp";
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
  const { app, store, admin, close, testCluster } = await local();
  t.after(close);
  const http = request(app.getHttpServer());
  const path = "/api/v1/me/branches";
  const signIn = async (actor: string) =>
    "Bearer " +
    (await http.post("/api/v1/demo/" + actor).expect(201)).body.token;
  const get = (token: string) => http.get(path).set("Authorization", token);
  const waitForPdf = async (token: string, url: string) => {
    for (let attempt = 0; attempt < 10; attempt++) {
      const response = await http.get(url).set("Authorization", token);
      assert.equal(response.headers["cache-control"], "no-store");
      if (response.status === 200) {
        assert.match(response.headers["content-type"], /application\/pdf/);
        assert.ok(response.body.subarray(0, 5).equals(Buffer.from("%PDF-")));
        return response.body as Buffer;
      }
      assert.equal(response.status, 202);
      assert.equal(response.headers["retry-after"], "1");
      await pause(1000);
    }
    throw new Error("Receipt worker did not finish within 10 seconds");
  };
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
  await t.test("focus is private, resumable and excludes breaks", async () => {
    const branch = branches[0].id,
      url = path + "/" + branch + "/focus";
    const view = (token: string) => http.get(url).set("Authorization", token);
    const send = (data: object, key = randomUUID()) =>
      http
        .post(url)
        .set("Authorization", student)
        .set("Idempotency-Key", key)
        .send(data);
    await view(owner).expect(403);
    await view(staff).expect(403);
    assert.equal((await view(student).expect(200)).body.revision, 0);
    await send({
      action: "settings",
      revision: 0,
      exam: "2030-02-29",
      goal: 30,
    }).expect(400);
    await send({
      action: "settings",
      revision: 0,
      exam: "2030-02-28",
      goal: 30,
    }).expect(201);
    const begin = { action: "start", revision: 1, subject: "Physics" },
      key = randomUUID();
    const race = await Promise.all([send(begin, key), send(begin, key)]);
    assert.deepEqual(
      race.map((r) => r.status),
      [201, 201],
    );
    await send({ ...begin, subject: "Math" }, key).expect(409);
    await send(begin).expect(409);
    await admin.query(
      "UPDATE focus_event SET at_time=now()-interval '12 minutes' WHERE branch_id=$1 AND action='start'",
      [branch],
    );
    await send({ action: "pause", revision: 2 }).expect(201);
    await admin.query(
      "UPDATE focus_event SET at_time=now()-interval '2 minutes' WHERE branch_id=$1 AND action='pause'",
      [branch],
    );
    const paused = (await view(student).expect(200)).body;
    assert.equal(paused.state, "paused");
    assert.ok(
      paused.elapsed >= 599 && paused.elapsed < 605 && paused.breaks >= 119,
    );
    assert.equal(paused.goal, 30);
    await send({ action: "resume", revision: 3 }).expect(201);
    const done = (await send({ action: "stop", revision: 4 }).expect(201)).body;
    assert.equal(done.state, "idle");
    assert.equal(done.days[0].subject, "Physics");
    assert.ok(
      done.days.reduce(
        (n: number, d: { seconds: number }) => n + d.seconds,
        0,
      ) >= 598,
    );
    assert.equal(
      (
        await http
          .get(path + "/" + other.id + "/focus")
          .set("Authorization", student)
          .expect(200)
      ).body.days.length,
      0,
    );
    assert.deepEqual(await store.db.$queryRaw`SELECT * FROM focus_event`, []);
  });
  await t.test(
    "locker allocation is scoped, exclusive, and refundable once",
    async () => {
      const branch = branches[0].id;
      const url = path + "/" + branch + "/lockers";
      const send = (token: string, body: object, key = randomUUID()) =>
        http
          .post(url)
          .set("Authorization", token)
          .set("Idempotency-Key", key)
          .send(body);
      const add = { action: "add", label: "L-01", rent: 2500, deposit: 10000 };
      await send(staff, add).expect(403);
      await send(owner, { ...add, rent: -1 }).expect(400);
      const id = (await send(owner, add).expect(201)).body.id;
      const day = (n: number) =>
        new Date(Date.now() + 86400000 * n).toISOString().slice(0, 10);
      const dates = { start: day(2), finish: day(9) };
      const list = (view: string, token = student) =>
        http
          .get(url)
          .set("Authorization", token)
          .query({ ...dates, view });
      await http
        .get(path + "/" + other.id + "/lockers")
        .set("Authorization", owner)
        .query({ ...dates, view: "inventory" })
        .expect(404);
      const req = { action: "request", id, ...dates };
      await send(student, { ...req, start: "2026-02-31" }).expect(400);
      const key = randomUUID();
      const booking = (await send(student, req, key).expect(201)).body.id;
      await send(student, req, key).expect(201, { id: booking });
      await send(student, { ...req, finish: day(10) }, key).expect(409);
      await send(student, req).expect(409);
      const act = (action: string) => ({ action, id: booking });
      await send(student, act("approve")).expect(403);
      const race = await Promise.all([
        send(owner, act("approve")),
        send(staff, act("approve")),
      ]);
      assert.deepEqual(race.map((r) => r.status).sort(), [201, 409]);
      const inventory = (await list("inventory").expect(200)).body.items[0];
      assert.equal(inventory.available, false);
      assert.equal(inventory.name, undefined);
      await send(student, { ...req, start: day(9), finish: day(10) }).expect(
        409,
      );
      const adjacent = (
        await send(student, { ...req, start: day(10), finish: day(11) }).expect(
          201,
        )
      ).body.id;
      await send(student, { action: "cancel", id: adjacent }).expect(201);
      await send(staff, act("collect")).expect(403);
      await send(owner, act("collect")).expect(201);
      await send(owner, act("refund")).expect(409);
      await send(staff, act("release")).expect(201);
      assert.equal((await list("inventory")).body.items[0].available, true);
      const refund = randomUUID();
      await send(owner, act("refund"), refund).expect(201);
      await send(owner, act("refund"), refund).expect(201);
      await send(owner, act("refund")).expect(409);
      assert.equal(
        (await list("requests")).body.items.find(
          (r: { id: string }) => r.id === booking,
        ).refunded,
        true,
      );
      await assert.rejects(store.db.$queryRaw`SELECT * FROM locker_booking`);
    },
  );
  await t.test(
    "service tickets protect reporters and serialize competing staff actions",
    async () => {
      const branch = branches[0].id;
      const url = (id = branch) => path + "/" + id + "/tickets";
      const report = {
        category: "wifi",
        detail: "Reading room router is offline",
      };
      const create = (
        token: string,
        key = randomUUID(),
        data: object = report,
        scope = branch,
      ) =>
        http
          .post(url(scope))
          .set("Authorization", token)
          .set("Idempotency-Key", key)
          .send(data);
      const list = (token: string, query: object = {}, scope = branch) =>
        http.get(url(scope)).set("Authorization", token).query(query);
      await create(owner).expect(403);
      await create(student, randomUUID(), report, other.id).expect(409);
      await create(student, randomUUID(), {
        ...report,
        reporter: "other",
      }).expect(400);
      await create(student, randomUUID(), { ...report, detail: "  " }).expect(
        400,
      );
      const key = randomUUID();
      const [a, b] = await Promise.all([
        create(student, key).expect(201),
        create(student, key).expect(201),
      ]);
      assert.deepEqual(a.body, b.body);
      await create(student, key, { ...report, category: "noise" }).expect(409);
      const id = a.body.id;
      const change = (
        token: string,
        action: string,
        version: number,
        nonce = randomUUID(),
        scope = branch,
      ) =>
        http
          .post(url(scope) + "/" + id + "/actions")
          .set("Authorization", token)
          .set("Idempotency-Key", nonce)
          .send({
            action,
            version,
            ...(action === "resolve" ? { resolution: "Replaced router" } : {}),
          });
      const queue = await list(staff)
        .expect(200)
        .expect("Cache-Control", "no-store");
      assert.equal(queue.body.items[0].detail, report.detail);
      assert.doesNotMatch(
        queue.text,
        /principal|demo:|phone|reporter|assignee/,
      );
      assert.equal((await list(owner, {}, lake).expect(200)).body.count, 0);
      await list(owner, { after: id }, lake).expect(404);
      await change(owner, "claim", 1, randomUUID(), lake).expect(409);
      await change(student, "claim", 1).expect(403);
      await change(student, "confirm", 1).expect(409);
      const race = await Promise.all([
        change(staff, "claim", 1),
        change(owner, "claim", 1),
      ]);
      assert.deepEqual(race.map((r) => r.status).sort(), [200, 409]);
      const winner = race[0].status === 200 ? staff : owner;
      await change(winner === staff ? owner : staff, "resolve", 2).expect(409);
      await change(owner, "release", 2).expect(200);
      await change(staff, "claim", 3).expect(200);
      const fix = randomUUID();
      await change(staff, "resolve", 4, fix).expect(200);
      await change(staff, "resolve", 4, fix).expect(200);
      assert.equal(
        (await list(student).expect(200)).body.items[0].resolution,
        "Replaced router",
      );
      await change(owner, "confirm", 5).expect(403);
      await change(student, "reopen", 5).expect(200);
      await change(owner, "claim", 6).expect(200);
      await change(owner, "resolve", 7).expect(200);
      await change(student, "confirm", 8).expect(200);
      assert.equal((await list(student).expect(200)).body.count, 0);
      assert.equal(
        (await list(student, { status: "closed" }).expect(200)).body.items[0]
          .version,
        9,
      );
      assert.equal(
        (
          await admin.query(
            "SELECT 1 FROM ticket_activity WHERE ticket_id=$1",
            [id],
          )
        ).rowCount,
        9,
      );
      await admin.query("BEGIN");
      try {
        await admin.query(
          "SELECT set_config('app.principal','demo:owner',true),set_config('app.request_id',gen_random_uuid()::text,true)",
        );
        await admin.query(
          "UPDATE student_profile SET linked_principal=NULL WHERE branch_id=$1 AND code='DEMO-001'",
          [branch],
        );
        await admin.query("SET LOCAL ROLE lefyi_app");
        await admin.query(
          "SELECT set_config('app.principal','demo:student',true)",
        );
        assert.equal(
          (await admin.query("SELECT id FROM service_ticket")).rowCount,
          0,
        );
      } finally {
        await admin.query("ROLLBACK");
      }
      for (let i = 0; i < 26; i++)
        await create(student, randomUUID(), {
          ...report,
          detail: "Router " + i,
        }).expect(201);
      const first = (await list(staff).expect(200)).body;
      assert.equal(first.items.length, 25);
      assert.equal(first.count, 26);
      const last = (await list(staff, { after: first.next }).expect(200)).body;
      assert.equal(last.items.length, 1);
      assert.equal(last.next, null);
      assert.equal(last.items[0].detail, "Router 25");
      const work = first.items[0].id;
      const photoUrl = url() + "/" + work + "/photo";
      const bytes = await sharp({
        create: { width: 12, height: 12, channels: 3, background: "red" },
      })
        .png()
        .toBuffer();
      await http
        .put(photoUrl)
        .set("Authorization", staff)
        .set("Content-Type", "image/png")
        .send(bytes)
        .expect(403);
      await http
        .put(photoUrl)
        .set("Authorization", student)
        .set("Content-Type", "image/jpeg")
        .send(bytes)
        .expect(400);
      const upload = { bytes, mime: "image/png" };
      await assert.rejects(
        new Tickets(store.db, async () => {
          throw Error("scanner unavailable");
        }).photo("demo:student", branch, work, upload),
        /Service Unavailable/i,
      );
      await http.get(photoUrl).set("Authorization", owner).expect(404);
      const photos = new Tickets(store.db, async (input) => {
        assert.deepEqual(input, bytes);
      });
      await photos.photo("demo:student", branch, work, upload);
      await photos.photo("demo:student", branch, work, upload);
      await http
        .get(photoUrl.replace(branch, lake))
        .set("Authorization", owner)
        .expect(404);
      const jpeg = await http
        .get(photoUrl)
        .set("Authorization", staff)
        .expect(200)
        .expect("Content-Type", "image/jpeg")
        .expect("Cache-Control", "no-store");
      assert.equal((await sharp(jpeg.body).metadata()).format, "jpeg");
      const action = (token: string, body: object, nonce = randomUUID()) =>
        http
          .post(url() + "/" + work + "/actions")
          .set("Authorization", token)
          .set("Idempotency-Key", nonce)
          .send(body);
      await action(staff, { action: "claim", version: 1 }).expect(200);
      const start = { action: "start", urgent: true, version: 2 };
      await action(owner, start).expect(409);
      const startKey = randomUUID();
      await action(staff, start, startKey).expect(200);
      await action(staff, start, startKey).expect(200);
      await admin.query(
        "UPDATE service_ticket SET created_at=now()-interval '5 hours' WHERE id=$1",
        [work],
      );
      const overdue = (await list(owner, { status: "overdue" }).expect(200))
        .body;
      assert.equal(overdue.count, 1);
      assert.equal(overdue.items[0].hasPhoto, true);
      assert.equal(overdue.items[0].urgent, true);
      assert.ok(overdue.items[0].startedAt);
      assert.equal(
        (await list(owner, { status: "maintenance" }).expect(200)).body.count,
        26,
      );
      await action(staff, {
        action: "resolve",
        version: 3,
        resolution: "Restored connection",
      }).expect(200);
      assert.equal(
        (await list(owner, { status: "maintenance" }).expect(200)).body.count,
        25,
      );
      assert.equal(
        (await list(owner, { status: "overdue" }).expect(200)).body.count,
        0,
      );
    },
  );
  await t.test(
    "directory pagination keeps stable code order and filters archived records",
    async () => {
      const students = new Students(store.db);
      for (let i = 25; i >= 0; i--) {
        await students.create("demo:owner", lake, randomUUID(), randomUUID(), {
          code: "B-" + String(i).padStart(2, "0"),
          name: "Paging Example",
        });
      }
      const first = await students.search("demo:owner", lake, randomUUID(), {
        query: "Paging",
      });
      assert.equal(first.items.length, 25);
      assert.equal(first.next, "B-24");
      const second = await students.search("demo:owner", lake, randomUUID(), {
        after: first.next,
      });
      assert.deepEqual(
        second.items.map((item) => item.code),
        ["B-25"],
      );
      assert.equal(second.next, null);
      await assert.rejects(
        students.search("demo:staff", lake, randomUUID(), {}),
        /Not Found/,
      );
    },
  );
  await t.test(
    "student directory enforces branch, self access, replay, version and audit",
    async () => {
      const base = (branch: string) => path + "/" + branch + "/students";
      const central = base(branches[0].id);
      const search = (token: string, body: object = {}, route = central) =>
        http
          .post(route + "/search")
          .set("Authorization", token)
          .send(body);
      const mine = (branch: string) =>
        http.get(base(branch) + "/mine").set("Authorization", student);
      const input = { name: "Test Learner", code: "s-001", phone: null };
      const key = randomUUID();
      const create = (token: string, data: object = input, k: string = key) =>
        http
          .post(central)
          .set("Authorization", token)
          .set("Idempotency-Key", k)
          .send(data);
      await search(staff, {}, base(lake)).expect(404);
      await search(owner, {}, base(other.id)).expect(404);
      await search(student).expect(403);
      await create(student).expect(403);
      await create(staff, { ...input, linkedPrincipal: "demo:student" }).expect(
        400,
      );
      await create(staff, { ...input, phone: "invalid" }).expect(400);
      const [a, b] = await Promise.all([
        create(staff).expect(201),
        create(staff).expect(201),
      ]);
      assert.deepEqual(a.body, b.body);
      assert.equal(a.body.code, "S-001");
      await create(staff, { ...input, name: "Changed" }).expect(409);
      await create(owner, input, randomUUID()).expect(409);
      assert.deepEqual(
        (await search(owner, { query: "learner" }).expect(200)).body.items,
        [a.body],
      );
      assert.equal((await search(owner, { query: "%" })).body.items.length, 0);
      assert.equal(
        (await mine(branches[0].id).expect(200)).body.profile.code,
        "DEMO-001",
      );
      assert.equal((await mine(other.id).expect(200)).body.profile, null);
      await store.db.$transaction(async (tx) => {
        await tx.$queryRaw`SELECT set_config('app.principal','demo:student',true)`;
        assert.deepEqual(await tx.$queryRaw`SELECT code FROM student_profile`, [
          { code: "DEMO-001" },
        ]);
      });
      const update = (token: string, data: object, route = central) =>
        http
          .put(route + "/" + a.body.id)
          .set("Authorization", token)
          .send(data);
      const change = {
        name: "Edited Learner",
        phone: null,
        version: 1,
        archived: false,
      };
      await update(student, change).expect(403);
      await update(owner, change, base(lake)).expect(404);
      await update(staff, change).expect(200);
      await update(owner, change).expect(409);
      await update(owner, { ...change, archived: true, version: 2 }).expect(
        200,
      );
      assert.equal(
        (await search(staff, { query: "S-001" })).body.items.length,
        0,
      );
      assert.equal(
        (await search(staff, { archived: true })).body.items[0].version,
        3,
      );
      await update(staff, { ...change, version: 3 }).expect(200);
      const audit = await admin.query(
        "SELECT action FROM student_audit WHERE student_id=$1 ORDER BY version",
        [a.body.id],
      );
      assert.deepEqual(
        audit.rows.map((r) => r.action),
        ["created", "updated", "archived", "restored"],
      );
      await assert.rejects(
        store.db.$executeRaw`DELETE FROM student_audit`,
        /permission denied|42501/i,
      );
    },
  );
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
    async (t) => {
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
      await t.test(
        "seat placement serializes collisions and keeps the latest authorized revision",
        async () => {
          const seats = (await list(owner)).body;
          const layout = {
            floor: "Ground",
            room: "East",
            row: 2,
            column: 3,
            version: 0,
            attributes: ["Socket", "Window"],
          };
          const keys = [randomUUID(), randomUUID()];
          const save = (
            i: number,
            token = owner,
            data = layout,
            key = keys[i],
            url = base,
          ) =>
            http
              .post(url + "/" + seats[i].id + "/layout")
              .set("Authorization", token)
              .set("Idempotency-Key", key)
              .send(data);
          await save(0, staff).expect(403);
          await save(0, student).expect(403);
          await save(
            0,
            owner,
            layout,
            keys[0],
            path + "/" + lake + "/seats",
          ).expect(404);
          await save(0, owner, { ...layout, column: 31 }).expect(400);
          await save(0, owner, { ...layout, attributes: ["unknown"] }).expect(
            400,
          );
          const race = await Promise.all([save(0), save(1)]);
          assert.deepEqual(race.map((r) => r.status).sort(), [201, 409]);
          const won = race.findIndex((r) => r.status === 201);
          assert.equal((await save(won).expect(201)).body.version, 1);
          await save(won, owner, { ...layout, row: 3 }).expect(409);
          await save(won, owner, layout, randomUUID()).expect(409);
          await save(1 - won, owner, { ...layout, room: "east" }).expect(409);
          await save(
            won,
            owner,
            { ...layout, row: 3, version: 1 },
            randomUUID(),
          ).expect(201);
          await save(1 - won, owner, { ...layout, attributes: [] }).expect(201);
          const seen = (await list(staff).expect(200)).body;
          assert.deepEqual(seen[won].layout, { ...layout, row: 3, version: 2 });
          assert.equal(seen[1 - won].available, true);
        },
      );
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
      const replacement = await hold(staff, randomUUID()).expect(201);
      const release = (token: string, target: string) =>
        http
          .delete(base + "/" + id + "/intervals/" + target)
          .set("Authorization", token);
      const block = (token: string, key = randomUUID(), reason = "repair") =>
        http
          .post(base + "/" + id + "/maintenance")
          .set("Authorization", token)
          .set("Idempotency-Key", key)
          .send({ ...span, reason });
      await block(staff).expect(403);
      await block(owner).expect(409);
      await release(student, replacement.body.id).expect(403);
      await release(staff, replacement.body.id).expect(204);
      await release(staff, replacement.body.id).expect(204);
      const blockKey = randomUUID();
      const [one, two] = await Promise.all([
        block(owner, blockKey).expect(201),
        block(owner, blockKey).expect(201),
      ]);
      assert.deepEqual(one.body, two.body);
      await block(owner, blockKey, "cleaning").expect(409);
      await hold(owner, blockKey).expect(409);
      await hold(staff, randomUUID()).expect(409);
      const blocked = (await list(owner).expect(200)).body[0];
      assert.equal(blocked.reason, "repair");
      assert.equal(blocked.releaseId, one.body.id);
      assert.equal((await list(staff).expect(200)).body[0].releaseId, null);
      await release(staff, one.body.id).expect(409);
      await release(owner, one.body.id).expect(204);
      assert.equal((await list(owner).expect(200)).body[0].available, true);
      assert.equal(
        (
          await http
            .get(base)
            .query({ ...span, after: "A1" })
            .set("Authorization", owner)
            .expect(200)
        ).body[0].label,
        "A2",
      );
      await hold(staff, randomUUID()).expect(201);
    },
  );
  await choose(owner, "bad").expect(400);
  await t.test(
    "fixed admissions allocate all seven nights atomically and expose only own membership",
    async () => {
      const base = path + "/" + branches[0].id + "/students";
      const students = (
        await http
          .post(base + "/search")
          .set("Authorization", owner)
          .send({})
          .expect(200)
      ).body.items;
      const linked = students.find(
        (s: { code: string }) => s.code === "DEMO-001",
      );
      const second = students.find((s: { code: string }) => s.code === "S-001");
      const date = (n: number) =>
        new Date(Date.now() + n * 86400000).toISOString().slice(0, 10);
      const options = () =>
        http
          .get(base + "/weekly-seats")
          .query({ start: date(30) })
          .set("Authorization", owner)
          .expect(200);
      const { items, branchVersion } = (await options()).body;
      assert.equal(items.length, 2);
      const input = { start: date(30), seatId: items[0].id, branchVersion };
      const save = (token: string, id: string, key: string, data = input) =>
        http
          .post(base + "/" + id + "/memberships")
          .set("Authorization", token)
          .set("Idempotency-Key", key)
          .send(data);
      const history = (id: string) =>
        http
          .get(base + "/" + id + "/memberships")
          .set("Authorization", student);
      await save(staff, linked.id, randomUUID()).expect(403);
      await save(student, linked.id, randomUUID()).expect(403);
      await save(owner, linked.id, randomUUID(), {
        ...input,
        branchVersion: 1,
      }).expect(409);
      const key = randomUUID();
      const first = await save(owner, linked.id, key).expect(201);
      assert.equal(first.body.endExclusive, date(37));
      assert.equal(first.body.pricePaise, 0);
      assert.deepEqual(
        (await save(owner, linked.id, key).expect(201)).body,
        first.body,
      );
      assert.deepEqual((await history(linked.id).expect(200)).body, [
        { ...first.body, renewalRequest: null, renewalCheckout: null },
      ]);
      const requestUrl =
        base +
        "/" +
        linked.id +
        "/memberships/" +
        first.body.id +
        "/renewal-request";
      const change = (state: string) =>
        http.put(requestUrl).set("Authorization", student).send({ state });
      await change("pending").expect(200);
      await change("withdrawn").expect(200);
      await change("withdrawn").expect(200);
      await change("pending").expect(409);
      await http
        .post(
          base +
            "/" +
            linked.id +
            "/memberships/" +
            first.body.id +
            "/renewals",
        )
        .set("Authorization", owner)
        .set("Idempotency-Key", randomUUID())
        .send({ branchVersion, allowCredit: false, approveRequest: true })
        .expect(409);
      await history(second.id).expect(404);
      await save(owner, second.id, randomUUID(), {
        ...input,
        start: date(25),
      }).expect(409);
      assert.equal((await options()).body.items.length, 1);
      const rows = await admin.query(
        "SELECT starts,ends FROM reservation WHERE status='reserved' ORDER BY starts",
      );
      assert.equal(rows.rowCount, 7);
      const fixed = (
        await admin.query(
          "SELECT id,seat_id FROM reservation WHERE membership_id=$1 LIMIT 1",
          [first.body.id],
        )
      ).rows[0];
      const seatUrl = path + "/" + branches[0].id + "/seats/" + fixed.seat_id;
      await http
        .delete(seatUrl + "/intervals/" + fixed.id)
        .set("Authorization", owner)
        .expect(409);
      await http
        .post(seatUrl + "/maintenance")
        .set("Authorization", owner)
        .set("Idempotency-Key", randomUUID())
        .send({
          start: date(30) + "T23:00",
          end: date(31) + "T02:00",
          reason: "repair",
        })
        .expect(409);
      assert.equal(
        rows.rows[6].ends.toISOString(),
        date(37) + "T00:30:00.000Z",
      );
      assert.equal(
        (
          await admin.query(
            "SELECT count(*)::int AS total FROM fixed_membership",
          )
        ).rows[0].total,
        1,
      );
      await http
        .put(base + "/" + linked.id)
        .set("Authorization", owner)
        .send({ name: linked.name, phone: null, version: 1, archived: true })
        .expect(409);
      const shared = { ...input, seatId: items[1].id, start: date(60) };
      const race = await Promise.all(
        [linked, second].map((s) => save(owner, s.id, randomUUID(), shared)),
      );
      assert.deepEqual(race.map((r) => r.status).sort(), [201, 409]);
    },
  );
  await choose(owner, lake).expect(200);
  await t.test(
    "attendance requires current allocation, prevents duplicates and keeps history private",
    async (t) => {
      const base = path + "/" + branches[0].id + "/students";
      const linked = (
        await http
          .get(base + "/mine")
          .set("Authorization", student)
          .expect(200)
      ).body.profile;
      const url = base + "/" + linked.id + "/attendance";
      const getVisits = (token: string) =>
        http.get(url).set("Authorization", token).expect(200);
      const enter = (actor: string, key: string) =>
        http
          .post(url + "/check-in")
          .set("Authorization", actor)
          .set("Idempotency-Key", key);
      await enter(staff, randomUUID()).expect(409);
      await enter(student, randomUUID()).expect(403);
      await admin.query(
        `WITH fixture AS (
      INSERT INTO fixed_membership(organization_id,branch_id,student_id,seat_id,seat_label,plan_version,price_paise,first_day,end_exclusive,opens,closes,zone,actor,request_key,request_id)
      SELECT organization_id,branch_id,student_id,seat_id,seat_label,plan_version,price_paise,
      (now() AT TIME ZONE zone)::date-1,(now() AT TIME ZONE zone)::date+6,
      ((now()-interval '15 minutes') AT TIME ZONE zone)::time,((now()+interval '15 minutes') AT TIME ZONE zone)::time,
      zone,actor,gen_random_uuid(),gen_random_uuid() FROM fixed_membership WHERE student_id=$1 ORDER BY first_day LIMIT 1 RETURNING *
    ) INSERT INTO reservation(organization_id,branch_id,seat_id,membership_id,actor,request_key,starts,ends,status,expires_at)
    SELECT organization_id,branch_id,seat_id,id,actor,gen_random_uuid(),now()-interval '15 minutes',now()+interval '15 minutes','reserved',NULL FROM fixture`,
        [linked.id],
      );
      const keys = [randomUUID(), randomUUID()];
      const responses = await Promise.all(keys.map((k) => enter(staff, k)));
      assert.deepEqual(responses.map((r) => r.status).sort(), [200, 409]);
      const index = responses.findIndex((r) => r.status === 200);
      const { visits } = responses[index].body;
      assert.equal(visits.length, 1);
      assert.equal(visits[0].checkedOut, null);
      assert.deepEqual(
        (await enter(staff, keys[index]).expect(200)).body.visits,
        visits,
      );
      assert.deepEqual((await getVisits(student)).body.visits, visits);
      const leave = (key: string) =>
        http
          .post(url + "/" + visits[0].id + "/check-out")
          .set("Authorization", owner)
          .set("Idempotency-Key", key);
      const exitKey = randomUUID();
      const dashboard = (token: string, branch = branches[0].id) =>
        http
          .get(path + "/" + branch + "/dashboard")
          .set("Authorization", token);
      await dashboard(student).expect(404);
      await dashboard(staff, lake).expect(404);
      await dashboard(owner, other.id).expect(404);
      const compare = (token: string, id = branches[0].id) =>
        http.get(path + "/" + id + "/comparison").set("Authorization", token);
      await compare(staff).expect(404);
      await compare(student).expect(404);
      await compare(owner, other.id).expect(404);
      const comparison = await compare(owner)
        .expect(200)
        .expect("Cache-Control", "no-store");
      assert.deepEqual(
        comparison.body.map((branch: { branchId: string }) => branch.branchId),
        [branches[0].id, lake],
      );
      assert.equal(comparison.body[0].present, 1);
      assert.equal(comparison.body[1].present, 0);
      assert.deepEqual(
        comparison.body[0].finances,
        (await dashboard(owner).expect(200)).body.finances,
      );
      assert.doesNotMatch(comparison.text, /demo:|principal|phone/);
      const snapshot = (await dashboard(staff).expect(200)).body;
      assert.deepEqual(
        { ...snapshot, updated: undefined },
        {
          updated: undefined,
          seats: 2,
          reserved: 1,
          present: 1,
          entries: 1,
          active: 1,
          admissions: { fresh: 0, due: 0, waiting: 0 },
        },
      );
      assert.equal((await dashboard(owner, lake)).body.present, 0);
      const closed = await leave(exitKey).expect(200);
      const after = (await dashboard(owner).expect(200)).body;
      assert.equal(after.present, 0);
      assert.equal(after.reserved, 1);
      assert.equal(after.entries, 1);
      assert.ok(closed.body.visits[0].checkedOut);
      assert.deepEqual((await leave(exitKey).expect(200)).body, closed.body);
      await leave(randomUUID()).expect(409);
      assert.equal((await getVisits(student)).body.eligibleSeat, null);
      await t.test(
        "departure corrections preserve the recorded time and require an owner decision",
        async () => {
          const original = closed.body.visits[0];
          await admin.query(
            "UPDATE attendance_session SET checked_in=checked_in-interval '10 minutes' WHERE id=$1",
            [original.id],
          );
          const proposed = new Date(
            Date.parse(original.checkedOut) - 300000,
          ).toISOString();
          const submit = (token: string, body: object) =>
            http
              .post(url + "/" + original.id + "/correction")
              .set("Authorization", token)
              .send(body);
          await submit(student, { proposed: "not a date" }).expect(400);
          await submit(student, {
            proposed: new Date(Date.now() + 86400000).toISOString(),
          }).expect(409);
          await submit(staff, { proposed }).expect(403);
          await submit(student, { proposed }).expect(200);
          await submit(student, { proposed }).expect(409);
          await submit(student, { decision: "approved" }).expect(403);
          await submit(staff, { decision: "approved" }).expect(403);
          const pending = (await getVisits(owner)).body.visits[0];
          assert.equal(pending.proposed, proposed);
          assert.equal(pending.decision, null);
          const race = await Promise.all(
            ["approved", "rejected"].map((decision) =>
              submit(owner, { decision }),
            ),
          );
          assert.deepEqual(race.map((r) => r.status).sort(), [200, 409]);
          const reviewed = (await getVisits(student)).body.visits[0];
          assert.equal(reviewed.checkedOut, original.checkedOut);
          assert.equal(
            reviewed.decision,
            race[0].status === 200 ? "approved" : "rejected",
          );
        },
      );
      await t.test(
        "missed checkout requires a staff reason and separate owner approval",
        async () => {
          const v = (await enter(staff, randomUUID()).expect(200)).body
            .visits[0];
          const checkout = await http
            .post(url + "/" + v.id + "/check-out")
            .set("Authorization", staff)
            .set("Idempotency-Key", randomUUID())
            .expect(200);
          const recorded = checkout.body.visits[0].checkedOut;
          await admin.query(
            "UPDATE attendance_session SET checked_in=checked_out-interval '20 minutes' WHERE id=$1",
            [v.id],
          );
          const proposed = new Date(
            Date.parse(recorded) - 600000,
          ).toISOString();
          const submit = (token: string, body: object) =>
            http
              .post(url + "/" + v.id + "/correction")
              .set("Authorization", token)
              .send(body);
          const body = { proposed, reason: "missed_checkout" };
          await submit(staff, body).expect(409);
          await admin.query(
            "UPDATE attendance_session SET scheduled_end=checked_out-interval '5 minutes' WHERE id=$1",
            [v.id],
          );
          await submit(staff, { proposed, reason: "invalid" }).expect(400);
          await submit(student, body).expect(403);
          await submit(owner, body).expect(403);
          await submit(staff, body).expect(200);
          await submit(staff, { decision: "approved" }).expect(403);
          const byId = (row: { id: string }) => row.id === v.id;
          const pending = (await getVisits(owner)).body.visits.find(byId);
          assert.equal(pending.reason, body.reason);
          assert.equal(pending.needsReview, true);
          await submit(owner, { decision: "approved" }).expect(200);
          const reviewed = (await getVisits(student)).body.visits.find(byId);
          assert.equal(reviewed.checkedOut, recorded);
          assert.equal(reviewed.needsReview, false);
          assert.equal(reviewed.proposed, proposed);
        },
      );
      await t.test(
        "QR proof expires, rotates and can only check in once",
        async () => {
          const issue = (token = student) =>
            http.post(url + "/proof").set("Authorization", token);
          const scan = (code: string, key = randomUUID()) =>
            http
              .post(url + "/scan")
              .set("Authorization", staff)
              .set("Idempotency-Key", key)
              .send({ code });
          await issue(staff).expect(409);
          const stale = (await issue().expect(201)).body.code;
          await admin.query(
            "UPDATE checkin_proof SET expires_at=now()-interval '1 second' WHERE student_id=$1",
            [linked.id],
          );
          await scan(stale).expect(409);
          const old = (await issue().expect(201)).body.code;
          const code = (await issue().expect(201)).body.code;
          assert.match(code, /^[A-Za-z0-9_-]{43}$/);
          await scan(old).expect(409);
          const keys = [randomUUID(), randomUUID()];
          const race = await Promise.all(keys.map((k) => scan(code, k)));
          assert.deepEqual(race.map((r) => r.status).sort(), [200, 409]);
          const index = race.findIndex((r) => r.status === 200);
          const latest = (await scan(code, keys[index]).expect(200)).body
            .visits[0];
          assert.equal(latest.entryMethod, "qr");
          await issue().expect(409);
          await http
            .post(url + "/" + latest.id + "/check-out")
            .set("Authorization", staff)
            .set("Idempotency-Key", randomUUID())
            .expect(200);
          await scan(code).expect(409);
          await assert.rejects(
            store.db.$queryRaw`SELECT * FROM checkin_proof`,
            /42501|permission denied/i,
          );
        },
      );
    },
  );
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
  await t.test(
    "named shift plans enforce opening windows and reserve every day",
    async (t) => {
      const root = path + "/" + branches[0].id + "/students";
      const url = root + "/plans";
      const key = randomUUID();
      const version = (await get(owner)).body.branches[0].version;
      const plan = {
        name: "Night",
        pricePaise: 49905,
        days: 3,
        opens: "23:30",
        closes: "02:00",
        version,
      };
      const create = (token: string, body = plan) =>
        http
          .post(url)
          .set("Authorization", token)
          .set("Idempotency-Key", key)
          .send(body);
      await create(staff).expect(403);
      await create(student).expect(403);
      await create(owner, { ...plan, closes: "07:00" }).expect(422);
      await create(owner, { ...plan, days: 366 }).expect(400);
      for (const pricePaise of [-1, 0.5, 100000000])
        await create(owner, { ...plan, pricePaise }).expect(400);
      const saved = (await create(owner).expect(201)).body;
      assert.deepEqual((await create(owner).expect(201)).body, saved);
      await create(owner, { ...plan, days: 5 }).expect(409);
      await create(owner, { ...plan, pricePaise: 0 }).expect(409);
      assert.deepEqual(
        (await http.get(url).set("Authorization", staff).expect(200)).body,
        [saved],
      );
      const date = (n: number) =>
        new Date(Date.now() + n * 86400000).toISOString().slice(0, 10);
      const start = date(100);
      const options = (planId: string) =>
        http
          .get(root + "/weekly-seats")
          .query({ start, planId })
          .set("Authorization", owner);
      await options(randomUUID()).expect(409);
      const seats = (await options(saved.id).expect(200)).body.items;
      const profile = (
        await http
          .get(root + "/mine")
          .set("Authorization", student)
          .expect(200)
      ).body.profile;
      const book = (start: string) =>
        http
          .post(root + "/" + profile.id + "/memberships")
          .set("Authorization", owner)
          .set("Idempotency-Key", randomUUID())
          .send({
            planId: saved.id,
            start,
            seatId: seats[0].id,
            branchVersion: version,
          });
      const record = (await book(start).expect(201)).body;
      assert.equal(record.planName, "Night");
      assert.equal(record.invoiceNumber, "H-" + record.id);
      assert.equal(record.currency, "INR");
      assert.equal(record.pricePaise, 49905);
      await t.test(
        "cash receipts are private, append only and serialized against the current due",
        async (t) => {
          const endpoint =
            root + "/" + profile.id + "/memberships/" + record.id + "/invoice";
          const view = (token: string, route = endpoint) =>
            http.get(route).set("Authorization", token);
          const cash = (
            token: string,
            amountPaise: number,
            expectedPaise = 49905,
            key = randomUUID(),
          ) =>
            http
              .post(endpoint + "/cash")
              .set("Authorization", token)
              .set("Idempotency-Key", key)
              .send({ amountPaise, expectedPaise });
          await view(owner, endpoint.replace(branches[0].id, lake)).expect(404);
          await view(
            student,
            endpoint.replace(profile.id, randomUUID()),
          ).expect(404);
          assert.equal((await view(student).expect(200)).body.status, "unpaid");
          await cash(student, 500).expect(403);
          await cash(staff, 1.5).expect(400);
          await cash(staff, 0).expect(400);
          await cash(owner, 50000).expect(409);
          const key = randomUUID();
          const pair = await Promise.all([
            cash(staff, 9905, 49905, key).expect(200),
            cash(staff, 9905, 49905, key).expect(200),
          ]);
          assert.deepEqual(pair[0].body, pair[1].body);
          assert.equal(pair[0].body.status, "partial");
          assert.equal(pair[0].body.duePaise, 40000);
          const file = endpoint + "/receipts/" + pair[0].body.receiptId;
          const copy = await view(student, file)
            .expect(200)
            .expect("Content-Type", /text\/plain/)
            .expect("Cache-Control", "no-store");
          assert.match(copy.text, /Cash received INR 99\.05/);
          assert.match(copy.text, /Balance at issue INR 400\.00/);
          await t.test(
            "PDF worker stores one private download for concurrent payment retries",
            async () => {
              const url = file + "?format=pdf";
              await view(student, file + "?format=html").expect(400);
              await view(staff, url.replace(branches[0].id, lake)).expect(404);
              await view(student, url.replace(profile.id, randomUUID())).expect(
                404,
              );
              const pdf = await waitForPdf(student, url);
              assert.deepEqual((await view(owner, url).expect(200)).body, pdf);
              const documents = await admin.query(
                "SELECT attempts FROM receipt_document WHERE receipt_id=$1",
                [pair[0].body.receiptId],
              );
              assert.deepEqual(documents.rows, [{ attempts: 1 }]);
              await assert.rejects(
                store.db
                  .$executeRaw`UPDATE receipt_document SET pdf=NULL WHERE false`,
                /42501|permission denied/i,
              );
            },
          );
          await view(student, file.replace(record.id, randomUUID())).expect(
            404,
          );
          await view(staff, file.replace(branches[0].id, lake)).expect(404);
          const totals = async () =>
            (
              await http
                .get(path + "/" + branches[0].id + "/dashboard")
                .set("Authorization", owner)
                .expect(200)
            ).body.finances;
          assert.deepEqual(await totals(), {
            cashTodayPaise: 9905,
            returnedTodayPaise: 0,
            manualTodayPaise: 0,
            simulatedTodayPaise: 0,
            outstandingPaise: 40000,
          });
          await cash(staff, 9000, 49905, key).expect(409);
          const race = await Promise.all([
            cash(staff, 20000, 40000),
            cash(owner, 20000, 40000),
          ]);
          assert.deepEqual(race.map((r) => r.status).sort(), [200, 409]);
          await cash(owner, 20000, 20000).expect(200);
          await cash(staff, 1, 1).expect(409);
          const paid = (await view(student).expect(200)).body;
          assert.equal(paid.status, "paid");
          assert.equal(paid.duePaise, 0);
          assert.equal(paid.paidPaise, 49905);
          assert.equal((await view(owner, file).expect(200)).text, copy.text);
          assert.deepEqual(await totals(), {
            cashTodayPaise: 49905,
            returnedTodayPaise: 0,
            manualTodayPaise: 0,
            simulatedTodayPaise: 0,
            outstandingPaise: 0,
          });
          await admin.query(
            "UPDATE hall_cash SET recorded_at=date_trunc('day',now(),'Asia/Kolkata')-interval '1 second' WHERE id=$1",
            [pair[0].body.receiptId],
          );
          assert.deepEqual(await totals(), {
            cashTodayPaise: 40000,
            returnedTodayPaise: 0,
            manualTodayPaise: 0,
            simulatedTodayPaise: 0,
            outstandingPaise: 0,
          });
          assert.equal(paid.receipts.length, 3);
          assert.equal(paid.receipts[2].id, pair[0].body.receiptId);
          assert.equal(
            (await cash(staff, 9905, 49905, key).expect(200)).body.receiptId,
            pair[0].body.receiptId,
          );
          assert.deepEqual(
            await store.db.$queryRaw`SELECT branch_id FROM hall_cash LIMIT 1`,
            [],
          );
          await assert.rejects(
            store.db.$executeRaw`DELETE FROM hall_cash WHERE false`,
            /42501|permission denied/i,
          );
        },
      );
      assert.equal(record.taxPaise + record.discountPaise, 0);
      assert.equal(record.endExclusive, date(103));
      const slots = await admin.query(
        "SELECT starts,ends FROM reservation WHERE membership_id=$1 ORDER BY starts",
        [record.id],
      );
      assert.equal(slots.rowCount, 3);
      assert.equal(
        slots.rows[2].ends.toISOString(),
        date(102) + "T20:30:00.000Z",
      );
      assert.equal(
        (await options(saved.id)).body.items.length,
        seats.length - 1,
      );
      await book(date(102)).expect(409);
      const morning = (
        await http
          .post(url)
          .set("Authorization", owner)
          .set("Idempotency-Key", randomUUID())
          .send({ ...plan, name: "Early", opens: "01:00", closes: "05:00" })
          .expect(201)
      ).body;
      await http
        .post(root + "/" + profile.id + "/memberships")
        .set("Authorization", owner)
        .set("Idempotency-Key", randomUUID())
        .send({
          branchVersion: version,
          planId: morning.id,
          start: date(103),
          seatId: null,
        })
        .expect(409);
      const second = (await book(date(103)).expect(201)).body;
      await t.test(
        "manual UPI requires a separate owner match and stays out of cash",
        async (upi) => {
          const endpoint =
            root + "/" + profile.id + "/memberships/" + second.id + "/invoice";
          const action = (
            token: string,
            body: object,
            nonce = randomUUID(),
            url = endpoint,
          ) =>
            http
              .post(url + "/transfers")
              .set("Authorization", token)
              .set("Idempotency-Key", nonce)
              .send(body);
          const summary = async () =>
            (
              await http
                .get(path + "/" + branches[0].id + "/dashboard")
                .set("Authorization", owner)
                .expect(200)
            ).body.finances;
          const report = { amountPaise: 30000, reference: "001234567890" };
          await action(owner, report).expect(403);
          await action(student, report).expect(403);
          await action(staff, { ...report, reference: "invalid" }).expect(400);
          await action(
            staff,
            report,
            randomUUID(),
            endpoint.replace(branches[0].id, lake),
          ).expect(404);
          const key = randomUUID();
          const pending = (await action(staff, report, key).expect(200)).body;
          assert.equal(pending.duePaise, 49905);
          assert.equal(pending.receipts.length, 0);
          assert.equal(pending.transfers[0].status, "pending");
          assert.deepEqual(
            (await action(staff, report, key).expect(200)).body,
            pending,
          );
          await action(staff, report).expect(409);
          await action(staff, { ...report, amountPaise: 2 }, key).expect(409);
          const match = {
            transferId: pending.transfers[0].id,
            decision: "matched",
          };
          await action(staff, match).expect(403);
          const nonce = randomUUID();
          const pair = await Promise.all([
            action(owner, match, nonce).expect(200),
            action(owner, match, nonce).expect(200),
          ]);
          assert.deepEqual(pair[0].body, pair[1].body);
          assert.equal(pair[0].body.duePaise, 19905);
          assert.equal(pair[0].body.receipts.length, 1);
          await action(owner, { ...match, decision: "rejected" }).expect(409);
          const own = (
            await http.get(endpoint).set("Authorization", student).expect(200)
          ).body;
          assert.deepEqual(own.transfers, []);
          assert.equal(own.receipts[0].method, "manual_upi");
          const file = await http
            .get(endpoint + "/receipts/" + own.receipts[0].id)
            .set("Authorization", student)
            .expect(200);
          assert.match(file.text, /no provider verification/);
          assert.ok(!file.text.includes(report.reference));
          const rejected = (
            await action(staff, {
              amountPaise: 100,
              reference: "000000000123",
            }).expect(200)
          ).body;
          const reject = {
            transferId: rejected.transfers[0].id,
            decision: "rejected",
          };
          assert.equal(
            (await action(owner, reject).expect(200)).body.duePaise,
            19905,
          );
          assert.deepEqual(await summary(), {
            cashTodayPaise: 40000,
            returnedTodayPaise: 0,
            manualTodayPaise: 30000,
            simulatedTodayPaise: 0,
            outstandingPaise: 19905,
          });
          await http
            .post(endpoint + "/cash")
            .set("Authorization", staff)
            .set("Idempotency-Key", randomUUID())
            .send({ amountPaise: 49905, expectedPaise: 49905 })
            .expect(409);
          const late = (
            await action(staff, {
              amountPaise: 19905,
              reference: "000000000123",
            }).expect(200)
          ).body;
          const lateId = late.transfers.find(
            (r: { status: string }) => r.status === "pending",
          ).id;
          await http
            .post(endpoint + "/cash")
            .set("Authorization", staff)
            .set("Idempotency-Key", randomUUID())
            .send({ amountPaise: 100, expectedPaise: 19905 })
            .expect(200);
          await action(owner, {
            transferId: lateId,
            decision: "matched",
          }).expect(409);
          const final = (
            await action(owner, {
              transferId: lateId,
              decision: "rejected",
            }).expect(200)
          ).body;
          assert.equal(final.duePaise, 19805);
          assert.deepEqual(
            final.receipts.map((r: { method: string }) => r.method),
            ["cash", "manual_upi"],
          );
          await admin.query(
            "UPDATE hall_cash SET recorded_at=date_trunc('day',now(),'Asia/Kolkata')-interval '1 second' WHERE transfer_id=$1",
            [match.transferId],
          );
          await upi.test(
            "cash refunds are owner-only, bounded, replay-safe and preserve receipts on mixed invoices",
            async () => {
              const source = final.receipts[0].id;
              const undo = (
                token: string,
                amountPaise: number,
                expectedPaise = 100,
                nonce = randomUUID(),
                receipt = source,
                url = endpoint,
              ) =>
                http
                  .post(url + "/receipts/" + receipt + "/refunds")
                  .set("Authorization", token)
                  .set("Idempotency-Key", nonce)
                  .send({ amountPaise, expectedPaise, reason: "wrong_amount" });
              const copy = () =>
                http
                  .get(endpoint + "/receipts/" + source)
                  .set("Authorization", student)
                  .expect(200);
              const original = (await copy()).text;
              await undo(student, 25).expect(403);
              await undo(staff, 25).expect(403);
              await undo(
                owner,
                25,
                100,
                randomUUID(),
                source,
                endpoint.replace(branches[0].id, lake),
              ).expect(404);
              await undo(
                owner,
                25,
                30000,
                randomUUID(),
                own.receipts[0].id,
              ).expect(409);
              await undo(owner, 0).expect(400);
              await undo(owner, 101).expect(409);
              const firstKey = randomUUID();
              const [a, b] = await Promise.all([
                undo(owner, 25, 100, firstKey).expect(200),
                undo(owner, 25, 100, firstKey).expect(200),
              ]);
              assert.equal(a.body.refundId, b.body.refundId);
              assert.equal(a.body.refunds.length, 1);
              assert.equal(a.body.duePaise, 19830);
              await undo(owner, 24, 100, firstKey).expect(409);
              await undo(owner, 25, 25, randomUUID(), a.body.refundId).expect(
                409,
              );
              const race = await Promise.all([
                undo(owner, 75, 75),
                undo(owner, 75, 75),
              ]);
              assert.deepEqual(race.map((r) => r.status).sort(), [200, 409]);
              const reversed = (
                await http
                  .get(endpoint)
                  .set("Authorization", student)
                  .expect(200)
              ).body;
              assert.equal(reversed.refundedPaise, 100);
              assert.equal(reversed.duePaise, 19905);
              assert.equal(reversed.receipts.length, 2);
              assert.equal((await copy()).text, original);
              assert.deepEqual(await summary(), {
                cashTodayPaise: 40000,
                returnedTodayPaise: 100,
                manualTodayPaise: 0,
                simulatedTodayPaise: 0,
                outstandingPaise: 19905,
              });
              const replacement = await http
                .post(endpoint + "/cash")
                .set("Authorization", staff)
                .set("Idempotency-Key", randomUUID())
                .send({ amountPaise: 100, expectedPaise: 19905 })
                .expect(200);
              assert.equal(replacement.body.duePaise, 19805);
              assert.equal(
                (await undo(owner, 25, 100, firstKey).expect(200)).body
                  .refundId,
                a.body.refundId,
              );
              await admin.query(
                "UPDATE hall_cash SET recorded_at=date_trunc('day',now(),'Asia/Kolkata')-interval '1 second' WHERE id=$1",
                [a.body.refundId],
              );
              await http
                .get(endpoint + "/receipts/" + a.body.refundId)
                .set("Authorization", owner)
                .expect(404);
              await assert.rejects(
                store.db.$executeRaw`UPDATE hall_cash SET amount=1 WHERE false`,
                /42501|permission denied/i,
              );
            },
          );
        },
      );
      await t.test(
        "sandbox checkout authenticates deliveries, reconciles delayed credits and isolates receipts",
        async () => {
          const invoice =
            root + "/" + profile.id + "/memberships/" + second.id + "/invoice";
          const route = invoice
            .replace("/me/", "/sandbox/")
            .replace("/invoice", "/checkout");
          const checkout = (
            token: string,
            body: object,
            key = randomUUID(),
            url = route,
          ) =>
            http
              .post(url)
              .set("Authorization", token)
              .set("Idempotency-Key", key)
              .send(body);
          const read = async () =>
            (await http.get(invoice).set("Authorization", student).expect(200))
              .body;
          const key = randomUUID();
          await checkout(staff, {}).expect(409);
          await checkout(
            owner,
            {},
            randomUUID(),
            route.replace(branches[0].id, lake),
          ).expect(409);
          await checkout(student, { amount: 1 }).expect(400);
          const failed = (await checkout(student, {}, key).expect(200)).body;
          assert.equal(failed.amountPaise, 19805);
          assert.deepEqual(
            (await checkout(student, {}, key).expect(200)).body,
            failed,
          );
          await checkout(student, {}).expect(409);
          await checkout(owner, {
            order: failed.order,
            action: "capture",
          }).expect(409);
          await checkout(student, {
            order: failed.order,
            action: "fail",
          }).expect(200);
          assert.equal((await read()).checkout.state, "failed");
          const { order } = (await checkout(student, {}).expect(200)).body;
          await checkout(student, { order, action: "delay" }).expect(200);
          assert.equal((await read()).duePaise, 19805);
          const [row] = (
            await admin.query("SELECT * FROM sandbox_order WHERE id=$1", [
              order,
            ])
          ).rows;
          const event = {
            event: randomUUID(),
            order,
            amount: 19805,
            account: row.organization_id,
            payment: row.payment_id,
            currency: "INR",
            outcome: "captured",
          };
          const send = (
            body: object,
            signature = app
              .get(SandboxPayments)
              .sign(Buffer.from(JSON.stringify(body))),
          ) =>
            http
              .post("/api/v1/sandbox/webhook")
              .set("Content-Type", "application/json")
              .set("X-Sandbox-Signature", signature)
              .send(JSON.stringify(body));
          await send(event, "0".repeat(64)).expect(401);
          for (const changes of [
            { amount: 1 },
            { currency: "USD" },
            { payment: randomUUID() },
            { account: randomUUID() },
            { outcome: "failed" },
          ]) {
            await send({ ...event, ...changes, event: randomUUID() }).expect(
              409,
            );
          }
          assert.equal((await read()).duePaise, 19805);
          const results = await Promise.all([
            send(event).expect(200),
            send(event).expect(200),
          ]);
          assert.deepEqual(results[0].body, results[1].body);
          await send({ ...event, amount: 100 }).expect(409);
          await send({ ...event, event: randomUUID() }).expect(200);
          await checkout(student, { order, action: "reconcile" }).expect(200);
          const paid = await read();
          assert.equal(paid.duePaise, 0);
          assert.equal(
            paid.receipts.filter(
              (r: { method: string }) => r.method === "sandbox",
            ).length,
            1,
          );
          const online = paid.receipts[0];
          assert.equal(online.method, "sandbox");
          await http
            .post(invoice + "/receipts/" + online.id + "/refunds")
            .set("Authorization", owner)
            .set("Idempotency-Key", randomUUID())
            .send({
              amountPaise: 100,
              expectedPaise: 19805,
              reason: "duplicate",
            })
            .expect(409);
          assert.match(
            (
              await http
                .get(invoice + "/receipts/" + online.id)
                .set("Authorization", student)
                .expect(200)
            ).text,
            /SIMULATED ONLINE/,
          );
          const next = (await book(date(106)).expect(201)).body;
          const other = route.replace(second.id, next.id);
          const delayed = (
            await checkout(owner, {}, randomUUID(), other).expect(200)
          ).body.order;
          await checkout(
            owner,
            { order: delayed, action: "delay" },
            randomUUID(),
            other,
          ).expect(200);
          await http
            .post(invoice.replace(second.id, next.id) + "/cash")
            .set("Authorization", staff)
            .set("Idempotency-Key", randomUUID())
            .send({ amountPaise: 100, expectedPaise: 49905 })
            .expect(200);
          const worker = app.get(SandboxPayments);
          assert.equal(await worker.reconcile(), 0);
          await admin.query(
            "UPDATE sandbox_order SET decided_at=now()-interval '3 minutes' WHERE id=$1",
            [delayed],
          );
          const batches = await Promise.all([
            worker.reconcile(),
            worker.reconcile(),
          ]);
          assert.equal(batches[0] + batches[1], 1);
          assert.equal(await worker.reconcile(), 0);
          assert.equal(
            (
              await admin.query("SELECT state FROM sandbox_order WHERE id=$1", [
                delayed,
              ])
            ).rows[0].state,
            "review",
          );
          assert.equal(
            (
              await checkout(
                owner,
                { order: delayed, action: "reconcile" },
                randomUUID(),
                other,
              ).expect(200)
            ).body.state,
            "review",
          );
          await checkout(owner, {}, randomUUID(), other).expect(409);
          const resolve = (token: string) =>
            checkout(
              token,
              { order: delayed, action: "return" },
              randomUUID(),
              other,
            );
          await resolve(student).expect(409);
          await resolve(staff).expect(409);
          await checkout(owner, { order, action: "return" }).expect(409);
          const returned = await Promise.all([
            resolve(owner).expect(200),
            resolve(owner).expect(200),
          ]);
          assert.deepEqual(returned[0].body, returned[1].body);
          assert.equal(returned[0].body.state, "returned");
          const audit = async () =>
            (
              await admin.query(
                "SELECT returned_by,returned_at,return_request FROM sandbox_order WHERE id=$1",
                [delayed],
              )
            ).rows[0];
          const initial = await audit();
          assert.ok(
            initial.returned_by &&
              initial.returned_at &&
              initial.return_request,
          );
          await resolve(owner).expect(200);
          assert.deepEqual(await audit(), initial);
          const fresh = (
            await checkout(owner, {}, randomUUID(), other).expect(200)
          ).body;
          assert.equal(fresh.amountPaise, 49805);
          const totals = (
            await http
              .get(path + "/" + branches[0].id + "/dashboard")
              .set("Authorization", owner)
              .expect(200)
          ).body.finances;
          assert.deepEqual(totals, {
            cashTodayPaise: 40225,
            returnedTodayPaise: 75,
            manualTodayPaise: 0,
            simulatedTodayPaise: 19805,
            outstandingPaise: 49805,
          });
          await checkout(
            owner,
            { order: fresh.order, action: "delay" },
            randomUUID(),
            other,
          ).expect(200);
          await admin.query(
            "UPDATE sandbox_order SET decided_at=now()-interval '3 minutes' WHERE id=$1",
            [fresh.order],
          );
          assert.equal(await worker.reconcile(), 1);
          assert.equal(await worker.reconcile(), 0);
          const reopened = (
            await http
              .get(invoice.replace(second.id, next.id))
              .set("Authorization", owner)
              .expect(200)
          ).body;
          assert.equal(reopened.duePaise, 0);
          assert.equal(reopened.receipts.length, 2);
          assert.equal(reopened.checkout.state, "captured");
          await admin.query(
            "UPDATE hall_cash SET recorded_at=date_trunc('day',now(),'Asia/Kolkata')-interval '1 second' WHERE online_id=$1",
            [order],
          );
        },
      );
    },
  );
  await t.test(
    "owner collection report separates branch days, staff and simulator without exposing identities",
    async () => {
      const dates = (
        await admin.query(
          "SELECT (now() AT TIME ZONE 'Asia/Kolkata')::date::text AS today, ((now() AT TIME ZONE 'Asia/Kolkata')::date-1)::text AS yesterday",
        )
      ).rows[0];
      const { today, yesterday } = dates;
      const report = (
        token: string,
        from = yesterday,
        to = today,
        branch = branches[0].id,
      ) =>
        http
          .get(path + "/" + branch + "/collections")
          .query({ from, to })
          .set("Authorization", token);
      await report(staff).expect(404);
      await report(student).expect(404);
      await report(owner, today, yesterday).expect(400);
      await report(owner, "2026-02-30", "2026-03-01").expect(400);
      await report(owner, "2026-01-01", "2026-04-03").expect(400);
      await report(owner, today, today, randomUUID()).expect(404);
      await report(owner, today, today, lake).expect(404);
      assert.deepEqual(
        (await report(owner, "2000-01-01", "2000-01-01").expect(200)).body.rows,
        [],
      );
      const all = (await report(owner).expect(200)).body;
      assert.equal(all.zone, "Asia/Kolkata");
      assert.doesNotMatch(
        JSON.stringify(all),
        /demo:|reference|studentId|membershipId/,
      );
      const rows: {
        day: string;
        label: string;
        returnedPaise: number;
        cashPaise: number;
        manualPaise: number;
        simulatedPaise: number;
      }[] = all.rows;
      const current = rows.filter((r) => r.day === today);
      assert.deepEqual(
        (await report(owner, today, today).expect(200)).body.rows,
        current,
      );
      assert.equal(
        current.reduce((n, r) => n + r.cashPaise - r.returnedPaise, 0),
        40225,
      );
      assert.equal(current.find((r) => r.label === "Owner")?.returnedPaise, 75);
      assert.equal(
        current.find((r) => r.label === "Online simulator")?.simulatedPaise,
        49805,
      );
      assert.equal(
        rows.find((r) => r.day === yesterday && r.label === "Staff")
          ?.manualPaise,
        30000,
      );
      assert.equal(
        rows.find((r) => r.day === yesterday && r.label === "Online simulator")
          ?.simulatedPaise,
        19805,
      );
    },
  );
  await t.test(
    "owner reversals for matched UPI and sandbox credits preserve the drawer and original PDFs",
    async () => {
      const branch = branches[0].id;
      const root = path + "/" + branch;
      const dashboard = async () =>
        (
          await http
            .get(root + "/dashboard")
            .set("Authorization", owner)
            .expect(200)
        ).body.finances;
      const before = await dashboard();
      const sources = await admin.query(
        "SELECT * FROM hall_cash WHERE branch_id=$1 AND (transfer_id IS NOT NULL OR online_id IS NOT NULL) AND amount IN (30000,19805)",
        [branch],
      );
      assert.equal(sources.rowCount, 2);
      for (const row of sources.rows) {
        const method = row.transfer_id ? "manual_upi" : "sandbox";
        const url =
          root +
          "/students/" +
          row.student_id +
          "/memberships/" +
          row.membership_id +
          "/invoice/receipts/" +
          row.id;
        const read = async () =>
          (
            await http
              .get(url + "?format=pdf")
              .set("Authorization", owner)
              .expect(200)
          ).body;
        const original = await waitForPdf(owner, url + "?format=pdf");
        const body = {
          method,
          amountPaise: 100,
          expectedPaise: row.amount,
          reason: "duplicate",
          ...(row.transfer_id ? { reference: "000000951002" } : {}),
        };
        const send = (token: string, key = randomUUID(), data: object = body) =>
          http
            .post(url + "/refunds")
            .set("Authorization", token)
            .set("Idempotency-Key", key)
            .send(data);
        await send(staff).expect(403);
        await send(student).expect(403);
        await send(owner, randomUUID(), { ...body, reference: "bad" }).expect(
          400,
        );
        await send(owner, randomUUID(), {
          ...body,
          amountPaise: row.amount + 1,
        }).expect(409);
        const nonce = randomUUID();
        const [a, b] = await Promise.all([
          send(owner, nonce).expect(200),
          send(owner, nonce).expect(200),
        ]);
        assert.equal(a.body.refundId, b.body.refundId);
        assert.equal(
          a.body.refunds.find((f: { id: string }) => f.id === a.body.refundId)
            .method,
          method,
        );
        assert.doesNotMatch(JSON.stringify(a.body), /000000951002/);
        await send(owner, nonce, { ...body, amountPaise: 101 }).expect(409);
        await send(owner).expect(409);
        if (row.transfer_id)
          await send(owner, randomUUID(), {
            ...body,
            expectedPaise: row.amount - 100,
          }).expect(409);
        assert.deepEqual(await read(), original);
      }
      const after = await dashboard();
      assert.deepEqual(after, {
        ...before,
        outstandingPaise: before.outstandingPaise + 200,
        manualTodayPaise: before.manualTodayPaise - 100,
        simulatedTodayPaise: before.simulatedTodayPaise - 100,
      });
      const today = (
        await admin.query(
          "SELECT (now() AT TIME ZONE 'Asia/Kolkata')::date::text AS day",
        )
      ).rows[0].day;
      const daily = (
        await http
          .get(root + "/collections")
          .query({ from: today, to: today })
          .set("Authorization", owner)
          .expect(200)
      ).body.rows;
      for (const [field, total] of [
        ["manualPaise", after.manualTodayPaise],
        ["simulatedPaise", after.simulatedTodayPaise],
        ["returnedPaise", after.returnedTodayPaise],
      ]) {
        assert.equal(
          daily.reduce(
            (n: number, r: Record<string, number>) => n + r[field],
            0,
          ),
          total,
        );
      }
    },
  );
  await t.test(
    "paid renewal verifies credit consent, original dues, overnight sessions and replay",
    async () => {
      const branch = branches[0].id;
      const version = (await get(owner)).body.branches[0].version;
      const terms = (
        await admin.query(
          "SELECT id,student_id,seat_id,invoice_number,end_exclusive::text AS finish FROM fixed_membership WHERE branch_id=$1 AND price_paise=49905 ORDER BY first_day",
          [branch],
        )
      ).rows;
      const original = terms[2];
      const root =
        path +
        "/" +
        branch +
        "/students/" +
        original.student_id +
        "/memberships";
      const body = { allowCredit: true, branchVersion: version };
      const renew = (
        token: string,
        source = original.id,
        key = randomUUID(),
        data: object = body,
      ) =>
        http
          .post(root + "/" + source + "/renewals")
          .set("Authorization", token)
          .set("Idempotency-Key", key)
          .send(data);
      await renew(student).expect(403);
      await renew(staff).expect(403);
      await renew(owner, randomUUID()).expect(404);
      await renew(owner, original.id, randomUUID(), {
        ...body,
        start: original.finish,
      }).expect(400);
      await renew(owner, original.id, randomUUID(), {
        ...body,
        allowCredit: false,
      }).expect(409);
      await renew(owner, terms[1].id).expect(409);
      const expiring = (
        actor: string,
        query: object = { days: 180 },
        scope = branch,
      ) =>
        http
          .get(path + "/" + scope + "/students/expiring")
          .set("Authorization", actor)
          .query(query);
      await expiring(staff).expect(403);
      await expiring(student).expect(403);
      await expiring(owner, {}, lake).expect(404);
      await expiring(owner, { days: 8 }).expect(400);
      await expiring(owner, { after: randomUUID() }).expect(404);
      const before = await expiring(owner)
        .expect(200)
        .expect("Cache-Control", "no-store");
      assert.doesNotMatch(before.text, /phone|principal|demo:/);
      assert.ok(before.text.includes(original.id));
      assert.ok(
        !(await expiring(owner, {}).expect(200)).text.includes(original.id),
      );
      const request = (token: string, state: string, id = original.id) =>
        http
          .put(root + "/" + id + "/renewal-request")
          .set("Authorization", token)
          .send({ state });
      await request(staff, "pending").expect(403);
      await request(owner, "pending").expect(403);
      await request(student, "declined").expect(403);
      await request(student, "approved").expect(400);
      await request(student, "pending", randomUUID()).expect(404);
      await request(student, "pending", terms[1].id).expect(409);
      await Promise.all([
        request(student, "pending").expect(200),
        request(student, "pending").expect(200),
      ]);
      const stateFor = async (token: string) =>
        (
          await http.get(root).set("Authorization", token).expect(200)
        ).body.find((m: { id: string }) => m.id === original.id).renewalRequest;
      assert.equal(await stateFor(student), "pending");
      const requests = () =>
        expiring(owner, { days: 180, pending: "true" }).expect(200);
      assert.equal((await requests()).body.items.length, 1);
      assert.equal(await stateFor(staff), null);
      assert.equal(
        (await expiring(owner).expect(200)).body.items.find(
          (row: { membership: { id: string } }) =>
            row.membership.id === original.id,
        ).membership.renewalRequest,
        "pending",
      );
      await renew(owner).expect(409);
      const key = randomUUID();
      const [a, b] = await Promise.all([
        renew(owner, original.id, key, {
          ...body,
          approveRequest: true,
        }).expect(201),
        renew(owner, original.id, key, {
          ...body,
          approveRequest: true,
        }).expect(201),
      ]);
      assert.equal(await stateFor(student), "approved");
      assert.deepEqual((await requests()).body.items, []);
      await request(student, "withdrawn").expect(409);
      await request(owner, "declined").expect(409);
      assert.deepEqual(a.body, b.body);
      assert.equal(a.body.renews, original.id);
      const upcoming = (await expiring(owner).expect(200)).body.items.map(
        (i: { membership: { id: string } }) => i.membership.id,
      );
      assert.ok(!upcoming.includes(original.id));
      assert.ok(upcoming.includes(a.body.id));
      assert.ok(
        (
          await expiring(owner, { days: 180, after: original.id }).expect(200)
        ).text.includes(a.body.id),
      );
      assert.equal(a.body.start, original.finish);
      assert.equal(a.body.seatId, original.seat_id);
      assert.equal(a.body.pricePaise, 49905);
      assert.notEqual(a.body.invoiceNumber, original.invoice_number);
      assert.equal(
        (
          await admin.query(
            "SELECT 1 FROM reservation WHERE membership_id=$1 AND ends-starts=interval '150 minutes'",
            [a.body.id],
          )
        ).rowCount,
        3,
      );
      await renew(owner).expect(409);
      await renew(owner, a.body.id).expect(409);
      const balance = async (id: string) =>
        (
          await http
            .get(root + "/" + id + "/invoice")
            .set("Authorization", student)
            .expect(200)
        ).body.duePaise;
      assert.equal(await balance(original.id), 0);
      assert.equal(await balance(a.body.id), 49905);
    },
  );
  await t.test(
    "only verified student captures renew access and late payment is held",
    async () => {
      const branch = branches[0].id;
      const version = (await get(owner)).body.branches[0].version;
      const source = (
        await admin.query(
          "SELECT student_id,seat_id,plan_id FROM fixed_membership WHERE branch_id=$1 AND price_paise=49905 AND seat_id IS NOT NULL LIMIT 1",
          [branch],
        )
      ).rows[0];
      const root =
        path + "/" + branch + "/students/" + source.student_id + "/memberships";
      const history = async () =>
        (await http.get(root).set("Authorization", student).expect(200)).body;
      const term = (
        await http
          .post(root)
          .set("Authorization", owner)
          .set("Idempotency-Key", randomUUID())
          .send({
            branchVersion: version,
            start: new Date(Date.now() + 130 * 86400000)
              .toISOString()
              .slice(0, 10),
            seatId: source.seat_id,
            planId: source.plan_id,
          })
          .expect(201)
      ).body;
      const checkout = (
        id: string,
        token: string,
        body: object,
        key = randomUUID(),
      ) =>
        http
          .post(root.replace("/me/", "/sandbox/") + "/" + id + "/checkout")
          .set("Authorization", token)
          .set("Idempotency-Key", key)
          .send(body);
      const request = (id: string, state = "pending") =>
        http
          .put(root + "/" + id + "/renewal-request")
          .set("Authorization", student)
          .send({ state })
          .expect(200);
      const offer = { action: "offerRenewal" };
      const first = (await checkout(term.id, student, {}).expect(200)).body
        .order;
      await checkout(term.id, student, {
        order: first,
        action: "capture",
      }).expect(200);
      await checkout(term.id, owner, offer).expect(409);
      await request(term.id);
      await checkout(term.id, student, offer).expect(409);
      await checkout(term.id, staff, offer).expect(409);
      const key = randomUUID();
      const order = (await checkout(term.id, owner, offer, key).expect(200))
        .body.order;
      assert.equal(
        (await checkout(term.id, owner, offer, key).expect(200)).body.order,
        order,
      );
      await checkout(term.id, owner, offer).expect(409);
      await checkout(term.id, owner, { order, action: "capture" }).expect(409);
      const before = await history();
      assert.equal(before[0].renewalCheckout, "pending");
      await checkout(term.id, student, { order, action: "delay" }).expect(200);
      assert.deepEqual(await history(), before);
      await Promise.all(
        [1, 2, 3, 4].map(() =>
          checkout(term.id, student, { order, action: "reconcile" }).expect(
            200,
          ),
        ),
      );
      const after = await history();
      assert.equal(after.length, before.length + 1);
      await checkout(term.id, student, { order, action: "reconcile" }).expect(
        200,
      );
      await checkout(term.id, staff, { order, action: "reconcile" }).expect(
        409,
      );
      const next = after[0];
      assert.equal(next.renews, term.id);
      assert.equal(next.start, term.endExclusive);
      assert.equal(
        (
          await admin.query(
            "SELECT 1 FROM reservation WHERE membership_id=$1",
            [next.id],
          )
        ).rowCount,
        3,
      );
      const invoice = (
        await http
          .get(root + "/" + next.id + "/invoice")
          .set("Authorization", student)
          .expect(200)
      ).body;
      assert.equal(invoice.duePaise, 0);
      assert.equal(invoice.receipts.length, 1);
      await request(next.id);
      const blocked = (await checkout(next.id, owner, offer).expect(200)).body
        .order;
      const hold = (
        await admin.query(
          "INSERT INTO reservation(organization_id,branch_id,seat_id,actor,request_key,starts,ends) SELECT organization_id,branch_id,seat_id,actor,gen_random_uuid(),starts+interval '3 days',ends+interval '3 days' FROM reservation WHERE membership_id=$1 ORDER BY starts DESC LIMIT 1 RETURNING id",
          [next.id],
        )
      ).rows[0];
      assert.equal(
        (
          await checkout(next.id, student, {
            order: blocked,
            action: "capture",
          }).expect(200)
        ).body.state,
        "review",
      );
      assert.equal((await history()).length, after.length);
      assert.equal(
        (
          await admin.query(
            "SELECT count(*)::int AS n FROM reservation WHERE seat_id=$1 AND status='reserved' AND starts>=(SELECT max(ends) FROM reservation WHERE membership_id=$2)",
            [next.seatId, next.id],
          )
        ).rows[0].n,
        0,
      );
      await checkout(next.id, owner, {
        order: blocked,
        action: "return",
      }).expect(200);
      await checkout(next.id, owner, offer).expect(409);
      await admin.query(
        "UPDATE reservation SET status='released' WHERE id=$1",
        [hold.id],
      );
      const late = (await checkout(next.id, owner, offer).expect(200)).body
        .order;
      await checkout(next.id, student, { order: late, action: "delay" }).expect(
        200,
      );
      await request(next.id, "withdrawn");
      await admin.query(
        "UPDATE sandbox_order SET decided_at=now()-interval '3 minutes' WHERE id=$1",
        [late],
      );
      const renewalWorker = app.get(SandboxPayments);
      assert.equal(await renewalWorker.reconcile(), 1);
      assert.equal(await renewalWorker.reconcile(), 0);
      assert.equal((await history())[0].renewalCheckout, "review");
      assert.equal(
        (
          await checkout(next.id, student, {
            order: late,
            action: "reconcile",
          }).expect(200)
        ).body.state,
        "review",
      );
      assert.equal((await history()).length, after.length);
      await checkout(next.id, owner, { order: late, action: "return" }).expect(
        200,
      );
    },
  );
  await t.test(
    "declining a student renewal leaves access unchanged",
    async () => {
      const branch = (await get(owner)).body.branches.find(
        (b: { id: string }) => b.id === branches[0].id,
      );
      const base = path + "/" + branch.id + "/students";
      const profile = (
        await http
          .post(base + "/search")
          .set("Authorization", owner)
          .send({})
          .expect(200)
      ).body.items.find((p: { code: string }) => p.code === "DEMO-001");
      const history = base + "/" + profile.id + "/memberships";
      const start = new Date(Date.now() + 169 * 86400000)
        .toISOString()
        .slice(0, 10);
      const term = (
        await http
          .post(history)
          .set("Authorization", owner)
          .set("Idempotency-Key", randomUUID())
          .send({ branchVersion: branch.version, start, seatId: null })
          .expect(201)
      ).body;
      const read = async () =>
        (await http.get(history).set("Authorization", student).expect(200))
          .body;
      const before = await read();
      const change = (token: string, state: string) =>
        http
          .put(history + "/" + term.id + "/renewal-request")
          .set("Authorization", token)
          .send({ state });
      await change(student, "pending").expect(200);
      await change(owner, "declined").expect(200);
      await change(owner, "declined").expect(200);
      await change(student, "pending").expect(409);
      const after = await read();
      assert.deepEqual(
        after,
        before.map((m: { id: string }) =>
          m.id === term.id ? { ...m, renewalRequest: "declined" } : m,
        ),
      );
    },
  );
  await t.test(
    "outstanding invoices reconcile with the dashboard and only owners can inspect them",
    async () => {
      const root = path + "/" + branches[0].id;
      const read = (token: string, query: object = {}, url = root) =>
        http
          .get(url + "/students/dues")
          .set("Authorization", token)
          .query(query);
      await read(staff).expect(403);
      await read(student).expect(403);
      await read(owner, {}, path + "/" + lake).expect(404);
      await read(owner, { after: "bad" }).expect(400);
      await read(owner, { after: randomUUID() }).expect(404);
      const response = await read(owner)
        .expect(200)
        .expect("Cache-Control", "no-store");
      const { items, count, totalPaise, next } = response.body;
      assert.doesNotMatch(response.text, /phone|reference|principal|demo:/);
      assert.equal(count, 2);
      assert.equal(next, null);
      assert.equal(items[0].duePaise, 200);
      assert.equal(items[1].duePaise, 49905);
      assert.equal(totalPaise, 50105);
      const finances = (
        await http
          .get(root + "/dashboard")
          .set("Authorization", owner)
          .expect(200)
      ).body.finances;
      assert.equal(totalPaise, finances.outstandingPaise);
      const tail = (
        await read(owner, { after: items[0].membership.id }).expect(200)
      ).body;
      assert.deepEqual(tail.items, [items[1]]);
      assert.equal(tail.totalPaise, totalPaise);
      const membershipUrl =
        root + "/students/" + items[0].student.id + "/memberships";
      const version = (await get(owner)).body.branches[0].version;
      for (let i = 0; i < 24; i++) {
        const start = new Date(Date.now() + (205 + i * 4) * 86400000)
          .toISOString()
          .slice(0, 10);
        await http
          .post(membershipUrl)
          .set("Authorization", owner)
          .set("Idempotency-Key", randomUUID())
          .send({
            planId: items[0].membership.planVersion,
            seatId: null,
            branchVersion: version,
            start,
          })
          .expect(201);
      }
      const first = (await read(owner).expect(200)).body;
      assert.equal(first.items.length, 25);
      assert.equal(first.next, first.items[24].membership.id);
      assert.equal(first.count, 26);
      const second = (await read(owner, { after: first.next }).expect(200))
        .body;
      assert.equal(second.items.length, 1);
      assert.equal(second.next, null);
      assert.equal(second.totalPaise, first.totalPaise);
      assert.equal(
        new Set([...first.items, ...second.items].map((r) => r.membership.id))
          .size,
        26,
      );
      // Settling the last item of page one cannot invalidate the cursor.
      await http
        .post(membershipUrl + "/" + first.next + "/invoice/cash")
        .set("Authorization", owner)
        .set("Idempotency-Key", randomUUID())
        .send({ amountPaise: 49905, expectedPaise: 49905 })
        .expect(200);
      const remaining = (await read(owner, { after: first.next }).expect(200))
        .body;
      assert.deepEqual(remaining.items, second.items);
      assert.equal(remaining.count, 25);
      assert.equal(remaining.totalPaise, first.totalPaise - 49905);
    },
  );
  await t.test(
    "opt-in in-app reminders are private, deduplicated and settled from the ledger",
    async () => {
      const root = path + "/" + branches[0].id + "/students";
      const inbox = root + "/fee-reminders";
      const read = () =>
        http.get(inbox).set("Authorization", student).expect(200);
      const opt = (enabled: boolean) =>
        http
          .put(inbox + "/preferences")
          .set("Authorization", student)
          .send({ enabled })
          .expect(200);
      const items = (
        await http
          .get(root + "/dues")
          .set("Authorization", owner)
          .expect(200)
      ).body.items;
      const item = items[0],
        term = item.membership.id;
      const post = (
        actor = owner,
        key = randomUUID(),
        expectedPaise = item.duePaise,
        target = term,
      ) =>
        http
          .post(inbox + "/" + target)
          .set("Idempotency-Key", key)
          .set("Authorization", actor)
          .send({ expectedPaise });
      await post(staff).expect(403);
      await post(student).expect(403);
      await http.get(inbox).set("Authorization", owner).expect(403);
      assert.deepEqual((await read()).body, { enabled: false, items: [] });
      assert.equal((await post().expect(200)).body.status, "unavailable");
      await opt(true);
      await post(owner, randomUUID(), 1).expect(409);
      await post(owner, randomUUID(), 100, randomUUID()).expect(404);
      const key = randomUUID();
      const pair = await Promise.all([
        post(owner, key).expect(200),
        post(owner, key).expect(200),
      ]);
      assert.ok(pair.every((r) => r.body.status === "posted"));
      await post(owner, key, 1).expect(409);
      assert.equal((await post().expect(200)).body.status, "limited");
      const entries = (await read()).body.items;
      assert.equal(entries.length, 1);
      assert.equal(entries[0].duePaise, item.duePaise);
      assert.equal(entries[0].read, false);
      assert.doesNotMatch(JSON.stringify(entries), /demo:|phone|reference/);
      const mark = (id: string) =>
        http.put(inbox + "/" + id + "/read").set("Authorization", student);
      await mark(randomUUID()).expect(404);
      const transfer = (actor: string, body: object) =>
        http
          .post(
            root +
              "/" +
              item.student.id +
              "/memberships/" +
              term +
              "/invoice/transfers",
          )
          .set("Authorization", actor)
          .set("Idempotency-Key", randomUUID())
          .send(body)
          .expect(200);
      const pending = await transfer(staff, {
        amountPaise: item.duePaise,
        reference: "901234567891",
      });
      assert.deepEqual((await read()).body.items, []);
      await mark(entries[0].id).expect(404);
      await post().expect(409);
      await transfer(owner, {
        transferId: pending.body.transfers[0].id,
        decision: "rejected",
      });
      assert.equal((await read()).body.items[0].read, false);
      assert.equal(
        (await mark(entries[0].id).expect(200)).body.items[0].read,
        true,
      );
      const pay = (amountPaise: number, expectedPaise: number) =>
        http
          .post(
            root +
              "/" +
              item.student.id +
              "/memberships/" +
              term +
              "/invoice/cash",
          )
          .set("Authorization", owner)
          .set("Idempotency-Key", randomUUID())
          .send({ amountPaise, expectedPaise })
          .expect(200);
      await pay(1, item.duePaise);
      assert.equal((await read()).body.items[0].duePaise, item.duePaise - 1);
      await pay(item.duePaise - 1, item.duePaise - 1);
      assert.deepEqual((await read()).body.items, []);
      await post().expect(409);
      await opt(false);
      assert.equal(
        (
          await post(
            owner,
            randomUUID(),
            items[1].duePaise,
            items[1].membership.id,
          ).expect(200)
        ).body.status,
        "unavailable",
      );
    },
  );
  await t.test(
    "floating sessions assign one real seat and protect other profiles",
    async () => {
      const root = path + "/" + branches[0].id + "/students";
      const version = (await get(owner)).body.branches[0].version;
      const profiles = (
        await http
          .post(root + "/search")
          .set("Authorization", owner)
          .send({})
          .expect(200)
      ).body.items;
      const day = (n: number) =>
        new Date(Date.now() + n * 86400000).toISOString().slice(0, 10);
      const start = day(150);
      const create = async (code: string) => {
        const id = profiles.find((s: { code: string }) => s.code === code).id;
        return (
          await http
            .post(root + "/" + id + "/memberships")
            .set("Authorization", owner)
            .set("Idempotency-Key", randomUUID())
            .send({ branchVersion: version, start, seatId: null })
            .expect(201)
        ).body.id;
      };
      const ids = [await create("DEMO-001"), await create("S-001")];
      const url = (i: number, date = start) =>
        root + "/floating/" + ids[i] + "/" + date;
      const view = (i: number, token: string, date = start) =>
        http.get(url(i, date)).set("Authorization", token);
      await view(1, student).expect(404);
      await view(0, student, day(157)).expect(422);
      const seats = (await view(0, student).expect(200)).body.items;
      assert.equal(seats.length, 2);
      const keys = [randomUUID(), randomUUID()];
      const book = (i: number, seat = 0, k = keys[i]) =>
        http
          .post(url(i) + "/" + seats[seat].id)
          .set("Authorization", i ? staff : student)
          .set("Idempotency-Key", k);
      const result = await Promise.all([book(0), book(1)]);
      assert.deepEqual(result.map((r) => r.status).sort(), [201, 409]);
      const winner = result[0].status === 201 ? 0 : 1;
      assert.equal(
        (await book(winner).expect(201)).body.booked,
        seats[0].label,
      );
      await book(winner, 1, randomUUID()).expect(409);
      assert.equal(
        (await view(1 - winner, staff).expect(200)).body.items.length,
        1,
      );
      await book(1 - winner, 1, randomUUID()).expect(201);
      assert.equal(
        (await view(0, student, day(151)).expect(200)).body.items.length,
        2,
      );
    },
  );
  await t.test(
    "holidays use local midnight and protect overnight sessions",
    async () => {
      const root = path + "/" + branches[0].id;
      const url = root + "/closures";
      const day = (n: number) =>
        new Date(Date.now() + n * 86400000).toISOString().slice(0, 10);
      const close = (n: number, token = owner) =>
        http.put(url + "/" + day(n)).set("Authorization", token);
      await close(200, staff).expect(403);
      await close(200, student).expect(403);
      await close(100).expect(409);
      await close(152).expect(409);
      await close(367).expect(422);
      const closed = (await close(200).expect(200)).body;
      assert.equal(closed.length, 1);
      assert.deepEqual((await close(200).expect(200)).body, closed);
      assert.deepEqual(
        (await http.get(url).set("Authorization", student).expect(200)).body,
        closed,
      );
      const interval = (end: string) => ({
        start: day(199) + "T23:00",
        end: day(200) + "T" + end,
      });
      const availability = (end: string) =>
        http
          .get(root + "/seats")
          .query(interval(end))
          .set("Authorization", staff);
      const [seat] = (await availability("00:00").expect(200)).body;
      await availability("00:01").expect(422);
      const hold = () =>
        http
          .post(root + "/seats/" + seat.id + "/holds")
          .set("Authorization", staff)
          .set("Idempotency-Key", randomUUID())
          .send(interval("01:00"));
      await hold().expect(422);
      await http
        .get(root + "/students/weekly-seats")
        .query({ start: day(193) })
        .set("Authorization", owner)
        .expect(422);
      const remove = (token: string) =>
        http.delete(url + "/" + closed[0].id).set("Authorization", token);
      await remove(staff).expect(403);
      await remove(owner).expect(200);
      await hold().expect(201);
      await close(200).expect(409);
    },
  );
  await t.test(
    "owner provisions exactly one isolated branch and seat inventory",
    async () => {
      const org = branches[0].organizationId;
      const setup = {
        name: "  North  Park ",
        opens: "19:00",
        closes: "06:00",
        seats: 3,
      };
      const key = randomUUID();
      const create = (
        token = owner,
        body: object = setup,
        nonce = key,
        tenant = org,
      ) =>
        http
          .post("/api/v1/me/organizations/" + tenant + "/branches")
          .set("Authorization", token)
          .set("Idempotency-Key", nonce)
          .send(body);
      await create(staff).expect(404);
      await create(student).expect(404);
      await create(owner, setup, key, other.organizationId).expect(404);
      for (const edit of [
        { name: " " },
        { seats: 101 },
        { closes: setup.opens },
        { role: "owner" },
      ])
        await create(owner, { ...setup, ...edit }).expect(400);
      const [a, b] = await Promise.all([
        create().expect(201),
        create().expect(201),
      ]);
      assert.equal(a.body.id, b.body.id);
      const id = a.body.id;
      await create(owner, { ...setup, seats: 1 }).expect(409);
      await create(
        owner,
        { ...setup, name: "north park" },
        randomUUID(),
      ).expect(409);
      const selected = (await choose(owner, id).expect(200)).body;
      assert.equal(selected.selected, id);
      const branch = selected.branches.find((x: { id: string }) => x.id === id);
      assert.equal(branch.name, "North Park");
      assert.equal(branch.closes, "06:00");
      assert.equal((await store.dashboard("demo:owner", id)).seats, 3);
      await choose(staff, id).expect(404);
      await choose(student, id).expect(404);
      assert.equal(
        (
          await admin.query("SELECT * FROM branch_setup WHERE branch_id=$1", [
            id,
          ])
        ).rowCount,
        1,
      );
      await assert.rejects(
        store.db.$executeRaw`DELETE FROM branch_setup`,
        /42501|permission denied/i,
      );
      await admin.query(
        "UPDATE branch_access SET revoked_at=now() WHERE branch_id=$1",
        [id],
      );
      await create().expect(404);
    },
  );
  await t.test(
    "staff invitations are scoped, single use, expiring and revocable",
    async () => {
      const hire = await signIn("recruit");
      const id = branches[0].id;
      const team = path + "/" + id + "/invitations";
      const inbox = "/api/v1/me/invitations";
      const invite = (
        token = owner,
        key = randomUUID(),
        url = team,
        body: object = { recipient: "recruit" },
      ) =>
        http
          .post(url)
          .set("Authorization", token)
          .set("Idempotency-Key", key)
          .send(body);
      const act = (token: string, item: string, action: string) =>
        http
          .post(inbox + "/" + item + "/" + action)
          .set("Authorization", token);
      const list = async (token: string, url = inbox) =>
        (await http.get(url).set("Authorization", token).expect(200)).body
          .items;
      await invite(staff).expect(404);
      await invite(student).expect(404);
      await invite(
        owner,
        randomUUID(),
        path + "/" + other.id + "/invitations",
      ).expect(404);
      await invite(owner, randomUUID(), team, {
        recipient: "recruit",
        role: "owner",
      }).expect(400);
      await http.get(team).set("Authorization", staff).expect(404);
      const key = randomUUID();
      const item = (await invite(owner, key).expect(201)).body.id;
      assert.equal((await invite(owner, key).expect(201)).body.id, item);
      await invite().expect(409);
      assert.deepEqual(await list(student), []);
      assert.equal((await list(hire))[0].id, item);
      await choose(hire, id).expect(404);
      await act(staff, item, "accept").expect(404);
      await act(hire, item, "revoke").expect(404);
      const results = await Promise.all([
        act(hire, item, "accept"),
        act(hire, item, "accept"),
      ]);
      assert.deepEqual(results.map((r) => r.status).sort(), [200, 409]);
      assert.equal((await list(owner, team))[0].active, true);
      assert.deepEqual(await list(hire), []);
      assert.equal(
        (await choose(hire, id).expect(200)).body.branches[0].role,
        "staff",
      );
      await choose(hire, lake).expect(404);
      await act(owner, item, "cancel").expect(409);
      await act(owner, item, "revoke").expect(200);
      await choose(hire, id).expect(404);
      await http
        .post(path + "/" + id + "/students/search")
        .set("Authorization", hire)
        .send({})
        .expect(404);
      assert.equal((await get(hire)).body.selected, null);
      await act(hire, item, "accept").expect(409);
      for (const op of ["cancel", "decline", "expire", "rejoin"]) {
        const next = (await invite().expect(201)).body.id;
        if (op === "expire")
          await admin.query(
            "UPDATE staff_invitation SET expires_at=now()-interval '1 second' WHERE id=$1",
            [next],
          );
        else if (op === "rejoin") {
          await act(hire, next, "accept").expect(200);
          await act(owner, item, "revoke").expect(409);
          await choose(hire, id).expect(200);
          await act(owner, next, "revoke").expect(200);
        } else await act(op === "cancel" ? owner : hire, next, op).expect(200);
        await act(hire, next, "accept").expect(409);
      }
      assert.deepEqual(
        (
          await admin.query(
            "SELECT action FROM staff_event WHERE invitation_id=$1 ORDER BY occurred_at",
            [item],
          )
        ).rows.map((r) => r.action),
        ["invite", "accept", "revoke"],
      );
      await assert.rejects(
        store.db.$executeRaw`DELETE FROM staff_event`,
        /42501|permission denied/i,
      );
    },
  );
  await t.test(
    "a new owner starts one isolated organization and resumes setup",
    async () => {
      const founder = await signIn("founder");
      const input = { organization: "  Pine Library ", branch: "Central" };
      const key = randomUUID();
      const register = (token: string, body: object = input, nonce = key) =>
        http
          .post("/api/v1/me/organizations")
          .set("Authorization", token)
          .set("Idempotency-Key", nonce)
          .send(body);
      for (const token of [owner, staff, student])
        await register(token).expect(404);
      await register(founder, { ...input, role: "owner" }).expect(400);
      await register(founder, { ...input, branch: " " }).expect(400);
      assert.deepEqual((await get(founder)).body.branches, []);
      const [a, b] = await Promise.all([
        register(founder).expect(201),
        register(founder).expect(201),
      ]);
      assert.equal(a.body.id, b.body.id);
      await register(founder, input, randomUUID()).expect(409);
      const id = a.body.id;
      await choose(owner, id).expect(404);
      await choose(founder, branches[0].id).expect(404);
      await choose(founder, id).expect(200);
      const again = (await get(await signIn("founder")).expect(200)).body;
      assert.equal(again.selected, id);
      assert.equal(again.branches.length, 1);
      assert.equal(again.branches[0].organization, "Pine Library");
      assert.equal(again.branches[0].opens, null);
      assert.equal(again.branches[0].role, "owner");
      assert.equal((await store.dashboard("demo:founder", id)).seats, 0);
    },
  );
  await t.test(
    "daily register counts yesterday's cash and separates staff count from owner review",
    async () => {
      const day = (
        await admin.query(
          "SELECT to_char((now() AT TIME ZONE 'Asia/Kolkata')::date-1,'YYYY-MM-DD') AS day",
        )
      ).rows[0].day;
      const root = path + "/" + branches[0].id + "/register/";
      const read = (token: string, date = day) =>
        http.get(root + date).set("Authorization", token);
      const write = (token: string, body: object) =>
        http
          .post(root + day)
          .set("Authorization", token)
          .send(body);
      await read(student).expect(404);
      await read(owner, "2026-02-30").expect(400);
      await read(owner, "9999-12-31").expect(400);
      assert.equal((await read(staff).expect(200)).body.cashPaise, 9905);
      assert.equal((await read(staff).expect(200)).body.refundedPaise, 25);
      const expense = {
        category: "supplies",
        amountPaise: 1000,
        requestKey: randomUUID(),
      };
      await write(staff, expense).expect(403);
      await write(owner, { ...expense, category: "unknown" }).expect(400);
      await write(owner, expense).expect(200);
      await write(owner, expense).expect(200);
      await write(owner, { ...expense, amountPaise: 10 }).expect(409);
      await write(owner, {
        ...expense,
        category: "withdrawal",
        requestKey: randomUUID(),
      }).expect(200);
      const count = {
        openingPaise: 10000,
        countedPaise: 17875,
        outgoingPaise: 2000,
      };
      await write(staff, { ...count, outgoingPaise: 1000 }).expect(409);
      await write(owner, count).expect(403);
      await write(staff, { ...count, countedPaise: -1 }).expect(400);
      const submissions = await Promise.all([
        write(staff, count),
        write(staff, count),
      ]);
      assert.deepEqual(submissions.map((r) => r.status).sort(), [200, 409]);
      const { close } = (await read(owner).expect(200)).body;
      assert.equal(close.expectedPaise, 17880);
      await write(owner, { ...expense, requestKey: randomUUID() }).expect(409);
      assert.equal((await read(owner).expect(200)).body.outgoing.length, 2);
      assert.equal(close.variancePaise, -5);
      const costs = async (token: string, date: string, expected = 200) =>
        (
          await http
            .get(path + "/" + branches[0].id + "/collections")
            .query({ from: date, to: date })
            .set("Authorization", token)
            .expect(expected)
        ).body;
      const report = await costs(owner, day);
      assert.deepEqual(report.outgoing, [
        { day, category: "supplies", entries: 1, amountPaise: 1000 },
        { day, category: "withdrawal", entries: 1, amountPaise: 1000 },
      ]);
      const nextDay = new Date(Date.parse(day) + 86400000)
        .toISOString()
        .slice(0, 10);
      assert.equal((await costs(owner, nextDay)).previousExpensePaise, 1000);
      await costs(staff, day, 404);
      await costs(student, day, 404);
      const priorDay = new Date(Date.parse(day) - 86400000)
        .toISOString()
        .slice(0, 10);
      for (const category of ["rent", "salaries", "internet", "other"]) {
        await http
          .post(root + priorDay)
          .set("Authorization", owner)
          .send({ category, requestKey: randomUUID(), amountPaise: 235 })
          .expect(200);
      }
      assert.equal((await costs(owner, day)).previousExpensePaise, 940);
      await write(staff, { decision: "accepted" }).expect(403);
      await write(owner, { decision: "investigate" }).expect(200);
      await write(owner, { decision: "accepted" }).expect(409);
      assert.equal(
        (await read(staff).expect(200)).body.close.decision,
        "investigate",
      );
    },
  );
  await t.test(
    "recheck migrations on a populated database after replacing legacy functions",
    async () => {
      const snapshot = async () =>
        (
          await admin.query(
            "SELECT id,amount,reverses FROM hall_cash ORDER BY id",
          )
        ).rows;
      const before = await snapshot();
      assert.ok(before.length > 0);
      await applySchema(admin);
      assert.deepEqual(await snapshot(), before);
    },
  );
  await t.test(
    "enquiry matching holds every session, expires and admits exactly once",
    async () => {
      const scope = branches[0].id;
      const url = path + "/" + scope + "/enquiries";
      const send = (token: string, body: object, key = randomUUID()) =>
        http
          .post(url)
          .set("Authorization", token)
          .set("Idempotency-Key", key)
          .send(body);
      const list = (view: string) =>
        http.get(url).set("Authorization", staff).query({ view });
      await http.get(url).set("Authorization", student).expect(403);
      await http
        .get(path + "/" + other.id + "/enquiries")
        .set("Authorization", owner)
        .expect(404);
      const {
        rows: [{ id: plan, start, today }],
      } = await admin.query(
        `INSERT INTO shift_plan(organization_id,branch_id,name,days,opens,closes,branch_version,actor,request_key,request_id,price_paise)
    SELECT organization_id,id,'Desk offer',3,opens,closes,version,'demo:owner',gen_random_uuid(),gen_random_uuid(),9999 FROM branch WHERE id=$1 RETURNING id,((now() AT TIME ZONE 'Asia/Kolkata')::date+205)::text AS start,(now() AT TIME ZONE 'Asia/Kolkata')::date::text AS today`,
        [scope],
      );
      await admin.query(
        "INSERT INTO seat(organization_id,branch_id,label,created_by) SELECT organization_id,id,'WAIT-1','demo:owner' FROM branch WHERE id=$1",
        [scope],
      );
      const create = {
        action: "create",
        name: "Example",
        phone: null,
        consent: false,
        source: "walk-in",
        plan,
        start,
        followUp: today,
        seat: "WAIT-1",
        budget: 9999,
      };
      await send(student, create).expect(403);
      await send(staff, { ...create, consent: true }).expect(400);
      const queue = async (name: string, budget = 9999, day = start) => {
        const { id } = (
          await send(staff, { ...create, name, budget, start: day }).expect(201)
        ).body;
        const move = {
          action: "waiting",
          version: 1,
          id,
          followUp: today,
          reason: null,
        };
        await send(staff, { ...move, action: "contacted" }).expect(409);
        await send(staff, move).expect(201);
        await send(staff, move).expect(409);
        return id;
      };
      const contact = { ...create, consent: true, phone: "+919000000000" };
      const visitor = (await send(staff, contact).expect(201)).body;
      await send(staff, contact).expect(409);
      const revoke = { action: "revoke", id: visitor.id, version: 1 };
      await send(staff, revoke).expect(201);
      assert.equal((await list("new").expect(200)).body.items[0].phone, null);
      await send(staff, {
        ...revoke,
        version: 2,
        action: "trial",
        followUp: today,
        reason: null,
      }).expect(409);
      await send(staff, {
        ...revoke,
        version: 2,
        action: "visit",
        followUp: today,
        reason: null,
      }).expect(201);
      await send(staff, {
        ...revoke,
        version: 3,
        action: "trial",
        followUp: today,
        reason: null,
      }).expect(201);
      await send(staff, {
        ...revoke,
        version: 4,
        action: "completed",
        followUp: today,
        reason: null,
      }).expect(201);
      await send(staff, {
        ...revoke,
        version: 5,
        action: "lost",
        followUp: null,
        reason: "Changed plans",
      }).expect(201);
      await queue("Lower budget", 500);
      const later = new Date(Date.parse(start) + 86400000)
        .toISOString()
        .slice(0, 10);
      const second = await queue("Second", 9999, later),
        first = await queue("First");
      assert.equal((await list("due").expect(200)).body.counts.due, 3);
      assert.deepEqual(
        (await store.dashboard("demo:staff", scope)).admissions,
        { fresh: 0, due: 3, waiting: 3 },
      );
      const match = { action: "match" };
      await send(staff, match).expect(403);
      const policy = {
        action: "policy",
        version: 0,
        paused: true,
        priority: "oldest",
        reason: "Review schedule",
      };
      await send(staff, policy).expect(403);
      await send(owner, { ...policy, reason: " " }).expect(400);
      const nonce = randomUUID();
      await send(owner, policy, nonce).expect(201);
      await send(owner, policy, nonce).expect(201);
      await send(owner, policy).expect(409);
      await send(owner, match).expect(409);
      const paused = (await list("waiting").expect(200)).body;
      assert.equal(paused.rule.paused, true);
      assert.equal(paused.items[1].id, second);
      await send(owner, {
        ...policy,
        version: 1,
        reason: "Soonest opening first",
        paused: false,
        priority: "soonest",
      }).expect(201);
      const resumed = (await list("waiting").expect(200)).body;
      assert.equal(resumed.items[1].id, first);
      assert.equal(resumed.rule.version, 2);
      const offers = await Promise.all([
        send(owner, match),
        send(owner, match),
      ]);
      assert.deepEqual(offers.map((o) => o.status).sort(), [201, 409]);
      assert.equal(offers.find((o) => o.status === 201)!.body.id, first);
      const offered = async () =>
        (await list("offered").expect(200)).body.items;
      assert.equal((await offered())[0].live, true);
      const expired = await admin.query(
        "UPDATE reservation SET expires_at=clock_timestamp()-interval '1 second' WHERE id IN (SELECT unnest(holds) FROM enquiry WHERE id=$1)",
        [first],
      );
      assert.equal(expired.rowCount, 3);
      const admit = {
        action: "admit",
        price: 9999,
        id: first,
        version: 3,
        code: "ENROLLED-1",
      };
      await send(owner, admit).expect(409);
      assert.equal((await send(owner, match).expect(201)).body.id, second);
      await send(owner, { ...admit, id: second, code: "DEMO-001" }).expect(409);
      assert.equal(
        (await offered()).find((v: { id: string }) => v.id === second).live,
        true,
      );
      const key = randomUUID();
      const result = await send(owner, { ...admit, id: second }, key).expect(
        201,
      );
      await send(owner, { ...admit, id: second }, key).expect(201, result.body);
      await send(owner, { ...admit, id: second }).expect(409);
      const converted = (await list("admitted").expect(200)).body;
      assert.equal(converted.items[0].student.code, "ENROLLED-1");
      assert.equal(converted.sources[0].admitted, 1);
      assert.equal(
        (
          await admin.query(
            "SELECT r.id FROM enquiry e JOIN reservation r ON r.membership_id=e.membership_id JOIN fixed_membership m ON m.id=e.membership_id WHERE e.id=$1 AND r.status='reserved' AND m.price_paise=9999 AND m.invoice_number IS NOT NULL",
            [second],
          )
        ).rowCount,
        3,
      );
      assert.deepEqual(await store.db.$queryRaw`SELECT * FROM enquiry`, []);
    },
  );
  await t.test(
    "owner imports validate all rows, commit once and preserve the audit trail",
    async () => {
      const scope = branches[0].id;
      const url = path + "/" + scope + "/students/import";
      const send = (
        token: string,
        rows: object[],
        commit = false,
        key = randomUUID(),
      ) =>
        http
          .post(url)
          .set("Authorization", token)
          .set("Idempotency-Key", key)
          .send({ rows, commit });
      const sample = Array.from({ length: 100 }, (_, i) => ({
        code: "CSV-" + i,
        name: "Local demo student " + i,
      }));
      await send(student, sample).expect(403);
      await send(staff, sample).expect(403);
      await send(owner, [...sample, sample[0]]).expect(400);
      const invalid = await send(
        owner,
        [sample[0], { code: "csv-0", name: "" }],
        true,
      ).expect(200);
      assert.equal(invalid.body.errors.length, 2);
      await send(owner, sample).expect(200, { created: 0, errors: [] });
      const count = async () =>
        Number(
          (
            await admin.query(
              "SELECT count(*) FROM student_profile WHERE branch_id=$1 AND code LIKE 'CSV-%'",
              [scope],
            )
          ).rows[0].count,
        );
      assert.equal(await count(), 0);
      const key = randomUUID();
      await Promise.all([
        send(owner, sample, true, key).expect(200, {
          created: 100,
          errors: [],
        }),
        send(owner, sample, true, key).expect(200, {
          created: 100,
          errors: [],
        }),
      ]);
      await send(owner, [sample[0]], true, key).expect(409);
      const mixed = await send(
        owner,
        [{ code: "CSV-OTHER", name: "Another" }, sample[0]],
        true,
      ).expect(200);
      assert.equal(mixed.body.errors[0].row, 3);
      assert.equal(await count(), 100);
      assert.equal(
        (
          await admin.query(
            "SELECT a.request_id FROM student_audit a JOIN student_profile s ON s.id=a.student_id WHERE s.branch_id=$1 AND s.code LIKE 'CSV-%'",
            [scope],
          )
        ).rowCount,
        100,
      );
    },
  );
  await t.test(
    "fixed transfers and freezes preserve allocation, attendance gates and renewal length",
    async () => {
      const branch = branches[0].id;
      const date = (n: number) =>
        new Date(Date.now() + n * 86400000).toISOString().slice(0, 10);
      const {
        rows: [{ id: profile, version }],
      } = await admin.query(
        "SELECT p.id,b.version FROM student_profile p JOIN branch b ON b.id=p.branch_id WHERE p.branch_id=$1 AND p.linked_principal='demo:student'",
        [branch],
      );
      const { rows: seats } = await admin.query(
        "INSERT INTO seat(organization_id,branch_id,label,created_by) SELECT organization_id,id,'MOVE-'||n,'demo:owner' FROM branch CROSS JOIN generate_series(1,2) n WHERE id=$1 RETURNING id,label",
        [branch],
      );
      const base =
        path + "/" + branch + "/students/" + profile + "/memberships";
      const post = (
        url: string,
        token: string,
        body: object,
        key = randomUUID(),
      ) =>
        http
          .post(url)
          .set("Authorization", token)
          .set("Idempotency-Key", key)
          .send(body);
      const term = (
        await post(base, owner, {
          branchVersion: version,
          start: date(316),
          seatId: seats[0].id,
        }).expect(201)
      ).body;
      const url = base + "/" + term.id + "/changes";
      const send = (token: string, body: object, key = randomUUID()) =>
        post(url, token, body, key);
      const get = () => http.get(url).set("Authorization", student).expect(200);
      const check = async () =>
        (
          await admin.query(
            "SELECT seat_id,status,starts,ends FROM reservation WHERE membership_id=$1 ORDER BY starts",
            [term.id],
          )
        ).rows;
      await http.get(url).set("Authorization", staff).expect(403);
      const policy = {
        action: "policy",
        version: 0,
        maxDays: 2,
        minTerm: 7,
        notice: 2,
      };
      await send(student, policy).expect(403);
      await send(owner, policy).expect(201);
      await send(owner, policy).expect(409);
      assert.equal((await get()).body.policy.maxDays, 2);
      const request = {
        version: 1,
        seat: "MOVE-1",
        reason: "Demo request",
        endExclusive: date(323),
      };
      const transfer = { ...request, action: "transfer", target: "MOVE-2" };
      await send(student, { ...transfer, target: "UNKNOWN" }).expect(409);
      const move = (await send(student, transfer).expect(201)).body;
      const inbox = (token: string) =>
        http
          .get(path + "/" + branch + "/students/changes")
          .set("Authorization", token);
      await inbox(student).expect(403);
      await inbox(staff).expect(403);
      const queue = (await inbox(owner).expect(200)).body;
      assert.equal(queue.items[0].id, move.id);
      assert.equal(queue.items[0].membership.id, term.id);
      assert.equal(queue.items[0].student.phone, undefined);
      const approve = { action: "approve", id: move.id };
      await send(student, approve).expect(403);
      const original = await check();
      const block = async (days: number) => {
        const {
          rows: [{ id }],
        } = await admin.query(
          `INSERT INTO reservation(organization_id,branch_id,seat_id,actor,request_key,starts,ends)
       SELECT organization_id,branch_id,$2,'demo:owner',gen_random_uuid(),starts+$3::int*interval '1 day',ends+$3::int*interval '1 day' FROM reservation WHERE membership_id=$1 ORDER BY starts DESC LIMIT 1 RETURNING id`,
          [term.id, seats[1].id, days],
        );
        return id;
      };
      const clear = (id: string) =>
        admin.query("UPDATE reservation SET status='released' WHERE id=$1", [
          id,
        ]);
      const collision = await block(0);
      await send(owner, approve).expect(409);
      assert.deepEqual(await check(), original);
      await clear(collision);
      const race = await Promise.all([
        send(owner, approve),
        send(owner, approve),
      ]);
      assert.deepEqual(race.map((r) => r.status).sort(), [201, 409]);
      assert.ok((await check()).every((r) => r.seat_id === seats[1].id));
      const freeze = {
        ...request,
        seat: "MOVE-2",
        action: "freeze",
        start: date(317),
        finish: date(318),
      };
      await send(student, { ...freeze, finish: date(319) }).expect(409);
      const withdrawn = (await send(student, freeze).expect(201)).body;
      await send(student, { action: "withdraw", id: withdrawn.id }).expect(201);
      const pending = (await send(student, freeze).expect(201)).body;
      const grant = { action: "approve", id: pending.id };
      const occupied = await block(2);
      await send(owner, grant).expect(409);
      assert.equal((await check()).length, 7);
      assert.equal((await get()).body.endExclusive, date(323));
      await clear(occupied);
      const key = randomUUID();
      await send(owner, grant, key).expect(201);
      await send(owner, grant, key).expect(201);
      const after = await check();
      assert.equal(after.length, 9);
      assert.deepEqual(
        after.map((r) => r.status),
        ["reserved", "blocked", "blocked", ...Array(6).fill("reserved")],
      );
      assert.equal((await get()).body.endExclusive, date(325));
      const next = (
        await post(base + "/" + term.id + "/renewals", owner, {
          allowCredit: false,
          branchVersion: version,
        }).expect(201)
      ).body;
      assert.equal(next.start, date(325));
      assert.equal(next.endExclusive, date(332));
      assert.equal(next.seatId, seats[1].id);
      await send(student, {
        ...request,
        seat: "MOVE-2",
        action: "transfer",
        target: "MOVE-1",
        endExclusive: date(325),
      }).expect(409);
      assert.equal((await get()).body.items.length, 3);
      assert.deepEqual((await inbox(owner).expect(200)).body.items, []);
      await assert.rejects(store.db.$queryRaw`SELECT * FROM member_change`);
    },
  );
  await t.test(
    "voluntary day passes preserve the original booking until an atomic sale",
    async () => {
      const branch = branches[0].id,
        root = path + "/" + branch + "/students",
        url = root + "/day-passes";
      const date = (n: number) =>
        new Date(Date.now() + n * 86400000).toISOString().slice(0, 10);
      const {
        rows: [{ id: profile, version }],
      } = await admin.query(
        "SELECT p.id,b.version FROM student_profile p JOIN branch b ON b.id=p.branch_id WHERE p.branch_id=$1 AND p.linked_principal='demo:student'",
        [branch],
      );
      const {
        rows: [{ id: buyer, code }],
      } = await admin.query(
        "SELECT id,code FROM student_profile WHERE branch_id=$1 AND code='CSV-1'",
        [branch],
      );
      const {
        rows: [{ id: seat }],
      } = await admin.query(
        "INSERT INTO seat(organization_id,branch_id,label,created_by) SELECT organization_id,id,'PASS-1','demo:owner' FROM branch WHERE id=$1 RETURNING id",
        [branch],
      );
      const {
        rows: [{ id: plan }],
      } = await admin.query(
        "INSERT INTO shift_plan(organization_id,branch_id,name,days,opens,closes,branch_version,actor,request_key,request_id,price_paise) SELECT organization_id,id,'Day seat',1,opens,closes,version,'demo:owner',gen_random_uuid(),gen_random_uuid(),6500 FROM branch WHERE id=$1 RETURNING id",
        [branch],
      );
      const post = (
        token: string,
        body: object,
        key = randomUUID(),
        route = url,
      ) =>
        http
          .post(route)
          .set("Authorization", token)
          .set("Idempotency-Key", key)
          .send(body);
      const base = root + "/" + profile + "/memberships";
      const term = (
        await post(
          owner,
          { start: date(341), seatId: seat, branchVersion: version },
          randomUUID(),
          base,
        ).expect(201)
      ).body;
      const read = (token: string, query: object = {}) =>
        http.get(url).set("Authorization", token).query(query);
      const offer = {
        action: "list",
        consent: true,
        term: term.id,
        seat: "PASS-1",
        day: date(342),
        replacement: term.endExclusive,
        opens: term.opens,
        closes: term.closes,
      };
      await read(staff).expect(403);
      await read(student).expect(403);
      await read(student, { term: randomUUID() }).expect(403);
      await post(owner, offer).expect(403);
      await post(student, { ...offer, consent: false }).expect(400);
      await post(student, { ...offer, seat: "PASS-2" }).expect(409);
      const first = (await post(student, offer).expect(201)).body;
      await post(student, { action: "withdraw", id: first.id }).expect(201);
      assert.equal((await read(owner).expect(200)).body.items.length, 0);
      const key = randomUUID();
      const { id } = (await post(student, offer, key).expect(201)).body;
      assert.equal((await post(student, offer, key).expect(201)).body.id, id);
      await post(student, offer).expect(409);
      const available = (await read(owner).expect(200)).body.items;
      assert.equal(available.length, 1);
      assert.equal(available[0].id, id);
      const sale = {
        action: "sell",
        id,
        student: buyer,
        code,
        plan,
        price: 6500,
        allowCredit: true,
      };
      await post(staff, sale).expect(403);
      await post(owner, { ...sale, price: 6501 }).expect(409);
      const {
        rows: [{ id: conflict }],
      } = await admin.query(
        `INSERT INTO reservation(organization_id,branch_id,seat_id,actor,request_key,starts,ends)
     SELECT organization_id,branch_id,seat_id,actor,gen_random_uuid(),starts+interval '1 day',ends+interval '1 day' FROM reservation WHERE membership_id=$1 ORDER BY starts DESC LIMIT 1 RETURNING id`,
        [term.id],
      );
      await post(owner, sale).expect(409);
      assert.equal(
        (
          await admin.query(
            "SELECT id FROM reservation WHERE membership_id=$1 AND status='reserved'",
            [term.id],
          )
        ).rowCount,
        7,
      );
      await admin.query(
        "UPDATE reservation SET status='released' WHERE id=$1",
        [conflict],
      );
      const keys = [randomUUID(), randomUUID()];
      const results = await Promise.all(keys.map((k) => post(owner, sale, k)));
      assert.deepEqual(results.map((r) => r.status).sort(), [201, 409]);
      const i = results.findIndex((r) => r.status === 201);
      await post(owner, sale, keys[i]).expect(201, results[i].body);
      await post(student, { action: "withdraw", id }).expect(409);
      const sold = await read(student, { term: term.id }).expect(200);
      assert.equal(sold.body.items[0].state, "sold");
      assert.doesNotMatch(sold.text, /invoice|buyer|CSV-1/);
      assert.equal((await read(owner)).body.items.length, 0);
      const m = (
        await http.get(base).set("Authorization", student).expect(200)
      ).body.find((r: { id: string }) => r.id === term.id);
      assert.equal(m.purchasedDays, 7);
      assert.equal(m.replacementDay, date(348));
      assert.equal(m.endExclusive, date(349));
      assert.equal(
        (
          await admin.query(
            "SELECT id FROM reservation WHERE membership_id=$1 AND status='reserved'",
            [term.id],
          )
        ).rowCount,
        7,
      );
      assert.equal(
        (
          await admin.query(
            "SELECT r.id FROM reservation r JOIN fixed_membership m ON m.id=r.membership_id JOIN seat_release l ON l.pass_id=m.id WHERE l.id=$1 AND m.student_id=$2 AND m.price_paise=6500 AND m.invoice_number=$3 AND r.status='reserved' AND r.starts=l.starts AND r.ends=l.ends",
            [id, buyer, results[i].body.invoice],
          )
        ).rowCount,
        1,
      );
      const next = (
        await post(
          owner,
          { branchVersion: version, allowCredit: false },
          randomUUID(),
          base + "/" + term.id + "/renewals",
        ).expect(201)
      ).body;
      assert.equal(next.start, date(349));
      assert.equal(next.endExclusive, date(356));
      await assert.rejects(store.db.$queryRaw`SELECT * FROM seat_release`);
    },
  );
  await http.delete("/api/v1/demo").set("Authorization", staff).expect(200);
  await get(staff).expect(401);
  await t.test(
    "restore a logical backup into an empty database and verify data and role isolation",
    async () => {
      assert.ok(testCluster);
      const { base, bin, port } = testCluster;
      const password = readFileSync(join(base, "local.key"), "utf8");
      const archive = join(base, "snapshot.dump");
      for (let i = 0; i < 30; i++) {
        if (
          !(
            await admin.query(
              "SELECT 1 FROM receipt_document WHERE pdf IS NULL",
            )
          ).rowCount
        )
          break;
        await pause(400);
      }
      assert.equal(
        (await admin.query("SELECT 1 FROM receipt_document WHERE pdf IS NULL"))
          .rowCount,
        0,
      );
      assert.equal(
        (await admin.query("SELECT 1 FROM receipt_document")).rowCount,
        (await admin.query("SELECT 1 FROM hall_cash WHERE amount>0")).rowCount,
      );
      const args = [
        "-h",
        "127.0.0.1",
        "-p",
        String(port),
        "-U",
        "postgres",
        "-w",
      ];
      const options = {
        env: { ...process.env, PGPASSWORD: password },
        windowsHide: true,
        timeout: 60000,
      };
      execFileSync(
        join(bin, "pg_dump"),
        [...args, "-Fc", "-f", archive, "postgres"],
        options,
      );
      await admin.query("CREATE DATABASE restore_drill TEMPLATE template0");
      execFileSync(
        join(bin, "pg_restore"),
        [...args, "--single-transaction", "-d", "restore_drill", archive],
        options,
      );
      const restored = new Client({
        host: "127.0.0.1",
        port,
        user: "postgres",
        password,
        database: "restore_drill",
      });
      await restored.connect();
      try {
        for (const table of [
          "branch",
          "branch_access",
          "student_profile",
          "fixed_membership",
          "reservation",
          "attendance_session",
          "departure_correction",
          "staff_event",
          "hall_cash",
          "cash_close",
          "drawer_entry",
          "hall_transfer",
          "sandbox_order",
          "sandbox_event",
          "receipt_document",
          "reminder_preference",
          "fee_reminder",
          "renewal_request",
          "service_ticket",
          "ticket_activity",
          "ticket_photo",
          "locker",
          "locker_booking",
          "locker_event",
          "student_import",
          "enquiry",
          "enquiry_activity",
          "queue_rule",
          "member_change",
          "freeze_rule",
          "change_event",
          "release_event",
          "seat_release",
        ]) {
          const sql = `SELECT to_jsonb(t) AS item FROM ${table} t ORDER BY to_jsonb(t)`;
          const source = (await admin.query(sql)).rows;
          assert.ok(source.length > 0, table);
          assert.deepEqual((await restored.query(sql)).rows, source, table);
        }
        await restored.query("SET ROLE lefyi_app");
        assert.equal(
          (await restored.query("SELECT receipt_id FROM receipt_document"))
            .rowCount,
          0,
        );
        assert.equal(
          (await restored.query("SELECT id FROM student_profile")).rowCount,
          0,
        );
        await restored.query(
          "SELECT set_config('app.principal','demo:student',false)",
        );
        assert.equal(
          (await restored.query("SELECT id FROM student_profile")).rowCount,
          1,
        );
        await assert.rejects(
          restored.query("DELETE FROM staff_event WHERE false"),
          { code: "42501" },
        );
      } finally {
        await restored.end();
      }
    },
  );
});
