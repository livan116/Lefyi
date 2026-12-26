import { NotFoundException } from "@nestjs/common";
import { PrismaClient } from "@prisma/client";
import { PrismaPg } from "@prisma/adapter-pg";

type Workspace = {
  id: string;
  organization: string;
  organizationId: string;
  name: string;
  zone: string;
  role: string;
};

export class Workspaces {
  readonly db: PrismaClient;
  constructor(connectionString: string) {
    this.db = new PrismaClient({
      adapter: new PrismaPg({
        connectionString,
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
  async directory(principal: string, select?: string) {
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${principal},true)`;
      const branches = await tx.$queryRaw<Workspace[]>`
 SELECT b.id, b.name, b.zone, o.id AS "organizationId", o.name AS organization, a.role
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
