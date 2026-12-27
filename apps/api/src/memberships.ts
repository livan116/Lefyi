import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  NotFoundException,
  UnprocessableEntityException,
} from "@nestjs/common";
import { Prisma, PrismaClient } from "@prisma/client";

type Access = {
  org: string;
  role: string;
  zone: string;
  version: number;
  configured: boolean;
};
type Membership = {
  id: string;
  studentId: string;
  seatId: string;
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
const columns = Prisma.sql`id,student_id AS "studentId",seat_id AS "seatId",seat_label AS seat,plan_version AS "planVersion",price_paise AS "pricePaise",
 to_char(first_day,'YYYY-MM-DD') AS start,to_char(end_exclusive,'YYYY-MM-DD') AS "endExclusive",
 to_char(opens,'HH24:MI') AS opens,to_char(closes,'HH24:MI') AS closes,zone,
 CASE WHEN now() < ((first_day+opens) AT TIME ZONE zone) THEN 'scheduled'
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
    Object.keys(body).sort().join(",") !== "branchVersion,seatId,start"
  )
    throw new BadRequestException();
  const { branchVersion, seatId, start } = body as Record<string, unknown>;
  if (
    typeof branchVersion !== "number" ||
    !Number.isSafeInteger(branchVersion) ||
    branchVersion < 1 ||
    typeof seatId !== "string" ||
    !/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(
      seatId,
    ) ||
    !validDay(start)
  )
    throw new BadRequestException();
  return { branchVersion, seatId: seatId.toLowerCase(), start };
}

export class Memberships {
  constructor(private db: PrismaClient) {}
  private run<T>(
    actor: string,
    branch: string,
    fn: (tx: Prisma.TransactionClient, access: Access) => Promise<T>,
  ) {
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
      await tx.$executeRaw`SELECT pg_advisory_xact_lock_shared(hashtextextended(${branch}::uuid::text,0))`;
      const [access] = await tx.$queryRaw<
        Access[]
      >`SELECT a.organization_id AS org,a.role,b.zone,b.version,b.opens IS NOT NULL AS configured
 FROM branch_access a JOIN branch b ON b.organization_id=a.organization_id AND b.id=a.branch_id
 WHERE a.branch_id=${branch}::uuid AND a.principal=${actor} AND a.revoked_at IS NULL`;
      if (!access) throw new NotFoundException();
      return fn(tx, access);
    });
  }

  weeklySeats(actor: string, branch: string, start: string) {
    if (!validDay(start)) throw new BadRequestException();
    return this.run(actor, branch, async (tx, scope) => {
      if (scope.role !== "owner") throw new ForbiddenException();
      if (!scope.configured || scope.zone !== "Asia/Kolkata")
        throw new ConflictException();
      const [eligible] = await tx.$queryRaw<
        unknown[]
      >`SELECT 1 WHERE ${start}::date BETWEEN (now() AT TIME ZONE ${scope.zone})::date+1 AND (now() AT TIME ZONE ${scope.zone})::date+358`;
      if (!eligible) throw new UnprocessableEntityException();
      const items = await tx.$queryRaw<
        { id: string; label: string }[]
      >`WITH slots AS (
 SELECT tstzrange((${start}::date+i+opens) AT TIME ZONE zone,(${start}::date+i+(closes<opens)::int+closes) AT TIME ZONE zone,'[)') AS period
 FROM branch CROSS JOIN generate_series(0,6) dates(i) WHERE id=${branch}::uuid AND organization_id=${scope.org}::uuid)
 SELECT s.id,s.label FROM seat s WHERE s.branch_id=${branch}::uuid AND s.organization_id=${scope.org}::uuid
 AND NOT EXISTS(SELECT FROM reservation r JOIN slots ON tstzrange(r.starts,r.ends,'[)') && slots.period WHERE r.seat_id=s.id AND r.status IN ('hold','reserved','blocked')
 AND (r.status<>'hold' OR r.expires_at>clock_timestamp()))
 ORDER BY s.label LIMIT 100`;
      return { items, branchVersion: scope.version };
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
      >`SELECT ${columns} FROM fixed_membership WHERE organization_id=${org}::uuid AND branch_id=${branch}::uuid AND student_id=${student}::uuid ORDER BY first_day DESC LIMIT 25`;
    });
  }

  admit(
    actor: string,
    branch: string,
    student: string,
    key: string,
    requestId: string,
    body: unknown,
  ) {
    const { start, seatId, branchVersion } = admissionInput(body);
    return this.run(actor, branch, async (tx, scope) => {
      const { org } = scope;
      if (scope.role !== "owner") throw new ForbiddenException();
      const [profile] = await tx.$queryRaw<
        { archived: boolean }[]
      >`SELECT archived FROM student_profile
 WHERE organization_id=${org}::uuid AND branch_id=${branch}::uuid AND id=${student}::uuid FOR UPDATE`;
      if (!profile) throw new NotFoundException();
      const [prior] = await tx.$queryRaw<
        Membership[]
      >`SELECT ${columns} FROM fixed_membership WHERE organization_id=${org}::uuid AND branch_id=${branch}::uuid AND actor=${actor} AND request_key=${key}::uuid`;
      if (prior) {
        if (
          prior.studentId !== student.toLowerCase() ||
          prior.seatId !== seatId ||
          prior.start !== start
        )
          throw new ConflictException();
        return prior;
      }
      if (
        profile.archived ||
        scope.version !== branchVersion ||
        !scope.configured ||
        scope.zone !== "Asia/Kolkata"
      )
        throw new ConflictException();
      const [seat] = await tx.$queryRaw<
        { label: string }[]
      >`SELECT label FROM seat WHERE id=${seatId}::uuid AND organization_id=${org}::uuid AND branch_id=${branch}::uuid`;
      if (!seat) throw new NotFoundException();
      const [eligible] = await tx.$queryRaw<
        unknown[]
      >`SELECT 1 WHERE ${start}::date BETWEEN (now() AT TIME ZONE ${scope.zone})::date+1 AND (now() AT TIME ZONE ${scope.zone})::date+358`;
      if (!eligible) throw new UnprocessableEntityException();
      const [saved] = await tx.$queryRaw<
        Membership[]
      >`INSERT INTO fixed_membership(organization_id,branch_id,student_id,seat_id,seat_label,plan_version,price_paise,first_day,end_exclusive,opens,closes,zone,actor,request_key,request_id)
 SELECT organization_id,id,${student}::uuid,${seatId}::uuid,${seat.label},'pilot-week-v1',0,${start}::date,${start}::date+7,opens,closes,zone,${actor},${key}::uuid,${requestId}::uuid
 FROM branch WHERE id=${branch}::uuid AND organization_id=${org}::uuid
 ON CONFLICT DO NOTHING RETURNING ${columns}`;
      if (!saved) throw new ConflictException();
      await tx.$executeRaw`UPDATE reservation SET status='expired',updated_at=now() WHERE seat_id=${seatId}::uuid AND branch_id=${branch}::uuid AND status='hold' AND expires_at<=clock_timestamp()`;
      const count =
        await tx.$executeRaw`INSERT INTO reservation(organization_id,branch_id,seat_id,actor,request_key,starts,ends,status,expires_at,membership_id)
 SELECT organization_id,branch_id,seat_id,actor,gen_random_uuid(),(first_day+i+opens) AT TIME ZONE zone,
 (first_day+i+(closes<opens)::int+closes) AT TIME ZONE zone,'reserved',NULL,id
 FROM fixed_membership CROSS JOIN generate_series(0,6) AS dates(i)
 WHERE id=${saved.id}::uuid ORDER BY i ON CONFLICT DO NOTHING`;
      if (count !== 7) throw new ConflictException();
      return saved;
    });
  }
}
