import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  NotFoundException,
} from "@nestjs/common";
import { createHash, randomUUID } from "node:crypto";
import { Prisma } from "@prisma/client";
import { Memberships, Access } from "./memberships";

const id = (v: unknown): v is string =>
  typeof v === "string" &&
  /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i.test(
    v,
  );
function date(v: unknown): v is string {
  return (
    typeof v === "string" &&
    /^20\d\d-\d\d-\d\d$/.test(v) &&
    Number.isFinite(Date.parse(v)) &&
    new Date(v).toISOString().startsWith(v)
  );
}
function clean(v: unknown): v is string {
  return (
    typeof v === "string" &&
    v.trim().length > 0 &&
    v.length <= 100 &&
    !/[\p{Cc}\p{Cs}]/u.test(v)
  );
}
type Row = {
  id: string;
  stage: string;
  version: number;
  follow_up: Date | null;
};
const stages = [
  "new",
  "contacted",
  "visit",
  "trial",
  "completed",
  "waiting",
  "offered",
  "admitted",
  "lost",
];
export class Admissions extends Memberships {
  list(actor: string, branch: string, q: Record<string, unknown>) {
    const { view = "open", offset = "0" } = q;
    if (
      typeof view !== "string" ||
      !["open", "due", "all", ...stages].includes(view) ||
      typeof offset !== "string" ||
      !/^\d{1,5}$/.test(offset) ||
      Object.keys(q).some((k) => !["view", "offset"].includes(k))
    )
      throw new BadRequestException();
    return this.run(actor, branch, async (tx, s) => {
      if (s.role === "student") throw new ForbiddenException();
      const rule = await this.rule(tx, branch);
      const ordering = Prisma.sql`CASE WHEN ${view}='waiting' AND ${rule.priority}='soonest' THEN start END,CASE WHEN ${view}='waiting' THEN queued_at END,CASE WHEN ${view}='waiting' THEN id END,due DESC,"followUp",created_at,id`;
      const [result] = await tx.$queryRaw<
        {
          items: unknown[];
          counts: Record<string, number>;
          sources: unknown[];
        }[]
      >`
 WITH leads AS MATERIALIZED (
 SELECT e.id,e.name,CASE WHEN e.consent THEN e.phone END AS phone,e.consent,e.source,e.seat_label AS "preferredSeat",e.budget,e.start_day AS start,e.follow_up AS "followUp",e.stage,e.version,e.reason,e.attempts,
 e.assignee=${actor} AS mine,e.queued_at,e.created_at,e.student_id,e.seat_id,e.expires_at,e.holds,e.plan_id,
 coalesce(e.follow_up<=(now() AT TIME ZONE ${s.zone})::date AND e.stage NOT IN ('lost','admitted'),false) AS due
 FROM enquiry e WHERE e.branch_id=${branch}::uuid),
 page AS (SELECT * FROM leads WHERE CASE ${view} WHEN 'all' THEN true WHEN 'open' THEN stage NOT IN ('lost','admitted') WHEN 'due' THEN due ELSE stage=${view} END
 ORDER BY ${ordering} LIMIT 26 OFFSET ${Number(offset)}::int),
 details AS (SELECT p.*,sp.name AS plan,sp.days,sp.price_paise AS price,to_char(sp.opens,'HH24:MI') AS opens,to_char(sp.closes,'HH24:MI') AS closes,
 st.label AS seat,to_char(p.expires_at AT TIME ZONE ${s.zone},'YYYY-MM-DD HH24:MI:SS') AS expiry,
 p.stage='offered' AND p.expires_at>clock_timestamp() AND (SELECT count(*) FROM reservation r WHERE r.id=ANY(p.holds) AND r.status='hold' AND r.expires_at>clock_timestamp())=sp.days AS live,
 CASE WHEN p.queued_at IS NOT NULL THEN floor(extract(epoch FROM now()-p.queued_at)/86400)::int END AS "waitDays",
 (SELECT jsonb_build_object('id',id,'code',code,'name',name,'version',version,'archived',archived) FROM student_profile WHERE id=p.student_id) AS student
 FROM page p JOIN shift_plan sp ON sp.id=p.plan_id LEFT JOIN seat st ON st.id=p.seat_id)
 SELECT coalesce((SELECT jsonb_agg(to_jsonb(d)-ARRAY['holds','seat_id','student_id','plan_id','created_at','expires_at','queued_at'] ORDER BY ${ordering}) FROM details d),'[]') items,
 (SELECT jsonb_build_object('due',count(*) FILTER(WHERE due),'open',count(*) FILTER(WHERE stage NOT IN ('lost','admitted')),'all',count(*))||coalesce((SELECT jsonb_object_agg(stage,n) FROM (SELECT stage,count(*) n FROM leads GROUP BY stage)c),'{}') FROM leads) counts,
 coalesce((SELECT jsonb_agg(t ORDER BY source) FROM (SELECT source,count(*) total,count(*) FILTER(WHERE stage='admitted') admitted FROM leads GROUP BY source)t),'[]') sources`;
      return {
        ...result,
        rule,
        items: result.items.slice(0, 25),
        more: result.items.length > 25,
      };
    });
  }
  private async rule(tx: Prisma.TransactionClient, branch: string) {
    const [current] = await tx.$queryRaw<
      { version: number; paused: boolean; priority: string }[]
    >`SELECT version,paused,priority FROM queue_rule WHERE branch_id=${branch}::uuid ORDER BY version DESC LIMIT 1`;
    return current ?? { version: 0, paused: false, priority: "oldest" };
  }
  change(actor: string, branch: string, key: string, body: unknown) {
    if (!id(key) || !body || typeof body !== "object" || Array.isArray(body))
      throw new BadRequestException();
    const data = body as Record<string, unknown>;
    const { action } = data;
    const keys = Object.keys(data).sort();
    const exact = (names: string) => {
      if (keys.join(",") !== names.split(" ").sort().join(","))
        throw new BadRequestException();
    };
    const digest = createHash("sha256")
      .update(JSON.stringify(data, keys))
      .digest("hex");
    if (
      typeof action !== "string" ||
      Object.values(data).some((v) => typeof v === "object" && v !== null)
    )
      throw new BadRequestException();
    return this.run(actor, branch, async (tx, s) => {
      if (
        s.role === "student" ||
        (["match", "admit", "policy"].includes(action) && s.role !== "owner")
      )
        throw new ForbiddenException();
      await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtextextended(${branch}::uuid::text,42))`;
      if (action === "policy") {
        exact("action version priority paused reason");
        const { version, priority, paused, reason } = data;
        if (
          typeof version !== "number" ||
          !Number.isInteger(version) ||
          version < 0 ||
          version > 2147483646 ||
          typeof paused !== "boolean" ||
          !clean(reason) ||
          (priority !== "oldest" && priority !== "soonest")
        )
          throw new BadRequestException();
        const [previous] = await tx.$queryRaw<
          { same: boolean }[]
        >`SELECT branch_id=${branch}::uuid AND version=${version + 1} AND paused=${paused} AND priority=${priority} AND reason=${reason.trim()} AS same FROM queue_rule WHERE actor=${actor} AND nonce=${key}::uuid`;
        if (previous && !previous.same) throw new ConflictException();
        if (!previous) {
          if ((await this.rule(tx, branch)).version !== version)
            throw new ConflictException();
          const count =
            await tx.$executeRaw`INSERT INTO queue_rule(branch_id,organization_id,version,actor,nonce,paused,priority,reason) VALUES(${branch}::uuid,${s.org}::uuid,${version + 1}::int,${actor},${key}::uuid,${paused},${priority},${reason.trim()}) ON CONFLICT DO NOTHING`;
          if (!count) throw new ConflictException();
        }
        return { id: branch, version: version + 1, stage: "waiting" };
      }
      const [prior] = await tx.$queryRaw<
        {
          id: string;
          digest: string;
          version: number;
          stage: string;
          branch: string;
        }[]
      >`SELECT enquiry_id AS id,digest,version,stage,branch_id AS branch FROM enquiry_activity WHERE actor=${actor} AND nonce=${key}::uuid`;
      if (prior) {
        if (prior.digest !== digest || prior.branch !== branch)
          throw new ConflictException();
        return { id: prior.id, version: prior.version, stage: prior.stage };
      }
      let row: Row | undefined;
      if (action === "create") {
        exact(
          "action name phone consent source seat budget plan start followUp",
        );
        const {
          name,
          phone,
          consent,
          source,
          seat,
          budget,
          plan,
          start,
          followUp,
        } = data;
        if (
          !clean(name) ||
          !id(plan) ||
          !date(start) ||
          !date(followUp) ||
          followUp > start ||
          typeof consent !== "boolean" ||
          (consent && !phone) ||
          (phone !== null &&
            (typeof phone !== "string" || !/^\+91[6-9]\d{9}$/.test(phone))) ||
          (seat !== null &&
            (typeof seat !== "string" ||
              !/^[A-Z0-9][A-Z0-9-]{0,15}$/.test(seat))) ||
          (budget !== null &&
            (typeof budget !== "number" ||
              !Number.isInteger(budget) ||
              budget < 0 ||
              budget > 99999999)) ||
          typeof source !== "string" ||
          !["walk-in", "referral", "phone", "online"].includes(source)
        )
          throw new BadRequestException();
        [row] = await tx.$queryRaw<
          Row[]
        >`INSERT INTO enquiry(organization_id,branch_id,assignee,name,phone,consent,source,plan_id,start_day,seat_label,budget,follow_up)
 SELECT organization_id,branch_id,${actor},${name.trim().normalize("NFC")},${phone},${consent},${source},id,${start}::date,${seat},${budget}::int,${followUp}::date FROM shift_plan
 WHERE id=${plan}::uuid AND branch_id=${branch}::uuid AND branch_version=${s.version}
 AND ${start}::date BETWEEN (now() AT TIME ZONE ${s.zone})::date+1 AND (now() AT TIME ZONE ${s.zone})::date+366-days
 AND (${seat}::text IS NULL OR EXISTS(SELECT FROM seat WHERE label=${seat} AND branch_id=${branch}::uuid))
 ON CONFLICT DO NOTHING RETURNING id,stage,version,follow_up`;
      } else if (action === "match") {
        exact("action");
        row = await this.match(tx, s, actor, branch);
      } else {
        const { id: lead, version } = data;
        if (
          !id(lead) ||
          typeof version !== "number" ||
          !Number.isSafeInteger(version) ||
          version < 1
        )
          throw new BadRequestException();
        const [e] = await tx.$queryRaw<
          (Row & {
            name: string;
            phone: string | null;
            plan: string;
            start: string;
            seat: string;
            holds: string[];
            attempts: number;
            live: boolean;
            price: number;
            today: string;
            consent: boolean;
          })[]
        >`SELECT e.id,e.stage,e.version,e.name,e.phone,e.consent,e.plan_id AS plan,e.start_day::text AS start,e.seat_id AS seat,e.holds,e.attempts,e.follow_up,p.price_paise AS price,
 (now() AT TIME ZONE ${s.zone})::date::text AS today, e.expires_at>clock_timestamp() AS live
 FROM enquiry e JOIN shift_plan p ON p.id=e.plan_id WHERE e.id=${lead}::uuid AND e.branch_id=${branch}::uuid FOR UPDATE OF e`;
        if (!e) throw new NotFoundException();
        if (e.version !== version || ["lost", "admitted"].includes(e.stage))
          throw new ConflictException();
        if (action === "revoke") {
          exact("action id version");
          [row] = await tx.$queryRaw<
            Row[]
          >`UPDATE enquiry SET consent=false,version=version+1 WHERE id=${lead}::uuid AND consent RETURNING id,stage,version,follow_up`;
        } else if (action === "admit") {
          exact("action id version code price");
          const { code, price } = data;
          if (
            typeof code !== "string" ||
            !/^[A-Z0-9][A-Z0-9-]{0,19}$/.test(code)
          )
            throw new BadRequestException();
          if (e.stage !== "offered" || !e.live || price !== e.price)
            throw new ConflictException();
          await this.release(tx, branch, e.seat, e.holds, true);
          await tx.$executeRaw`SELECT set_config('app.request_id',gen_random_uuid()::text,true)`;
          const [student] = await tx.$queryRaw<
            { id: string }[]
          >`INSERT INTO student_profile(organization_id,branch_id,code,name,phone,created_by,request_key)
 SELECT ${s.org}::uuid,${branch}::uuid,${code},${e.name},${e.consent ? e.phone : null},${actor},gen_random_uuid()
 WHERE NOT EXISTS(SELECT FROM student_profile WHERE branch_id=${branch}::uuid AND phone=${e.phone})
 ON CONFLICT DO NOTHING RETURNING id`;
          if (!student) throw new ConflictException();
          const term = await this.admitInTransaction(
            tx,
            s,
            actor,
            branch,
            student.id,
            randomUUID(),
            randomUUID(),
            {
              seatId: e.seat,
              planId: e.plan,
              start: e.start,
              branchVersion: s.version,
            },
          );
          [row] = await tx.$queryRaw<
            Row[]
          >`UPDATE enquiry SET stage='admitted',student_id=${student.id}::uuid,membership_id=${term.id}::uuid,version=version+1,follow_up=NULL WHERE id=${lead}::uuid RETURNING id,stage,version,follow_up`;
        } else {
          exact("action id version followUp reason");
          const { followUp, reason } = data;
          const next: Record<string, string[]> = {
            new: ["contacted", "visit", "waiting"],
            contacted: ["visit", "trial", "waiting"],
            visit: ["trial", "waiting"],
            trial: ["completed", "waiting"],
            completed: ["waiting"],
            waiting: [],
            offered: ["waiting"],
          };
          if (
            action !== "lost" &&
            action !== "follow" &&
            !next[e.stage].includes(action)
          )
            throw new ConflictException();
          if (action === "contacted" && !e.consent)
            throw new ConflictException();
          if (action === "lost" ? !clean(reason) : reason !== null)
            throw new BadRequestException();
          if (
            action === "lost"
              ? followUp !== null
              : !date(followUp) || followUp < e.today || followUp > e.start
          )
            throw new BadRequestException();
          if (action === "waiting" && e.attempts >= 3)
            throw new ConflictException();
          if (e.stage === "offered" && action !== "follow") {
            if (s.role !== "owner") throw new ForbiddenException();
            await this.release(tx, branch, e.seat, e.holds, false);
          }
          const stage = action === "follow" ? e.stage : action;
          [row] = await tx.$queryRaw<
            Row[]
          >`UPDATE enquiry SET stage=${stage},version=version+1,follow_up=${followUp}::date,reason=${reason},
 queued_at=CASE WHEN ${action}='waiting' THEN clock_timestamp() ELSE queued_at END,
 holds=CASE WHEN ${stage}='offered' THEN holds END,expires_at=CASE WHEN ${stage}='offered' THEN expires_at END,seat_id=CASE WHEN ${stage}='offered' THEN seat_id END
 WHERE id=${lead}::uuid RETURNING id,stage,version,follow_up`;
        }
      }
      if (!row) throw new ConflictException();
      await tx.$executeRaw`INSERT INTO enquiry_activity(actor,nonce,digest,branch_id,enquiry_id,version,stage,follow_up) VALUES(${actor},${key}::uuid,${digest},${branch}::uuid,${row.id}::uuid,${row.version}::int,${row.stage},${row.follow_up}::date)`;
      return { id: row.id, version: row.version, stage: row.stage };
    });
  }
  private async release(
    tx: Prisma.TransactionClient,
    branch: string,
    seat: string,
    holds: string[],
    strict: boolean,
  ) {
    const [{ released }] = await tx.$queryRaw<
      { released: number }[]
    >`WITH targets AS MATERIALIZED (
      SELECT id FROM reservation WHERE id IN (${Prisma.join(holds.map((h) => Prisma.sql`${h}::uuid`))})
      AND branch_id=${branch}::uuid AND seat_id=${seat}::uuid AND status='hold' AND expires_at>clock_timestamp()
      ORDER BY starts
    ) SELECT count(*)::int AS released FROM targets WHERE release_capacity(${branch}::uuid,${seat}::uuid,id)`;
    if (strict && released !== holds.length) throw new ConflictException();
  }
  private async match(
    tx: Prisma.TransactionClient,
    s: Access,
    actor: string,
    branch: string,
  ) {
    const rule = await this.rule(tx, branch);
    if (rule.paused) throw new ConflictException();
    const [pick] = await tx.$queryRaw<
      { id: string; seat: string; days: number }[]
    >`
 SELECT e.id,unit.id AS seat,p.days FROM enquiry e JOIN shift_plan p ON p.id=e.plan_id
 CROSS JOIN LATERAL (
 SELECT u.id FROM seat u WHERE u.branch_id=e.branch_id AND (e.seat_label IS NULL OR u.label=e.seat_label)
 AND NOT EXISTS(SELECT FROM reservation r CROSS JOIN generate_series(0,p.days-1) i
 WHERE r.seat_id=u.id AND r.status IN ('reserved','blocked','hold') AND (r.status<>'hold' OR r.expires_at>clock_timestamp())
 AND tstzrange(r.starts,r.ends,'[)') && tstzrange((e.start_day+i+p.opens) AT TIME ZONE ${s.zone},(e.start_day+i+(p.closes<p.opens)::int+p.closes) AT TIME ZONE ${s.zone},'[)'))
 ORDER BY u.label LIMIT 1) unit
 WHERE e.branch_id=${branch}::uuid AND e.stage='waiting' AND e.attempts<3 AND p.branch_version=${s.version}
 AND (e.budget IS NULL OR p.price_paise<=e.budget) AND e.start_day>(now() AT TIME ZONE ${s.zone})::date
 AND NOT EXISTS(SELECT FROM branch_closure c WHERE c.branch_id=e.branch_id AND c.removed_at IS NULL AND c.closed_on>=e.start_day AND c.closed_on<e.start_day+p.days+(p.closes<p.opens AND p.closes<>'00:00')::int)
 ORDER BY CASE WHEN ${rule.priority}='soonest' THEN e.start_day END,e.queued_at,e.id LIMIT 1 FOR UPDATE OF e`;
    if (!pick) throw new ConflictException();
    await tx.$executeRaw`UPDATE reservation SET status='expired',updated_at=now() WHERE seat_id=${pick.seat}::uuid AND status='hold' AND expires_at<=clock_timestamp()`;
    const [row] = await tx.$queryRaw<Row[]>`WITH held AS (
 INSERT INTO reservation(organization_id,branch_id,seat_id,actor,request_key,starts,ends)
 SELECT e.organization_id,e.branch_id,${pick.seat}::uuid,${actor},gen_random_uuid(),(e.start_day+i+p.opens) AT TIME ZONE ${s.zone},
 (e.start_day+i+(p.closes<p.opens)::int+p.closes) AT TIME ZONE ${s.zone}
 FROM enquiry e JOIN shift_plan p ON p.id=e.plan_id CROSS JOIN generate_series(0,p.days-1) i WHERE e.id=${pick.id}::uuid ORDER BY i ON CONFLICT DO NOTHING RETURNING id,expires_at)
 UPDATE enquiry SET stage='offered',attempts=attempts+1,version=version+1,seat_id=${pick.seat}::uuid,holds=(SELECT array_agg(id) FROM held),expires_at=(SELECT min(expires_at) FROM held)
 WHERE id=${pick.id}::uuid AND (SELECT count(*) FROM held)=${pick.days} RETURNING id,stage,version,follow_up`;
    if (!row) throw new ConflictException();
    return row;
  }
}
