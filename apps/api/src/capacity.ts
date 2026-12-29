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
      await tx.$executeRaw`SELECT set_config('app.principal',${actor},true),
        pg_advisory_xact_lock_shared(hashtextextended(${branch}::uuid::text,0))`;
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
  place(
    actor: string,
    branch: string,
    seat: string,
    key: string,
    body: unknown,
  ) {
    if (
      !body ||
      typeof body !== "object" ||
      Object.keys(body).sort().join() !==
        "attributes,column,floor,room,row,version"
    )
      throw new BadRequestException();
    const { floor, room, row, column, version, attributes } = body as Record<
      string,
      unknown
    >;
    const name = (v: unknown): v is string =>
      typeof v === "string" &&
      /^[\p{L}\p{N}][\p{L}\p{N}\p{M} ._-]{0,31}$/u.test(v) &&
      v.trim() === v &&
      !v.includes("  ");
    const coord = (v: unknown): v is number =>
      typeof v === "number" && Number.isInteger(v) && v >= 1 && v <= 30;
    if (
      !name(floor) ||
      !name(room) ||
      !coord(row) ||
      !coord(column) ||
      typeof version !== "number" ||
      !Number.isInteger(version) ||
      version < 0 ||
      version > 2147483646 ||
      !Array.isArray(attributes) ||
      attributes.length > 4 ||
      new Set(attributes).size !== attributes.length ||
      !attributes.every((t) =>
        ["AC", "Window", "Socket", "Private cabin"].includes(t),
      )
    )
      throw new BadRequestException();
    return this.run(actor, branch, async (tx, s) => {
      if (s.role !== "owner") throw new ForbiddenException();
      const [saved] = await tx.$queryRaw<
        { version: number }[]
      >`SELECT place_seat(${branch}::uuid,${seat}::uuid,${key}::uuid,${version}::int,${floor},${room},${row}::int,${column}::int,${attributes.sort()}::text[]) AS version`;
      if (saved.version < 0) throw new NotFoundException();
      if (!saved.version) throw new ConflictException();
      return saved;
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
    if (!query || typeof query !== "object") throw new BadRequestException();
    const { after, ...fields } = query as Record<string, unknown>;
    if (
      after !== undefined &&
      (typeof after !== "string" || !/^[A-Z0-9][A-Z0-9-]{0,15}$/.test(after))
    )
      throw new BadRequestException();
    const range = interval(fields);
    return this.run(actor, branch, async (tx, s) => {
      const { a, b } = await this.window(tx, s, range, branch);
      return tx.$queryRaw<
        { id: string; label: string; available: boolean }[]
      >`SELECT s.id,s.label,conflict.id IS NULL AS available,
 placement.layout,
 conflict.status AS state,conflict.maintenance_reason AS reason,
 CASE WHEN (conflict.status='hold' AND (conflict.actor=${actor} OR ${s.role === "owner"}::boolean))
 OR (conflict.status='blocked' AND conflict.maintenance_reason IS NOT NULL AND ${s.role === "owner"}::boolean)
 THEN conflict.id END AS "releaseId",
 to_char(conflict.starts AT TIME ZONE ${s.zone},'YYYY-MM-DD HH24:MI') AS "busyFrom",
 to_char(conflict.ends AT TIME ZONE ${s.zone},'YYYY-MM-DD HH24:MI') AS "busyUntil"
 FROM seat s LEFT JOIN LATERAL (
 SELECT jsonb_build_object('version',version,'floor',floor_name,'room',room,'row',grid_row,'column',grid_col,'attributes',attributes) AS layout
 FROM seat_layout_version WHERE branch_id=s.branch_id AND seat_id=s.id ORDER BY version DESC LIMIT 1
 ) placement ON true LEFT JOIN LATERAL (
 SELECT r.* FROM reservation r WHERE r.seat_id=s.id AND r.organization_id=s.organization_id AND r.branch_id=s.branch_id
 AND r.status IN ('hold','reserved','blocked') AND (r.status!='hold' OR r.expires_at>clock_timestamp())
 AND tstzrange(r.starts,r.ends,'[)') && tstzrange(${a},${b},'[)') ORDER BY r.starts LIMIT 1) conflict ON true
 WHERE s.organization_id=${s.organization}::uuid AND s.branch_id=${branch}::uuid AND s.label>${after ?? ""} ORDER BY s.label LIMIT 100`;
    });
  }
  release(actor: string, branch: string, seat: string, id: string) {
    return this.run(actor, branch, async (tx) => {
      const [row] = await tx.$queryRaw<
        { ok: boolean }[]
      >`SELECT release_capacity(${branch}::uuid,${seat}::uuid,${id}::uuid) AS ok`;
      if (!row.ok) throw new ConflictException();
    });
  }
  block(
    actor: string,
    branch: string,
    seat: string,
    key: string,
    body: unknown,
  ) {
    if (!body || typeof body !== "object") throw new BadRequestException();
    const { reason, ...rest } = body as Record<string, unknown>;
    if (
      typeof reason !== "string" ||
      !["repair", "cleaning", "safety", "equipment"].includes(reason)
    )
      throw new BadRequestException();
    const range = interval(rest);
    return this.run(actor, branch, async (tx, s) => {
      if (s.role !== "owner") throw new ForbiddenException();
      await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtextextended(${key}::text,36))`;
      const [prior] = await tx.$queryRaw<
        { id: string; status: string; matches: boolean }[]
      >`SELECT id,status,seat_id=${seat}::uuid AND maintenance_reason=${reason} AND starts=(${range.start}::timestamp AT TIME ZONE ${s.zone}) AND ends=(${range.end}::timestamp AT TIME ZONE ${s.zone}) AS matches FROM reservation WHERE branch_id=${branch}::uuid AND actor=${actor} AND request_key=${key}::uuid`;
      if (prior) {
        if (!prior.matches) throw new ConflictException();
        return { id: prior.id, status: prior.status };
      }
      const { a, b } = await this.window(tx, s, range, branch);
      await tx.$executeRaw`UPDATE reservation SET status='expired',updated_at=now() WHERE seat_id=${seat}::uuid AND branch_id=${branch}::uuid AND status='hold' AND expires_at<=clock_timestamp()`;
      const [saved] = await tx.$queryRaw<
        { id: string; status: string }[]
      >`INSERT INTO reservation(organization_id,branch_id,seat_id,actor,request_key,starts,ends,status,expires_at,maintenance_reason)
      SELECT organization_id,branch_id,id,${actor},${key}::uuid,${a},${b},'blocked',NULL,${reason} FROM seat WHERE branch_id=${branch}::uuid AND id=${seat}::uuid ON CONFLICT DO NOTHING RETURNING id,status`;
      if (!saved) throw new ConflictException();
      return saved;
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
 maintenance_reason IS NULL AND membership_id IS NULL AND seat_id=${seat}::uuid AND starts=(${range.start}::timestamp AT TIME ZONE ${s.zone}) AND ends=(${range.end}::timestamp AT TIME ZONE ${s.zone}) AS matches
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
