import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  NotFoundException,
  UnprocessableEntityException,
} from "@nestjs/common";
import { Prisma, PrismaClient } from "@prisma/client";
import { parseHours } from "./hours";
import { checkClosures } from "./closures";

type Plan = {
  pricePaise: number;
  id: string;
  name: string;
  days: number;
  opens: string;
  closes: string;
};
const planFields = Prisma.sql`id,name,days,price_paise AS "pricePaise",to_char(opens,'HH24:MI') AS opens,to_char(closes,'HH24:MI') AS closes`;
function planKey(value: unknown) {
  if (value === undefined) return null;
  if (
    typeof value !== "string" ||
    !/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(
      value,
    )
  )
    throw new BadRequestException();
  return value.toLowerCase();
}
function minutes(v: string) {
  return Number(v.slice(0, 2)) * 60 + Number(v.slice(3));
}
function span(start: string, end: string) {
  return (minutes(end) - minutes(start) + 1440) % 1440;
}

export type Access = {
  org: string;
  role: string;
  zone: string;
  version: number;
  configured: boolean;
  opens: string;
  closes: string;
};
type Membership = {
  renews: string | null;
  invoiceNumber: string | null;
  id: string;
  studentId: string;
  seatId: string | null;
  seat: string;
  start: string;
  endExclusive: string;
  opens: string;
  closes: string;
  zone: string;
  status: string;
  planVersion: string;
  pricePaise: number;
};
const columns = Prisma.sql`id,student_id AS "studentId",seat_id AS "seatId",seat_label AS seat,plan_name AS "planName",plan_version AS "planVersion",price_paise AS "pricePaise",
 to_char(first_day,'YYYY-MM-DD') AS start,to_char(end_exclusive,'YYYY-MM-DD') AS "endExclusive",
 to_char(opens,'HH24:MI') AS opens,to_char(closes,'HH24:MI') AS closes,zone,
 renews,invoice_number AS "invoiceNumber",currency,discount_paise AS "discountPaise",tax_paise AS "taxPaise",
 purchased_days AS "purchasedDays",to_char(frozen_from,'YYYY-MM-DD') AS "frozenFrom",to_char(frozen_until,'YYYY-MM-DD') AS "frozenUntil",to_char(replacement_day,'YYYY-MM-DD') AS "replacementDay",
 CASE WHEN now() < ((first_day+opens) AT TIME ZONE zone) THEN 'scheduled'
 WHEN now()>=((frozen_from+opens) AT TIME ZONE zone) AND now()<((frozen_until+opens) AT TIME ZONE zone) THEN 'frozen'
 WHEN now() >= ((end_exclusive-1+(closes<opens)::int+closes) AT TIME ZONE zone) THEN 'expired'
 ELSE 'active' END AS status`;

function validDay(start: unknown): start is string {
  return (
    typeof start === "string" &&
    /^\d{4}-\d\d-\d\d$/.test(start) &&
    Number.isFinite(Date.parse(start)) &&
    new Date(start).toISOString().slice(0, 10) === start &&
    !start.startsWith("0000")
  );
}
function admissionInput(body: unknown) {
  if (
    !body ||
    typeof body !== "object" ||
    ![
      "branchVersion,seatId,start",
      "branchVersion,planId,seatId,start",
    ].includes(Object.keys(body).sort().join(","))
  )
    throw new BadRequestException();
  const { branchVersion, seatId, start } = body as Record<string, unknown>;
  if (
    typeof branchVersion !== "number" ||
    !Number.isSafeInteger(branchVersion) ||
    branchVersion < 1 ||
    (seatId !== null && !planKey(seatId)) ||
    !validDay(start)
  )
    throw new BadRequestException();
  return {
    branchVersion,
    seatId: seatId === null ? null : planKey(seatId),
    start,
    planId: planKey((body as Record<string, unknown>).planId),
  };
}

