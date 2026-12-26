import {
  NotFoundException,
  ForbiddenException,
  ConflictException,
} from "@nestjs/common";
import type { Hours } from "./hours";
import { PrismaClient } from "@prisma/client";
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
  readonly db: PrismaClient;
  constructor(connectionString: string) {
    this.db = new PrismaClient({
      adapter: new PrismaPg({
        connectionString,
        options: "-c timezone=UTC",
        max: 5,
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
      const [saved] = await tx.$queryRaw<
        Hours[]
      >`UPDATE branch SET opens=${hours.opens}::time, closes=${hours.closes}::time
        WHERE id=${id}::uuid AND version=${hours.version}
        RETURNING to_char(opens,'HH24:MI') AS opens,to_char(closes,'HH24:MI') AS closes,version`;
      if (!saved) throw new ConflictException();
      return saved;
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
