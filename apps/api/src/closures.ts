import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  NotFoundException,
  UnprocessableEntityException,
} from "@nestjs/common";
import type { PrismaClient, Prisma } from "@prisma/client";

export async function checkClosures(
  tx: Prisma.TransactionClient,
  branch: string,
  start: string,
  days: number,
  closes: string,
  opens: string,
) {
  const extra = closes < opens && closes !== "00:00" ? 1 : 0;
  const closed = await tx.$queryRaw<
    unknown[]
  >`SELECT 1 FROM branch_closure WHERE branch_id=${branch}::uuid AND removed_at IS NULL
 AND closed_on>=${start}::date AND closed_on<${start}::date+${days + extra}::int LIMIT 1`;
  if (closed.length) throw new UnprocessableEntityException();
}

type Change =
  { request: string; day: string } | { request: string; remove: string };
export class Closures {
  constructor(private db: PrismaClient) {}
  list(actor: string, branch: string, edit?: Change) {
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
      if (edit)
        await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtextextended(${branch}::uuid::text,0))`;
      const [scope] = await tx.$queryRaw<
        { role: string; org: string; zone: string }[]
      >`SELECT a.role,a.organization_id AS org,b.zone FROM branch_access a JOIN branch b ON b.id=a.branch_id WHERE a.branch_id=${branch}::uuid AND a.principal=${actor} AND a.revoked_at IS NULL`;
      if (!scope) throw new NotFoundException();
      if (edit) {
        if (scope.role !== "owner") throw new ForbiddenException();
        if ("day" in edit) {
          const day = edit.day;
          if (
            typeof day !== "string" ||
            !/^\d{4}-\d\d-\d\d$/.test(day) ||
            !Number.isFinite(Date.parse(day)) ||
            new Date(day).toISOString().slice(0, 10) !== day ||
            day.startsWith("0000")
          )
            throw new BadRequestException();
          const [valid] = await tx.$queryRaw<
            unknown[]
          >`SELECT 1 WHERE ${day}::date BETWEEN (now() AT TIME ZONE ${scope.zone})::date+1 AND (now() AT TIME ZONE ${scope.zone})::date+366`;
          if (!valid) throw new UnprocessableEntityException();
          const [blocked] = await tx.$queryRaw<unknown[]>`SELECT 1 WHERE EXISTS(
       SELECT FROM reservation WHERE branch_id=${branch}::uuid AND (status IN ('reserved','blocked') OR (status='hold' AND expires_at>clock_timestamp()))
       AND starts<((${day}::date+1)::timestamp AT TIME ZONE ${scope.zone}) AND ends>(${day}::timestamp AT TIME ZONE ${scope.zone})
     ) OR EXISTS(
       SELECT FROM fixed_membership WHERE branch_id=${branch}::uuid AND seat_id IS NULL AND first_day<=${day}::date
       AND end_exclusive-1+(closes<opens)::int+closes>${day}::timestamp
     )`;
          if (blocked) throw new ConflictException();
          await tx.$executeRaw`INSERT INTO branch_closure(organization_id,branch_id,closed_on,actor,request_id) VALUES(${scope.org}::uuid,${branch}::uuid,${day}::date,${actor},${edit.request}::uuid) ON CONFLICT DO NOTHING`;
        } else {
          const changed =
            await tx.$executeRaw`UPDATE branch_closure SET removed_at=now(),removed_by=${actor},removal_request=${edit.request}::uuid WHERE id=${edit.remove}::uuid AND branch_id=${branch}::uuid AND removed_at IS NULL AND closed_on>(now() AT TIME ZONE ${scope.zone})::date`;
          if (!changed) throw new NotFoundException();
        }
      }
      return tx.$queryRaw<
        { id: string; day: string }[]
      >`SELECT id,to_char(closed_on,'YYYY-MM-DD') AS day FROM branch_closure WHERE branch_id=${branch}::uuid AND removed_at IS NULL AND closed_on>=(now() AT TIME ZONE ${scope.zone})::date ORDER BY closed_on`;
    });
  }
}
