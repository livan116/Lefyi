import "reflect-metadata";
import { Workspaces } from "./workspaces";
import { randomUUID } from "node:crypto";
import assert from "node:assert/strict";
import { local } from "./local";
import { Students } from "./students";
import { Capacity } from "./capacity";

const seed = `
CREATE TEMP TABLE pilot_sites AS
 WITH orgs AS (INSERT INTO organization(name) SELECT 'Pilot '||i FROM generate_series(1,50) i RETURNING id),
 sites AS (INSERT INTO branch(organization_id,name,opens,closes)
 SELECT id,'Site '||i,'06:00','22:00' FROM orgs CROSS JOIN generate_series(1,2) i RETURNING id,organization_id)
 SELECT * FROM sites;
INSERT INTO branch_access(principal,organization_id,branch_id,role)
 SELECT 'pilot:'||id||':'||i,organization_id,id,'owner' FROM pilot_sites CROSS JOIN generate_series(1,5) i;
INSERT INTO seat(organization_id,branch_id,label,created_by)
 SELECT organization_id,id,'S'||i,'pilot:'||id||':1' FROM pilot_sites CROSS JOIN generate_series(1,200) i;
DO $$
DECLARE b record; actor text;
BEGIN
 FOR b IN SELECT * FROM pilot_sites LOOP
  actor:='pilot:'||b.id||':1';
  PERFORM set_config('app.principal',actor,true);
  FOR i IN 1..200 LOOP
   PERFORM set_config('app.request_id',gen_random_uuid()::text,true);
   INSERT INTO student_profile(organization_id,branch_id,code,name,created_by,request_key)
    VALUES(b.organization_id,b.id,'M'||i,'Member '||i,actor,gen_random_uuid());
  END LOOP;
 END LOOP;
END $$;
INSERT INTO shift_plan(organization_id,branch_id,name,opens,closes,days,branch_version,actor,request_id,request_key,price_paise)
 SELECT organization_id,id,'Morning','07:00','12:00',28,1,'pilot:'||id||':1',gen_random_uuid(),gen_random_uuid(),50000 FROM pilot_sites;
-- One current floating term per profile and a rotating sample of older terms.
INSERT INTO fixed_membership(organization_id,branch_id,student_id,seat_label,plan_version,plan_id,plan_name,price_paise,first_day,end_exclusive,opens,closes,zone,actor,request_key,request_id,created_at)
 SELECT p.organization_id,p.branch_id,p.id,'Floating',s.id::text,s.id,s.name,s.price_paise,
 current_date-1-30*i,current_date+27-30*i,s.opens,s.closes,'Asia/Kolkata',s.actor,gen_random_uuid(),gen_random_uuid(),now()-(1+30*i)*interval '1 day'
 FROM student_profile p JOIN shift_plan s USING(organization_id,branch_id)
 CROSS JOIN generate_series(0,11) i WHERE CASE WHEN p.created_by LIKE 'pilot:%' THEN i=0 OR substring(p.code from 2)::int%10=i%10 ELSE false END;
INSERT INTO hall_cash(organization_id,branch_id,student_id,membership_id,actor,request_key,request_id,amount,balance_before,recorded_at)
 SELECT organization_id,branch_id,student_id,id,actor,gen_random_uuid(),gen_random_uuid(),price_paise,price_paise,created_at
 FROM fixed_membership WHERE actor LIKE 'pilot:%' AND end_exclusive < current_date;
-- Keep asynchronous PDF rendering outside the timed service workload.
UPDATE receipt_document SET next_attempt=now()+interval '1 day';
ANALYZE;`;

async function run() {
  process.env.NODE_ENV = "test";
  const { admin, testCluster, store, close } = await local();
  try {
    assert(testCluster);
    await admin.query(seed);
    const { rows } = await admin.query<{
      actor: string;
      branch: string;
      seat: string;
      day: string;
    }>(`
 SELECT a.principal actor,a.branch_id branch,s.id seat, (current_date+3)::text AS day
 FROM branch_access a JOIN seat s USING(branch_id,organization_id)
 WHERE a.principal LIKE 'pilot:%' AND s.label='S'||right(a.principal,1)
 ORDER BY right(a.principal,1),a.branch_id`);
    assert.equal(rows.length, 500);
    const students = new Students(store.db),
      capacity = new Capacity(store.db);
    console.log(
      "50 orgs, 100 branches, 20k profiles, 42k floating terms, 22k payments, 20k seats, pool limit",
      Workspaces.poolLimit,
    );
    async function burst(
      name: string,
      n: number,
      target: number,
      fn: (user: (typeof rows)[number], round: number) => Promise<void>,
    ) {
      const times: number[] = [];
      let errors = 0;
      const cpu = process.cpuUsage(),
        start = performance.now();
      await Promise.all(
        rows.slice(0, n).map(async (user) => {
          for (let i = 0; i < 2; i++) {
            const t = performance.now();
            try {
              await fn(user, i);
            } catch (e) {
              if (!errors++) console.error(String(e).slice(0, 300));
            }
            times.push(performance.now() - t);
          }
        }),
      );
      const elapsed = performance.now() - start;
      const usage = process.cpuUsage(cpu);
      const p95 = times.sort((a, b) => a - b)[
        Math.ceil(times.length * 0.95) - 1
      ];
      console.log({
        name,
        users: n,
        operations: times.length,
        errors,
        p95ms: Math.ceil(p95),
        target,
        successfulPerSecond: Math.round(
          ((times.length - errors) * 1000) / elapsed,
        ),
        nodeCpuMs: Math.round((usage.user + usage.system) / 1000),
      });
      return !errors && p95 <= target;
    }
    const warmup = performance.now();
    await Promise.all(
      rows
        .slice(0, Workspaces.poolLimit)
        .map(({ actor, branch }) =>
          students.search(actor, branch, randomUUID(), { query: "Member 1" }),
        ),
    );
    console.log({ poolWarmupMs: Math.ceil(performance.now() - warmup) });
    for (const n of [50, 500]) {
      const list = await burst(
        "directory",
        n,
        300,
        async ({ actor, branch }) => {
          const result = await students.search(actor, branch, randomUUID(), {
            query: "Member 1",
          });
          assert.equal(result.items.length, 25);
        },
      );
      const dashboard = await burst(
        "dashboard",
        n,
        300,
        async ({ actor, branch }) => {
          const result = await store.dashboard(actor, branch);
          assert.equal(result.seats, 200);
          assert.ok(
            "finances" in result &&
              result.finances?.outstandingPaise === 10000000,
          );
        },
      );
      const holds = await burst(
        "hold",
        n,
        800,
        async ({ actor, branch, seat, day }, round) => {
          const hour = (n === 50 ? 13 : 16) + round;
          const result = await capacity.hold(
            actor,
            branch,
            seat,
            randomUUID(),
            {
              start: day + "T" + hour + ":00",
              end: day + "T" + (hour + 1) + ":00",
            },
          );
          assert.equal(result.status, "hold");
        },
      );
      if (!list || !dashboard || !holds) {
        process.exitCode = 1;
        break;
      }
    }
  } finally {
    await close();
  }
}
void run().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
