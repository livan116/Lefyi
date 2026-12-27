import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  NotFoundException,
  UnprocessableEntityException,
} from "@nestjs/common";
import { Prisma, PrismaClient } from "@prisma/client";

type Interval = { start: string; end: string };
type Scope = {
  organization: string;
  role: string;
  opens: string | null;
  closes: string | null;
  zone: string;
};
type Hold = { id: string; expiresAt: string; status: string };
function validTime(value: unknown): value is string {
  if (
    typeof value !== "string" ||
    !/^\d{4}-\d\d-\d\dT([01]\d|2[0-3]):[0-5]\d$/.test(value)
  )
    return false;
  const d = new Date(value + "Z");
  return Number.isFinite(+d) && d.toISOString().slice(0, 16) === value;
}
function interval(body: unknown): Interval {
  if (
    !body ||
    typeof body !== "object" ||
    Object.keys(body).sort().join(",") !== "end,start"
  )
    throw new BadRequestException();
  const { start, end } = body as Interval;
  if (!validTime(start) || !validTime(end) || start >= end)
    throw new BadRequestException();
  return { start, end };
}

export class Capacity {
  constructor(private db: PrismaClient) {}
  private run<T>(
    actor: string,
    branch: string,
    task: (tx: Prisma.TransactionClient, s: Scope) => Promise<T>,
  ) {
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
      await tx.$executeRaw`SELECT pg_advisory_xact_lock_shared(hashtextextended(${branch}::uuid::text,0))`;
      const [scope] = await tx.$queryRaw<
        Scope[]
      >`SELECT b.organization_id AS organization,a.role,b.zone,to_char(b.opens,'HH24:MI') AS opens,to_char(b.closes,'HH24:MI') AS closes
 FROM branch b JOIN branch_access a ON a.branch_id=b.id AND a.organization_id=b.organization_id
 WHERE b.id=${branch}::uuid AND a.principal=${actor} AND a.revoked_at IS NULL`;
      if (!scope) throw new NotFoundException();
      if (!["owner", "manager", "staff"].includes(scope.role))
        throw new ForbiddenException();
      return task(tx, scope);
    });
  }
  add(actor: string, branch: string, body: unknown) {
    if (
      !body ||
      typeof body !== "object" ||
      Object.keys(body).join() !== "label"
    )
      throw new BadRequestException();
    const raw = (body as { label: unknown }).label;
    if (
      typeof raw !== "string" ||
      !/^[a-zA-Z0-9][a-zA-Z0-9-]{0,15}$/.test(raw.trim())
    )
      throw new BadRequestException();
    const label = raw.trim().toUpperCase();
    return this.run(actor, branch, async (tx, s) => {
      if (s.role !== "owner") throw new ForbiddenException();
      const [row] = await tx.$queryRaw<
        { id: string; label: string }[]
      >`INSERT INTO seat(organization_id,branch_id,label,created_by)
 VALUES(${s.organization}::uuid,${branch}::uuid,${label},${actor}) ON CONFLICT DO NOTHING RETURNING id,label`;
      if (!row) throw new ConflictException();
      return row;
    });
  }
  private async window(
    tx: Prisma.TransactionClient,
    s: Scope,
    range: Interval,
    branch: string,
  ) {
    if (!s.opens || !s.closes || s.zone !== "Asia/Kolkata")
      throw new UnprocessableEntityException();
    const { start, end } = range;
    const [span] = await tx.$queryRaw<{ a: Date; b: Date }[]>`
 WITH bounds AS (SELECT ${start}::timestamp AS a,${end}::timestamp AS b,${s.opens}::time AS o,${s.closes}::time AS c),
 shifts AS (SELECT *,a::date-CASE WHEN a::time<o THEN 1 ELSE 0 END AS day FROM bounds)
 SELECT a AT TIME ZONE ${s.zone} AS a,b AT TIME ZONE ${s.zone} AS b FROM shifts
 WHERE a>=day+o AND b<=day+(c<o)::int+c
 AND NOT EXISTS(SELECT FROM branch_closure WHERE branch_id=${branch}::uuid AND removed_at IS NULL
 AND closed_on::timestamp<b AND (closed_on+1)::timestamp>a)
 AND (a AT TIME ZONE ${s.zone})>clock_timestamp()
 AND (b AT TIME ZONE ${s.zone})<=now()+interval '366 days'`;
    if (!span) throw new UnprocessableEntityException();
    return span;
  }
  list(actor: string, branch: string, query: unknown) {
    const range = interval(query);
    return this.run(actor, branch, async (tx, s) => {
      const { a, b } = await this.window(tx, s, range, branch);
      return tx.$queryRaw<
        { id: string; label: string; available: boolean }[]
      >`SELECT s.id,s.label,NOT EXISTS (
 SELECT FROM reservation r WHERE r.seat_id=s.id AND r.organization_id=s.organization_id AND r.branch_id=s.branch_id
 AND r.status IN ('hold','reserved','blocked') AND (r.status!='hold' OR r.expires_at>clock_timestamp())
 AND tstzrange(r.starts,r.ends,'[)') && tstzrange(${a},${b},'[)')) AS available
 FROM seat s WHERE s.organization_id=${s.organization}::uuid AND s.branch_id=${branch}::uuid ORDER BY s.label LIMIT 100`;
    });
  }
  hold(
    actor: string,
    branch: string,
    seat: string,
    key: string,
    body: unknown,
  ) {
    const range = interval(body);
    return this.run(actor, branch, async (tx, s) => {
      const prior = async () => {
        const [row] = await tx.$queryRaw<
          (Hold & { matches: boolean })[]
        >`SELECT id,to_char(expires_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') AS "expiresAt",
 CASE WHEN status='hold' AND expires_at<=clock_timestamp() THEN 'expired' ELSE status END AS status,
 seat_id=${seat}::uuid AND starts=(${range.start}::timestamp AT TIME ZONE ${s.zone}) AND ends=(${range.end}::timestamp AT TIME ZONE ${s.zone}) AS matches
 FROM reservation WHERE organization_id=${s.organization}::uuid AND branch_id=${branch}::uuid AND actor=${actor} AND request_key=${key}::uuid`;
        if (!row) return null;
        if (!row.matches) throw new ConflictException();
        return { id: row.id, status: row.status, expiresAt: row.expiresAt };
      };
      const existing = await prior();
      if (existing) return existing;
      const { a, b } = await this.window(tx, s, range, branch);
      const [resource] = await tx.$queryRaw<
        unknown[]
      >`SELECT id FROM seat WHERE branch_id=${branch}::uuid AND organization_id=${s.organization}::uuid AND id=${seat}::uuid`;
      if (!resource) throw new NotFoundException();
      await tx.$executeRaw`UPDATE reservation SET status='expired',updated_at=now() WHERE seat_id=${seat}::uuid AND branch_id=${branch}::uuid AND status='hold' AND expires_at<=clock_timestamp()`;
      const [created] = await tx.$queryRaw<
        Hold[]
      >`INSERT INTO reservation(organization_id,branch_id,seat_id,actor,request_key,starts,ends)
 VALUES(${s.organization}::uuid,${branch}::uuid,${seat}::uuid,${actor},${key}::uuid,${a},${b})
 ON CONFLICT DO NOTHING RETURNING id,status,to_char(expires_at AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') AS "expiresAt"`;
      const result = created ?? (await prior());
      if (!result) throw new ConflictException();
      return result;
    });
  }
}