export class Memberships {
  constructor(private db: PrismaClient) {}
  protected run<T>(
    actor: string,
    branch: string,
    fn: (tx: Prisma.TransactionClient, access: Access) => Promise<T>,
  ) {
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
      await tx.$executeRaw`SELECT pg_advisory_xact_lock_shared(hashtextextended(${branch}::uuid::text,0))`;
      const [access] = await tx.$queryRaw<
        Access[]
      >`SELECT a.organization_id AS org,a.role,b.zone,b.version,b.opens IS NOT NULL AS configured,to_char(b.opens,'HH24:MI') AS opens,to_char(b.closes,'HH24:MI') AS closes
 FROM branch_access a JOIN branch b ON b.organization_id=a.organization_id AND b.id=a.branch_id
 WHERE a.branch_id=${branch}::uuid AND a.principal=${actor} AND a.revoked_at IS NULL`;
      if (!access) throw new NotFoundException();
      return fn(tx, access);
    });
  }

  plans(actor: string, branch: string) {
    return this.run(actor, branch, async (tx, s) => {
      if (s.role === "student") throw new ForbiddenException();
      return tx.$queryRaw<
        Plan[]
      >`SELECT ${planFields} FROM shift_plan WHERE branch_id=${branch}::uuid AND branch_version=${s.version} ORDER BY name LIMIT 100`;
    });
  }
  createPlan(
    actor: string,
    branch: string,
    key: string,
    request: string,
    body: unknown,
  ) {
    if (
      !body ||
      typeof body !== "object" ||
      ![
        "closes,days,name,opens,version",
        "closes,days,name,opens,pricePaise,version",
      ].includes(Object.keys(body).sort().join(","))
    )
      throw new BadRequestException();
    const {
      name,
      days,
      opens,
      closes,
      version,
      pricePaise = 0,
    } = body as Plan & {
      version: number;
    };
    parseHours({ opens, closes, version });
    if (
      typeof name !== "string" ||
      !Number.isSafeInteger(pricePaise) ||
      pricePaise < 0 ||
      pricePaise > 99999999 ||
      !name.trim() ||
      name.length > 60 ||
      /[\p{Cc}\p{Cs}]/u.test(name) ||
      !Number.isInteger(days) ||
      days < 1 ||
      days > 365
    )
      throw new BadRequestException();
    const label = name.trim().normalize("NFC");
    return this.run(actor, branch, async (tx, s) => {
      if (s.role !== "owner") throw new ForbiddenException();
      if (!s.configured || s.version !== version) throw new ConflictException();
      if (span(s.opens, opens) + span(opens, closes) > span(s.opens, s.closes))
        throw new UnprocessableEntityException();
      const [saved] = await tx.$queryRaw<
        Plan[]
      >`INSERT INTO shift_plan(organization_id,branch_id,name,days,opens,closes,branch_version,actor,request_key,request_id,price_paise)
      VALUES(${s.org}::uuid,${branch}::uuid,${label},${days}::integer,${opens}::time,${closes}::time,${version},${actor},${key}::uuid,${request}::uuid,${pricePaise}::int)
      ON CONFLICT DO NOTHING RETURNING ${planFields}`;
      if (saved) return saved;
      const [prior] = await tx.$queryRaw<
        Plan[]
      >`SELECT ${planFields} FROM shift_plan WHERE branch_id=${branch}::uuid AND actor=${actor} AND request_key=${key}::uuid AND branch_version=${version}`;
      if (
        !prior ||
        prior.name !== label ||
        prior.days !== days ||
        prior.pricePaise !== pricePaise ||
        prior.opens !== opens ||
        prior.closes !== closes
      )
        throw new ConflictException();
      return prior;
    });
  }
  private async resolve(
    tx: Prisma.TransactionClient,
    s: Access,
    branch: string,
    planId: string | null,
  ) {
    if (!planId)
      return {
        id: "pilot-week-v1",
        name: "Pilot week",
        pricePaise: 0,
        days: 7,
        opens: s.opens,
        closes: s.closes,
      };
    const [plan] = await tx.$queryRaw<
      Plan[]
    >`SELECT ${planFields} FROM shift_plan WHERE id=${planId}::uuid AND branch_id=${branch}::uuid AND branch_version=${s.version}`;
    if (!plan) throw new ConflictException();
    return plan;
  }
  weeklySeats(actor: string, branch: string, start: string, planId?: string) {
    if (!validDay(start)) throw new BadRequestException();
    return this.run(actor, branch, async (tx, scope) => {
      if (scope.role !== "owner") throw new ForbiddenException();
      if (!scope.configured || scope.zone !== "Asia/Kolkata")
        throw new ConflictException();
      const plan = await this.resolve(tx, scope, branch, planKey(planId));
      const [eligible] = await tx.$queryRaw<
        unknown[]
      >`SELECT 1 WHERE ${start}::date BETWEEN (now() AT TIME ZONE ${scope.zone})::date+1 AND (now() AT TIME ZONE ${scope.zone})::date+${366 - plan.days}::int`;
      if (!eligible) throw new UnprocessableEntityException();
      await checkClosures(
        tx,
        branch,
        start,
        plan.days,
        plan.closes,
        plan.opens,
      );
      const items = await tx.$queryRaw<
        { id: string; label: string }[]
      >`WITH slots AS (
 SELECT tstzrange((${start}::date+i+opens) AT TIME ZONE zone,(${start}::date+i+(closes<opens)::int+closes) AT TIME ZONE zone,'[)') AS period
 FROM (SELECT ${plan.opens}::time AS opens,${plan.closes}::time AS closes,${scope.zone}::text AS zone) shift CROSS JOIN generate_series(0,${plan.days - 1}::int) dates(i))
 SELECT s.id,s.label FROM seat s WHERE s.branch_id=${branch}::uuid AND s.organization_id=${scope.org}::uuid
 AND NOT EXISTS(SELECT FROM reservation r JOIN slots ON tstzrange(r.starts,r.ends,'[)') && slots.period WHERE r.seat_id=s.id AND r.status IN ('hold','reserved','blocked')
 AND (r.status<>'hold' OR r.expires_at>clock_timestamp()))
 ORDER BY s.label LIMIT 100`;
      return { items, branchVersion: scope.version };
    });
  }
  floating(
    actor: string,
    branch: string,
    member: string,
    day: string,
    seat?: string,
    key?: string,
  ) {
    if (!validDay(day)) throw new BadRequestException();
    return this.run(actor, branch, async (tx) => {
      const [{ result }] = await tx.$queryRaw<
        {
          result: {
            error?: string;
            booked: string | null;
            items: unknown[];
          } | null;
        }[]
      >`SELECT floating_session(${branch}::uuid,${member}::uuid,${day}::date,${seat ?? null}::uuid,${key ?? null}::uuid) AS result`;
      if (!result) throw new NotFoundException();
      if (result.error === "date") throw new UnprocessableEntityException();
      if (result.error) throw new ConflictException();
      return result;
    });
  }
  remind(
    actor: string,
    branch: string,
    term: string,
    key: string,
    expected: number,
  ) {
    return this.run(actor, branch, async (tx, s) => {
      if (s.role !== "owner") throw new ForbiddenException();
      const [{ status }] = await tx.$queryRaw<
        { status: string }[]
      >`SELECT post_fee_reminder(${branch}::uuid,${term}::uuid,${key}::uuid,${expected}::int) AS status`;
      if (status === "denied") throw new NotFoundException();
      if (status === "conflict") throw new ConflictException();
      return { status };
    });
  }
  inbox(
    actor: string,
    branch: string,
    change?: { enabled: boolean } | { id: string },
  ) {
    return this.run(actor, branch, async (tx, s) => {
      if (s.role !== "student") throw new ForbiddenException();
      if (change && "enabled" in change) {
        await tx.$executeRaw`INSERT INTO reminder_preference(organization_id,branch_id,recipient,enabled)
         VALUES(${s.org}::uuid,${branch}::uuid,${actor},${change.enabled})
         ON CONFLICT(branch_id,recipient) DO UPDATE SET enabled=excluded.enabled,changed_at=clock_timestamp()
         WHERE reminder_preference.enabled IS DISTINCT FROM excluded.enabled`;
      }
      const [preference] = await tx.$queryRaw<
        { enabled: boolean }[]
      >`SELECT enabled FROM reminder_preference WHERE branch_id=${branch}::uuid`;
      if (change && "id" in change) {
        if (!preference?.enabled) throw new NotFoundException();
        const n =
          await tx.$executeRaw`UPDATE fee_reminder SET read_at=coalesce(read_at,clock_timestamp()) WHERE branch_id=${branch}::uuid AND id=${change.id}::uuid`;
        if (!n) throw new NotFoundException();
      }
      if (!preference?.enabled) return { enabled: false, items: [] };
      const items = await tx.$queryRaw<unknown[]>`
        WITH latest AS (
          SELECT DISTINCT ON (membership_id) id,membership_id,posted_at,read_at FROM fee_reminder
          WHERE branch_id=${branch}::uuid ORDER BY membership_id,posted_at DESC
        )
        SELECT r.id,r.posted_at AS "postedAt",r.read_at IS NOT NULL AS read,
          jsonb_build_object('id',p.id,'name',p.name,'code',p.code,'version',p.version,'archived',p.archived) AS student,
          to_jsonb(m) AS membership,(m."pricePaise"-payment.paid)::int AS "duePaise"
        FROM latest r JOIN reminder_preference pref ON pref.branch_id=${branch}::uuid AND pref.enabled AND r.posted_at>=pref.changed_at
        JOIN LATERAL (SELECT ${columns} FROM fixed_membership WHERE id=r.membership_id AND branch_id=${branch}::uuid) m ON true
        JOIN student_profile p ON p.id=m."studentId" AND p.linked_principal=${actor}
        LEFT JOIN LATERAL (SELECT coalesce(sum(amount),0) AS paid, max(recorded_at) FILTER(WHERE balance_before=amount) AS settled FROM hall_cash WHERE membership_id=r.membership_id) payment ON true
        WHERE m."pricePaise">payment.paid AND (payment.settled IS NULL OR payment.settled<r.posted_at)
        ORDER BY r.posted_at DESC LIMIT 25`;
      return { enabled: true, items };
    });
  }
  requestRenewal(
    actor: string,
    branch: string,
    student: string,
    term: string,
    body: unknown,
  ) {
    if (
      !body ||
      typeof body !== "object" ||
      Object.keys(body).join(",") !== "state"
    )
      throw new BadRequestException();
    const { state } = body as Record<string, unknown>;
    if (
      typeof state !== "string" ||
      !["pending", "withdrawn", "declined"].includes(state)
    )
      throw new BadRequestException();
    return this.run(actor, branch, async (tx, scope) => {
      if (scope.role !== (state === "declined" ? "owner" : "student"))
        throw new ForbiddenException();
      const [result] = await tx.$queryRaw<
        { state: string }[]
      >`SELECT change_renewal_request(${branch}::uuid,${student}::uuid,${term}::uuid,${state}::text) AS state`;
      if (result.state === "denied") throw new NotFoundException();
      if (result.state !== state) throw new ConflictException();
      return result;
    });
  }
  dayPasses(actor: string, branch: string, query: Record<string, unknown>) {
    const offset = query.offset ?? "0";
    if (
      typeof offset !== "string" ||
      !/^\d{1,5}$/.test(offset) ||
      Object.keys(query).some((k) => k !== "term" && k !== "offset")
    )
      throw new BadRequestException();
    const term = planKey(query.term);
    return this.run(actor, branch, async (tx) => {
      const [{ items }] = await tx.$queryRaw<
        { items: unknown[] | null }[]
      >`SELECT day_passes(${branch}::uuid,${term}::uuid,${Number(offset)}::int) AS items`;
      if (!items) throw new ForbiddenException();
      return { items: items.slice(0, 25), more: items.length > 25 };
    });
  }
  dayPassAction(actor: string, branch: string, key: string, body: unknown) {
    if (!body || typeof body !== "object" || Array.isArray(body))
      throw new BadRequestException();
    const exact = (names: string) =>
      Object.keys(body).sort().join(",") === names.split(" ").sort().join(",");
    const {
      action,
      id,
      term,
      day,
      seat,
      opens,
      closes,
      replacement,
      consent,
      student,
      code,
      plan,
      price,
      allowCredit,
    } = body as Record<string, unknown>;
    const clock = (v: unknown) =>
      typeof v === "string" && /^([01]\d|2[0-3]):[0-5]\d$/.test(v);
    if (action === "list") {
      if (
        !exact("action term day seat opens closes replacement consent") ||
        !planKey(term) ||
        !validDay(day) ||
        !validDay(replacement) ||
        typeof seat !== "string" ||
        !/^[A-Z0-9][A-Z0-9-]{0,15}$/.test(seat) ||
        !clock(opens) ||
        !clock(closes) ||
        consent !== true
      )
        throw new BadRequestException();
    } else if (action === "withdraw") {
      if (!exact("action id") || !planKey(id)) throw new BadRequestException();
    } else if (action === "sell") {
      if (
        !exact("action id student code plan price allowCredit") ||
        !planKey(id) ||
        !planKey(student) ||
        !planKey(plan) ||
        typeof code !== "string" ||
        !/^[A-Z0-9][A-Z0-9-]{0,19}$/.test(code) ||
        typeof price !== "number" ||
        !Number.isInteger(price) ||
        price < 1 ||
        price > 99999999 ||
        allowCredit !== true
      )
        throw new BadRequestException();
    } else throw new BadRequestException();
    return this.run(actor, branch, async (tx) => {
      const [{ result }] = await tx.$queryRaw<
        { result: Record<string, unknown> }[]
      >`SELECT day_pass_action(${branch}::uuid,${key}::uuid,${JSON.stringify(body)}::jsonb) AS result`;
      if (result.error === "denied") throw new ForbiddenException();
      if (result.error) throw new ConflictException();
      return result;
    });
  }
  pendingChanges(
    actor: string,
    branch: string,
    query: Record<string, unknown>,
  ) {
    if (Object.keys(query).some((k) => k !== "after"))
      throw new BadRequestException();
    const after = planKey(query.after);
    return this.run(actor, branch, async (tx, s) => {
      if (s.role !== "owner") throw new ForbiddenException();
      const rows = await tx.$queryRaw<
        { id: string; kind: string; student: object; membership: Membership }[]
      >`
      SELECT c.id,c.kind,jsonb_build_object('id',p.id,'name',p.name,'code',p.code,'version',p.version,'archived',p.archived) AS student,to_jsonb(m) AS membership
      FROM member_change c JOIN student_profile p ON p.id=c.student_id
      JOIN LATERAL(SELECT ${columns} FROM fixed_membership WHERE id=c.membership_id AND branch_id=c.branch_id) m ON true
      WHERE c.branch_id=${branch}::uuid AND c.state='pending' AND NOT p.archived
      AND (${after}::uuid IS NULL OR (c.requested_at,c.id)>(SELECT requested_at,id FROM member_change WHERE branch_id=${branch}::uuid AND id=${after}::uuid))
      ORDER BY c.requested_at,c.id LIMIT 26`;
      return {
        items: rows.slice(0, 25),
        next: rows.length > 25 ? rows[24].id : null,
      };
    });
  }
  expiring(actor: string, branch: string, query: Record<string, unknown>) {
    const days = query.days ?? "7";
    if (
      Object.keys(query).some(
        (k) => k !== "days" && k !== "after" && k !== "pending",
      ) ||
      (query.pending !== undefined && query.pending !== "true") ||
      typeof days !== "string" ||
      !["7", "30", "180"].includes(days)
    )
      throw new BadRequestException();
    const after = planKey(query.after);
    return this.run(actor, branch, async (tx, scope) => {
      if (scope.role !== "owner") throw new ForbiddenException();
      const [result] = await tx.$queryRaw<
        {
          valid: boolean;
          items: { membership: Membership; student: object }[];
        }[]
      >`
      WITH terms AS NOT MATERIALIZED (
        SELECT ${columns}, (SELECT state FROM renewal_request WHERE membership_id=fixed_membership.id) AS "renewalRequest", first_day, end_exclusive, (now() AT TIME ZONE zone)::date AS today
        FROM fixed_membership WHERE branch_id=${branch}::uuid AND organization_id=${scope.org}::uuid
      ), anchor AS (SELECT end_exclusive,id FROM terms WHERE id=${after}::uuid),
      page AS (
        SELECT m.end_exclusive,m.id,to_jsonb(m)-'first_day'-'end_exclusive'-'today' AS membership,
          jsonb_build_object('id',s.id,'name',s.name,'code',s.code,'version',s.version,'archived',false) AS student
        FROM terms m JOIN student_profile s ON s.id=m."studentId" AND s.branch_id=${branch}::uuid
        WHERE NOT s.archived AND m.status <> 'expired'
          AND (NOT ${query.pending === "true"}::boolean OR m."renewalRequest"='pending')
          AND m.end_exclusive > m.today AND m.end_exclusive <= m.today + ${Number(days)}::int
          AND NOT EXISTS (SELECT FROM terms n WHERE n."studentId"=m."studentId" AND n.first_day>=m.end_exclusive)
          AND (${after}::uuid IS NULL OR (m.end_exclusive,m.id)>(SELECT end_exclusive,id FROM anchor))
        ORDER BY m.end_exclusive,m.id LIMIT 26
      )
      SELECT ${after}::uuid IS NULL OR EXISTS(SELECT FROM anchor) AS valid,
        coalesce(jsonb_agg(jsonb_build_object('student',student,'membership',membership)
          ORDER BY end_exclusive,id),'[]'::jsonb) AS items FROM page`;
      if (!result.valid) throw new NotFoundException();
      return {
        items: result.items.slice(0, 25),
        next: result.items.length > 25 ? result.items[24].membership.id : null,
      };
    });
  }
  dues(actor: string, branch: string, query: Record<string, unknown>) {
    if (Object.keys(query).some((k) => k !== "after"))
      throw new BadRequestException();
    const after = planKey(query.after);
    return this.run(actor, branch, async (tx, scope) => {
      if (scope.role !== "owner") throw new ForbiddenException();
      // Keep the count, total and page on one ledger snapshot. A settled
      // cursor is still a valid anchor because membership dates never change.
      const [result] = await tx.$queryRaw<
        {
          totalPaise: bigint;
          count: number;
          valid: boolean;
          items: {
            membership: Membership;
            student: object;
            duePaise: number;
          }[];
        }[]
      >`
        WITH terms AS (
          SELECT ${columns} FROM fixed_membership
          WHERE organization_id=${scope.org}::uuid AND branch_id=${branch}::uuid AND price_paise>0
        ), unpaid AS (
          SELECT t.id,t.start,t."pricePaise"-coalesce(p.paid,0) AS due
          FROM terms t LEFT JOIN LATERAL (
            SELECT sum(amount) AS paid FROM hall_cash WHERE membership_id=t.id
          ) p ON true WHERE t."pricePaise">coalesce(p.paid,0)
        ), anchor AS (SELECT start,id FROM terms WHERE id=${after}::uuid),
        page AS (
          SELECT * FROM unpaid WHERE ${after}::uuid IS NULL OR (start,id)>(SELECT start,id FROM anchor)
          ORDER BY start,id LIMIT 26
        )
        SELECT coalesce(sum(due),0)::bigint AS "totalPaise",count(*)::int AS count,
          ${after}::uuid IS NULL OR EXISTS(SELECT FROM anchor) AS valid,
          coalesce((SELECT jsonb_agg(jsonb_build_object(
            'membership',to_jsonb(t),'duePaise',page.due,
            'student',jsonb_build_object('id',s.id,'name',s.name,'code',s.code,'archived',s.archived,'version',s.version)
          ) ORDER BY page.start,page.id) FROM page JOIN terms t ON t.id=page.id
          JOIN student_profile s ON s.id=t."studentId" AND s.branch_id=${branch}::uuid),'[]'::jsonb) AS items
        FROM unpaid`;
      if (!result.valid) throw new NotFoundException();
      const items = result.items.slice(0, 25);
      return {
        items,
        count: result.count,
        totalPaise: Number(result.totalPaise),
        next: result.items.length > 25 ? items[24].membership.id : null,
      };
    });
  }

  history(actor: string, branch: string, student: string) {
    return this.run(actor, branch, async (tx, { org }) => {
      const [known] = await tx.$queryRaw<
        unknown[]
      >`SELECT id FROM student_profile WHERE id=${student}::uuid AND organization_id=${org}::uuid AND branch_id=${branch}::uuid`;
      if (!known) throw new NotFoundException();
      return tx.$queryRaw<
        Membership[]
      >`SELECT ${columns}, (SELECT state FROM renewal_request WHERE membership_id=fixed_membership.id) AS "renewalRequest",
        (SELECT state FROM sandbox_order WHERE renewal_source=fixed_membership.id AND state IN ('pending','review')) AS "renewalCheckout"
        FROM fixed_membership WHERE organization_id=${org}::uuid AND branch_id=${branch}::uuid AND student_id=${student}::uuid ORDER BY first_day DESC LIMIT 25`;
    });
  }

  changes(
    actor: string,
    branch: string,
    student: string,
    term: string,
    edit?: { key: string; body: unknown },
  ) {
    if (edit) {
      const { body } = edit;
      if (!body || typeof body !== "object" || Array.isArray(body))
        throw new BadRequestException();
      const {
        action,
        version,
        seat,
        endExclusive,
        reason,
        target,
        start,
        finish,
        maxDays,
        notice,
        minTerm,
        id,
      } = body as Record<string, unknown>;
      const exact = (keys: string) =>
        Object.keys(body).sort().join(",") === keys.split(" ").sort().join(",");
      const integer = (v: unknown, min: number, max: number) =>
        typeof v === "number" && Number.isInteger(v) && v >= min && v <= max;
      const label = (v: unknown) =>
        typeof v === "string" && /^[A-Z0-9][A-Z0-9-]{0,15}$/.test(v);
      if (action === "policy") {
        if (
          !exact("action version maxDays notice minTerm") ||
          !integer(version, 0, 2147483646) ||
          !integer(maxDays, 0, 31) ||
          !integer(notice, 1, 90) ||
          !integer(minTerm, 1, 365)
        )
          throw new BadRequestException();
      } else if (action === "freeze" || action === "transfer") {
        if (
          !label(seat) ||
          !validDay(endExclusive) ||
          !integer(version, 0, 2147483646) ||
          typeof reason !== "string" ||
          !reason.trim() ||
          reason.length > 120 ||
          /[\p{Cc}\p{Cs}]/u.test(reason)
        )
          throw new BadRequestException();
        if (action === "freeze") {
          if (
            !exact("action version seat endExclusive reason start finish") ||
            !validDay(start) ||
            !validDay(finish) ||
            finish < start
          )
            throw new BadRequestException();
        } else if (
          !exact("action version seat endExclusive reason target") ||
          !label(target) ||
          target === seat
        )
          throw new BadRequestException();
      } else if (
        !exact("action id") ||
        typeof action !== "string" ||
        !["approve", "decline", "withdraw"].includes(action) ||
        !planKey(id)
      )
        throw new BadRequestException();
    }
    return this.run(actor, branch, async (tx) => {
      const [{ result }] = await tx.$queryRaw<
        { result: Record<string, unknown> }[]
      >`SELECT membership_changes(${branch}::uuid,${student}::uuid,${term}::uuid,${edit?.key ?? null}::uuid,${edit ? JSON.stringify(edit.body) : null}::jsonb) AS result`;
      if (result.error === "denied") throw new ForbiddenException();
      if (result.error === "missing") throw new NotFoundException();
      if (result.error) throw new ConflictException();
      return result;
    });
  }

  admit(
    actor: string,
    branch: string,
    student: string,
    key: string,
    requestId: string,
    body: unknown,
    renews: string | null = null,
  ) {
    return this.run(actor, branch, (tx, scope) =>
      this.admitInTransaction(
        tx,
        scope,
        actor,
        branch,
        student,
        key,
        requestId,
        body,
        renews,
      ),
    );
  }
  protected async admitInTransaction(
    tx: Prisma.TransactionClient,
    scope: Access,
    actor: string,
    branch: string,
    student: string,
    key: string,
    requestId: string,
    body: unknown,
    renews: string | null = null,
  ) {
    const admission = renews ? null : admissionInput(body);
    const { org } = scope;
    if (scope.role !== "owner") throw new ForbiddenException();
    const [profile] = await tx.$queryRaw<
      { archived: boolean }[]
    >`SELECT archived FROM student_profile
 WHERE organization_id=${org}::uuid AND branch_id=${branch}::uuid AND id=${student}::uuid FOR UPDATE`;
    if (!profile) throw new NotFoundException();
    let term = admission;
    let reviewing = false;
    if (renews) {
      if (
        !body ||
        typeof body !== "object" ||
        ![
          "allowCredit,branchVersion",
          "allowCredit,approveRequest,branchVersion",
        ].includes(Object.keys(body).sort().join(","))
      )
        throw new BadRequestException();
      const { allowCredit, branchVersion } = body as Record<string, unknown>;
      if ("approveRequest" in body && body.approveRequest !== true)
        throw new BadRequestException();
      reviewing = "approveRequest" in body;
      if (
        typeof allowCredit !== "boolean" ||
        typeof branchVersion !== "number" ||
        !Number.isSafeInteger(branchVersion) ||
        branchVersion < 1
      )
        throw new BadRequestException();
      const [source] = await tx.$queryRaw<
        Membership[]
      >`SELECT ${columns} FROM fixed_membership WHERE organization_id=${org}::uuid AND branch_id=${branch}::uuid AND student_id=${student}::uuid AND id=${renews}::uuid`;
      if (!source) throw new NotFoundException();
      if (allowCredit !== source.pricePaise > 0) throw new ConflictException();
      term = {
        start: source.endExclusive,
        seatId: source.seatId,
        planId:
          source.planVersion === "pilot-week-v1" ? null : source.planVersion,
        branchVersion,
      };
    }
    if (!term) throw new BadRequestException();
    const { start, seatId, branchVersion, planId } = term;
    const [prior] = await tx.$queryRaw<
      Membership[]
    >`SELECT ${columns} FROM fixed_membership WHERE organization_id=${org}::uuid AND branch_id=${branch}::uuid AND actor=${actor} AND request_key=${key}::uuid`;
    if (prior) {
      if (
        prior.studentId !== student.toLowerCase() ||
        prior.renews !== renews ||
        prior.seatId !== seatId ||
        prior.start !== start ||
        prior.planVersion !== (planId ?? "pilot-week-v1")
      )
        throw new ConflictException();
      return prior;
    }
    if (renews) {
      const [open] =
        (await tx.$queryRaw`SELECT 1 FROM sandbox_order WHERE renewal_source=${renews}::uuid AND state IN ('pending','review')`) as unknown[];
      if (open) throw new ConflictException();
      const [request] = await tx.$queryRaw<
        { state: string }[]
      >`SELECT state FROM renewal_request WHERE membership_id=${renews}::uuid`;
      if (reviewing !== (request?.state === "pending"))
        throw new ConflictException();
    }
    if (
      profile.archived ||
      scope.version !== branchVersion ||
      !scope.configured ||
      scope.zone !== "Asia/Kolkata"
    )
      throw new ConflictException();
    const [seat] =
      seatId === null
        ? [{ label: "Floating" }]
        : await tx.$queryRaw<
            { label: string }[]
          >`SELECT label FROM seat WHERE id=${seatId}::uuid AND organization_id=${org}::uuid AND branch_id=${branch}::uuid`;
    if (!seat) throw new NotFoundException();
    const plan = await this.resolve(tx, scope, branch, planId);
    const [eligible] = await tx.$queryRaw<
      unknown[]
    >`SELECT 1 WHERE ${start}::date BETWEEN (now() AT TIME ZONE ${scope.zone})::date+1 AND (now() AT TIME ZONE ${scope.zone})::date+${366 - plan.days}::int`;
    if (!eligible) throw new UnprocessableEntityException();
    await checkClosures(tx, branch, start, plan.days, plan.closes, plan.opens);
    const [saved] = await tx.$queryRaw<
      Membership[]
    >`INSERT INTO fixed_membership(organization_id,branch_id,student_id,seat_id,seat_label,plan_version,price_paise,first_day,end_exclusive,opens,closes,zone,actor,request_key,request_id,plan_id,plan_name,renews)
 SELECT organization_id,id,${student}::uuid,${seatId}::uuid,${seat.label},${plan.id},${plan.pricePaise}::int,${start}::date,${start}::date+${plan.days}::int,${plan.opens}::time,${plan.closes}::time,zone,${actor},${key}::uuid,${requestId}::uuid,${planId}::uuid,${plan.name},${renews}::uuid
 FROM branch WHERE id=${branch}::uuid AND organization_id=${org}::uuid
 ON CONFLICT DO NOTHING RETURNING ${columns}`;
    if (!saved) throw new ConflictException();
    if (seatId === null) return saved;
    await tx.$executeRaw`UPDATE reservation SET status='expired',updated_at=now() WHERE seat_id=${seatId}::uuid AND branch_id=${branch}::uuid AND status='hold' AND expires_at<=clock_timestamp()`;
    const count =
      await tx.$executeRaw`INSERT INTO reservation(organization_id,branch_id,seat_id,actor,request_key,starts,ends,status,expires_at,membership_id)
 SELECT organization_id,branch_id,seat_id,actor,gen_random_uuid(),(first_day+i+opens) AT TIME ZONE zone,
 (first_day+i+(closes<opens)::int+closes) AT TIME ZONE zone,'reserved',NULL,id
 FROM fixed_membership CROSS JOIN generate_series(0,${plan.days - 1}::int) AS dates(i)
 WHERE id=${saved.id}::uuid ORDER BY i ON CONFLICT DO NOTHING`;
    if (count !== plan.days) throw new ConflictException();
    return saved;
  }
}
