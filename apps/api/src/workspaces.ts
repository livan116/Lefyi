import {
  NotFoundException,
  ForbiddenException,
  ConflictException,
} from "@nestjs/common";
import type { Hours } from "./hours";
import { Prisma, PrismaClient } from "@prisma/client";
import { PrismaPg } from "@prisma/adapter-pg";

type Workspace = {
  id: string;
  organization: string;
  organizationId: string;
  name: string;
  zone: string;
  role: string;
  opens: string | null;
  closes: string | null;
  version: number;
};

export class Workspaces {
  static readonly poolLimit = 10;
  readonly db: PrismaClient;
  constructor(connectionString: string) {
    this.db = new PrismaClient({
      adapter: new PrismaPg({
        connectionString,
        options: "-c timezone=UTC",
        max: Workspaces.poolLimit,
        connectionTimeoutMillis: 3000,
        statement_timeout: 4000,
      }),
    });
  }
  async checkRole() {
    const [role] = await this.db.$queryRaw<
      { safe: boolean }[]
    >`SELECT current_user = 'lefyi_app' AND NOT rolsuper AND NOT rolbypassrls AS safe FROM pg_roles WHERE rolname=current_user`;
    if (!role?.safe) throw Error("Restricted database role required");
  }
  async updateHours(
    principal: string,
    id: string,
    hours: Hours,
    requestId: string,
  ) {
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${principal},true),set_config('app.request_id',${requestId},true)`;
      const [grant] = await tx.$queryRaw<
        { role: string }[]
      >`SELECT role FROM branch_access WHERE principal=${principal} AND branch_id=${id}::uuid AND revoked_at IS NULL`;
      if (!grant) throw new NotFoundException();
      if (grant.role !== "owner") throw new ForbiddenException();
      await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtextextended(${id}::uuid::text,0))`;
      const [active] = await tx.$queryRaw<
        unknown[]
      >`SELECT id FROM reservation WHERE branch_id=${id}::uuid AND ends>now() AND (status IN ('reserved','blocked') OR (status='hold' AND expires_at>now())) LIMIT 1`;
      if (active) throw new ConflictException();
      const floating = await tx.$queryRaw<
        unknown[]
      >`SELECT id FROM fixed_membership WHERE branch_id=${id}::uuid AND seat_id IS NULL
        AND (end_exclusive-1+(closes<opens)::int+closes) AT TIME ZONE zone>now() LIMIT 1`;
      if (floating.length) throw new ConflictException();
      const [saved] = await tx.$queryRaw<
        Hours[]
      >`UPDATE branch SET opens=${hours.opens}::time, closes=${hours.closes}::time
        WHERE id=${id}::uuid AND version=${hours.version}
        RETURNING to_char(opens,'HH24:MI') AS opens,to_char(closes,'HH24:MI') AS closes,version`;
      if (!saved) throw new ConflictException();
      return saved;
    });
  }
  async dashboard(principal: string, id: string) {
    const [result] = await this.summaries(principal, id, false);
    const { branchId: _, name: __, zone: ___, finances, ...metrics } = result;
    return finances ? { ...metrics, finances } : metrics;
  }
  comparison(principal: string, id: string) {
    return this.summaries(principal, id, true);
  }
  private async summaries(principal: string, id: string, compare: boolean) {
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${principal},true)`;
      const filter = compare
        ? Prisma.sql`a.role='owner' AND b.organization_id IN (
        SELECT organization_id FROM branch_access WHERE branch_id=${id}::uuid AND principal=${principal} AND role='owner' AND revoked_at IS NULL
      )`
        : Prisma.sql`b.id=${id}::uuid AND a.role IN ('owner','manager','staff')`;
      const rows = await tx.$queryRaw<
        {
          branchId: string;
          name: string;
          zone: string;
          updated: string;
          seats: number;
          reserved: number;
          present: number;
          entries: number;
          admissions: { fresh: number; due: number; waiting: number };
          finances: {
            cashTodayPaise: number;
            returnedTodayPaise: number;
            manualTodayPaise: number;
            simulatedTodayPaise: number;
            outstandingPaise: number;
          } | null;
          active: number;
        }[]
      >`
        SELECT b.id AS "branchId",b.name,b.zone,to_char(statement_timestamp() AT TIME ZONE b.zone,'YYYY-MM-DD HH24:MI') AS updated,
         (SELECT jsonb_build_object('fresh',count(*) FILTER(WHERE stage='new'),
          'due',count(*) FILTER(WHERE follow_up<=(statement_timestamp() AT TIME ZONE b.zone)::date),
          'waiting',count(*) FILTER(WHERE stage='waiting')) FROM enquiry
          WHERE branch_id=b.id AND stage NOT IN ('admitted','lost')) AS admissions,
         CASE WHEN a.role='owner' THEN (
          SELECT jsonb_build_object(
            'cashTodayPaise',coalesce(p.today,0),
            'returnedTodayPaise',coalesce(p.returned,0),
            'manualTodayPaise',coalesce(p.manual,0),
            'simulatedTodayPaise',coalesce(p.simulated,0),
            'outstandingPaise',totals.billed-coalesce(p.paid,0))
          FROM (
            SELECT sum(c.amount) AS paid,
             -sum(c.amount) FILTER(WHERE c.amount<0 AND c.return_method IS NULL AND c.recorded_at>=date_trunc('day',statement_timestamp(),b.zone)) AS returned,
             sum(c.amount) FILTER(WHERE (c.transfer_id IS NOT NULL OR c.return_method='manual_upi') AND c.recorded_at>=date_trunc('day',statement_timestamp(),b.zone)) AS manual,
             sum(c.amount) FILTER(WHERE (c.online_id IS NOT NULL OR c.return_method='sandbox') AND c.recorded_at>=date_trunc('day',statement_timestamp(),b.zone)) AS simulated,
             sum(c.amount) FILTER(WHERE c.transfer_id IS NULL AND c.online_id IS NULL AND c.return_method IS NULL AND c.recorded_at>=date_trunc('day',statement_timestamp(),b.zone)) AS today
            FROM hall_cash c WHERE c.branch_id=b.id
          ) p
         ) END AS finances,
         (SELECT count(*)::int FROM seat WHERE organization_id=b.organization_id AND branch_id=b.id) AS seats,
         (SELECT count(*)::int FROM reservation WHERE organization_id=b.organization_id AND branch_id=b.id
          AND status='reserved' AND starts<=statement_timestamp() AND ends>statement_timestamp()) AS reserved,
         (SELECT count(*)::int FROM attendance_session WHERE organization_id=b.organization_id AND branch_id=b.id AND checked_out IS NULL) AS present,
         (SELECT count(*)::int FROM attendance_session WHERE organization_id=b.organization_id AND branch_id=b.id
          AND checked_in>=date_trunc('day',statement_timestamp(),b.zone)) AS entries,
         totals.active
        FROM branch b JOIN branch_access a ON a.organization_id=b.organization_id AND a.branch_id=b.id
        CROSS JOIN LATERAL (
          SELECT coalesce(sum(price_paise),0) AS billed,
            (count(DISTINCT student_id) FILTER (WHERE
              (first_day+opens) AT TIME ZONE zone<=statement_timestamp()
              AND (frozen_from IS NULL OR statement_timestamp()<((frozen_from+opens) AT TIME ZONE zone)
                OR statement_timestamp()>=((frozen_until+opens) AT TIME ZONE zone))
              AND (end_exclusive-1+(closes<opens)::int+closes) AT TIME ZONE zone>statement_timestamp()))::int AS active
          FROM fixed_membership WHERE organization_id=b.organization_id AND branch_id=b.id
        ) totals
        WHERE a.principal=${principal} AND a.revoked_at IS NULL AND ${filter} ORDER BY b.name,b.id`;
      if (!rows.length) throw new NotFoundException();
      return rows;
    });
  }
  async directory(principal: string, select?: string) {
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${principal},true)`;
      const branches = await tx.$queryRaw<Workspace[]>`
 SELECT b.id, b.name, b.zone, o.id AS "organizationId", o.name AS organization, a.role,
   b.version,to_char(b.opens,'HH24:MI') AS opens,to_char(b.closes,'HH24:MI') AS closes
 FROM branch_access a JOIN branch b ON (b.organization_id,b.id)=(a.organization_id,a.branch_id)
 JOIN organization o ON o.id=b.organization_id
 WHERE a.principal=${principal} AND a.revoked_at IS NULL
 ORDER BY o.name,b.name,b.id LIMIT 100`;
      if (select) {
        const chosen = branches.find((b) => b.id === select);
        if (!chosen) throw new NotFoundException();
        const data = {
          organizationId: chosen.organizationId,
          branchId: chosen.id,
        };
        await tx.preference.upsert({
          where: { principal },
          create: { principal, ...data },
          update: data,
        });
      }
      const saved = await tx.preference.findUnique({ where: { principal } });
      return {
        branches,
        selected: branches.find((b) => b.id === saved?.branchId)?.id ?? null,
      };
    });
  }
}
