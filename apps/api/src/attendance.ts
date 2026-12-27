import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  NotFoundException,
} from "@nestjs/common";
import { Prisma, PrismaClient } from "@prisma/client";
import { createHash, randomBytes } from "node:crypto";
const fingerprint = (value: string) =>
  createHash("sha256").update(value).digest("hex");

type Visit = {
  proposed: string | null;
  decision: string | null;
  id: string;
  checkedIn: string;
  checkedOut: string | null;
  seat: string;
  needsReview: boolean;
};
const projection = Prisma.sql`v.id,v.seat_used AS seat,v.entry_method AS "entryMethod",
to_char(v.checked_in AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') AS "checkedIn",
to_char(v.checked_out AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') AS "checkedOut",
to_char(c.proposed AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') AS proposed,c.decision,c.reason,
COALESCE(CASE WHEN c.decision='approved' THEN c.proposed END,v.checked_out,statement_timestamp())>v.scheduled_end AS "needsReview"`;
type Action = { key: string; requestId: string; visit?: string; code?: string };

export class Attendance {
  constructor(private db: PrismaClient) {}
  issue(actor: string, branch: string, student: string) {
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
      const code = randomBytes(32).toString("base64url");
      const [{ ok }] = await tx.$queryRaw<
        { ok: boolean }[]
      >`SELECT issue_checkin(${branch}::uuid,${student}::uuid,${fingerprint(code)}) AS ok`;
      if (!ok) throw new ConflictException();
      return { code, expiresIn: 60 };
    });
  }
  async correction(
    actor: string,
    branch: string,
    student: string,
    visit: string,
    request: string,
    body: unknown,
  ) {
    if (!body || typeof body !== "object") throw new BadRequestException();
    const { proposed, decision, reason } = body as Record<string, unknown>;
    if (
      Object.keys(body).length !== (reason === undefined ? 1 : 2) ||
      (reason !== undefined &&
        (typeof proposed !== "string" ||
          typeof reason !== "string" ||
          !["missed_checkout", "device_offline", "desk_error"].includes(
            reason,
          )))
    )
      throw new BadRequestException();
    if (proposed !== undefined) {
      if (
        typeof proposed !== "string" ||
        !/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$/.test(proposed) ||
        !Number.isFinite(Date.parse(proposed)) ||
        new Date(proposed).toISOString() !== proposed ||
        proposed.startsWith("0000")
      )
        throw new BadRequestException();
    } else if (decision !== "approved" && decision !== "rejected")
      throw new BadRequestException();
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
      const [scope] = await tx.$queryRaw<
        { role: string }[]
      >`SELECT a.role FROM attendance_session v JOIN branch_access a ON a.branch_id=v.branch_id
       WHERE v.id=${visit}::uuid AND v.branch_id=${branch}::uuid AND v.student_id=${student}::uuid AND a.principal=${actor} AND a.revoked_at IS NULL`;
      if (!scope) throw new NotFoundException();
      const allowed =
        proposed === undefined
          ? ["owner"]
          : reason === undefined
            ? ["student"]
            : ["manager", "staff"];
      if (!allowed.includes(scope.role)) throw new ForbiddenException();
      if (proposed !== undefined) {
        const n =
          await tx.$executeRaw`INSERT INTO departure_correction(visit_id,organization_id,branch_id,student_id,proposed,requested_by,request_id,reason)
         SELECT id,organization_id,branch_id,student_id,${proposed}::timestamptz,${actor},${request}::uuid,${reason ?? null}::text FROM attendance_session
         WHERE (${reason ?? null}::text IS NULL OR checked_out>scheduled_end)
         AND id=${visit}::uuid AND checked_in<=${proposed}::timestamptz AND checked_out>${proposed}::timestamptz ON CONFLICT DO NOTHING`;
        if (!n) throw new ConflictException();
      } else {
        const n =
          await tx.$executeRaw`UPDATE departure_correction SET decision=${decision},decided_by=${actor},decision_request=${request}::uuid,decided_at=now() WHERE visit_id=${visit}::uuid AND decision IS NULL`;
        if (!n) throw new ConflictException();
      }
      return { id: visit };
    });
  }
  async visit(actor: string, branch: string, student: string, action?: Action) {
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
      const [access] = await tx.$queryRaw<
        { org: string; role: string }[]
      >`SELECT organization_id AS org,role FROM branch_access WHERE principal=${actor} AND branch_id=${branch}::uuid AND revoked_at IS NULL`;
      if (!access) throw new NotFoundException();
      const { org, role } = access;
      const staff = ["owner", "manager", "staff"].includes(role);
      if (action && !staff) throw new ForbiddenException();
      const [profile] = await tx.$queryRaw<
        { archived: boolean }[]
      >`SELECT archived FROM student_profile WHERE id=${student}::uuid AND branch_id=${branch}::uuid AND organization_id=${org}::uuid ${action ? Prisma.sql`FOR UPDATE` : Prisma.empty}`;
      if (!profile) throw new NotFoundException();
      const active = async () => {
        const [row] = await tx.$queryRaw<
          { id: string; membership: string; seat: string }[]
        >`SELECT r.id,m.id AS membership,s.label AS seat FROM fixed_membership m JOIN reservation r ON r.membership_id=m.id AND r.branch_id=m.branch_id AND r.organization_id=m.organization_id JOIN seat s ON s.id=r.seat_id
 WHERE m.student_id=${student}::uuid AND m.branch_id=${branch}::uuid AND m.organization_id=${org}::uuid AND r.status='reserved' AND r.starts<=statement_timestamp() AND r.ends>statement_timestamp() LIMIT 1`;
        return row;
      };
      if (action) {
        const { key, requestId, visit } = action;
        const [prior] = await tx.$queryRaw<
          { id: string; student: string }[]
        >`SELECT id,student_id AS student FROM attendance_session
 WHERE branch_id=${branch}::uuid AND organization_id=${org}::uuid AND
 ${visit ? Prisma.sql`checkout_actor=${actor} AND checkout_key=${key}::uuid` : Prisma.sql`checkin_actor=${actor} AND checkin_key=${key}::uuid`}`;
        if (prior) {
          if (
            prior.student !== student.toLowerCase() ||
            (visit && prior.id !== visit.toLowerCase())
          )
            throw new ConflictException();
        } else if (visit) {
          const n =
            await tx.$executeRaw`UPDATE attendance_session SET checked_out=statement_timestamp(),checkout_actor=${actor},checkout_key=${key}::uuid,checkout_request=${requestId}::uuid
 WHERE id=${visit}::uuid AND branch_id=${branch}::uuid AND organization_id=${org}::uuid AND student_id=${student}::uuid AND checked_out IS NULL`;
          if (n !== 1) throw new ConflictException();
        } else {
          if (profile.archived) throw new ConflictException();
          const slot = await active();
          if (!slot) throw new ConflictException();
          if (action.code) {
            const [{ ok }] = await tx.$queryRaw<
              { ok: boolean }[]
            >`SELECT consume_checkin(${branch}::uuid,${student}::uuid,${slot.id}::uuid,${fingerprint(action.code)}) AS ok`;
            if (!ok) throw new ConflictException();
          }
          const n =
            await tx.$executeRaw`INSERT INTO attendance_session(organization_id,branch_id,student_id,membership_id,reservation_id,scheduled_end,checkin_actor,checkin_key,checkin_request,entry_method)
 SELECT ${org}::uuid,${branch}::uuid,${student}::uuid,${slot.membership}::uuid,id,ends,${actor},${key}::uuid,${requestId}::uuid,${action.code ? "qr" : "manual"} FROM reservation
 WHERE id=${slot.id}::uuid AND status='reserved' AND starts<=statement_timestamp() AND ends>statement_timestamp() ON CONFLICT DO NOTHING`;
          if (n !== 1) throw new ConflictException();
        }
      }
      const visits = await tx.$queryRaw<
        Visit[]
      >`SELECT ${projection} FROM attendance_session v LEFT JOIN departure_correction c ON c.visit_id=v.id
 WHERE v.organization_id=${org}::uuid AND v.branch_id=${branch}::uuid AND v.student_id=${student}::uuid ORDER BY v.checked_in DESC,v.id DESC LIMIT 30`;
      const seat =
        staff && !profile.archived && !visits.some((v) => !v.checkedOut)
          ? ((await active())?.seat ?? null)
          : null;
      return { visits, eligibleSeat: seat };
    });
  }
}
