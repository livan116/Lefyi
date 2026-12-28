import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  NotFoundException,
} from "@nestjs/common";
import { PrismaClient, Prisma } from "@prisma/client";
import { cleanPhoto, scanPhoto } from "./ticket-photo";

type Scope = { role: string };
const categories = [
  "ac",
  "wifi",
  "noise",
  "charging",
  "water",
  "washroom",
  "furniture",
  "other",
];
const uuid =
  /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i;

export class Tickets {
  constructor(
    private db: PrismaClient,
    private scan = scanPhoto,
  ) {}
  async photo(
    actor: string,
    branch: string,
    id: string,
    upload?: { bytes: Buffer; mime: string },
  ) {
    const check = () =>
      this.run(actor, branch, async (tx, scope) => {
        const [item] = await tx.$queryRaw<
          { status: string }[]
        >`SELECT status FROM service_ticket WHERE id=${id}::uuid AND branch_id=${branch}::uuid`;
        if (!item) throw new NotFoundException();
        if (upload && (scope.role !== "student" || item.status !== "open"))
          throw new ForbiddenException();
        if (!upload) {
          const [photo] = await tx.$queryRaw<
            { image: Uint8Array }[]
          >`SELECT image FROM ticket_photo WHERE ticket_id=${id}::uuid`;
          if (!photo) throw new NotFoundException();
          return Buffer.from(photo.image);
        }
      });
    const existing = await check();
    if (!upload) return existing!;
    const image = await cleanPhoto(upload.bytes, upload.mime, this.scan);
    return this.run(actor, branch, async (tx) => {
      const count =
        await tx.$executeRaw`INSERT INTO ticket_photo(ticket_id,image) SELECT id,${image} FROM service_ticket WHERE id=${id}::uuid AND branch_id=${branch}::uuid AND status='open' ON CONFLICT DO NOTHING`;
      if (!count) {
        const [same] =
          (await tx.$queryRaw`SELECT 1 FROM ticket_photo WHERE ticket_id=${id}::uuid AND image=${image}`) as unknown[];
        if (!same) throw new ConflictException();
      }
      return image;
    });
  }
  private run<T>(
    actor: string,
    branch: string,
    fn: (tx: Prisma.TransactionClient, scope: Scope) => Promise<T>,
  ) {
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
      const [scope] = await tx.$queryRaw<
        Scope[]
      >`SELECT role FROM branch_access WHERE branch_id=${branch}::uuid AND principal=${actor} AND revoked_at IS NULL`;
      if (!scope) throw new NotFoundException();
      return fn(tx, scope);
    });
  }
  list(actor: string, branch: string, query: Record<string, unknown>) {
    const { after, status = "active" } = query;
    if (
      Object.keys(query).some((k) => !["status", "after"].includes(k)) ||
      typeof status !== "string" ||
      !["active", "closed", "maintenance", "overdue"].includes(status) ||
      (after !== undefined && (typeof after !== "string" || !uuid.test(after)))
    )
      throw new BadRequestException();
    return this.run(actor, branch, async (tx, scope) => {
      const [result] = await tx.$queryRaw<
        { valid: boolean; count: number; items: { id: string }[] }[]
      >`
     WITH anchor AS (SELECT created_at,id FROM service_ticket WHERE branch_id=${branch}::uuid AND id=${after ?? null}::uuid),
     scoped AS NOT MATERIALIZED (SELECT *,created_at+CASE WHEN urgent THEN interval '4 hours' ELSE interval '24 hours' END AS deadline FROM service_ticket WHERE branch_id=${branch}::uuid),
     queue AS NOT MATERIALIZED (SELECT * FROM scoped WHERE CASE ${status}::text WHEN 'closed' THEN status='closed' WHEN 'maintenance' THEN maintenance AND status IN ('open','assigned') WHEN 'overdue' THEN status IN ('open','assigned') AND deadline<now() ELSE status<>'closed' END),
     page AS (
       SELECT id,category,detail,status,resolution,version,created_at AS "createdAt",updated_at AS "updatedAt",
       urgent,maintenance,started_at AS "startedAt",deadline AS "dueAt",status IN ('open','assigned') AND deadline<now() AS overdue,
       EXISTS(SELECT FROM ticket_photo WHERE ticket_id=queue.id) AS "hasPhoto",
       coalesce(assignee=${actor} AND ${scope.role !== "student"}::boolean,false) AS mine
       FROM queue WHERE ${after ?? null}::uuid IS NULL OR (created_at,id)>(SELECT created_at,id FROM anchor)
       ORDER BY created_at,id LIMIT 26
     )
     SELECT ${after ?? null}::uuid IS NULL OR EXISTS(SELECT FROM anchor) AS valid,
     (SELECT count(*)::int FROM queue) AS count,
     coalesce(jsonb_agg(page ORDER BY "createdAt",id),'[]'::jsonb) AS items FROM page`;
      if (!result.valid) throw new NotFoundException();
      return {
        count: result.count,
        items: result.items.slice(0, 25),
        next: result.items.length > 25 ? result.items[24].id : null,
      };
    });
  }
  change(
    actor: string,
    branch: string,
    target: string | null,
    key: string,
    body: unknown,
  ) {
    if (
      !body ||
      typeof body !== "object" ||
      Array.isArray(body) ||
      !key ||
      !uuid.test(key)
    )
      throw new BadRequestException();
    const fields = Object.keys(body).sort().join(",");
    const input = body as Record<string, unknown>;
    const action = target ? input.action : "create";
    const version = target ? input.version : 0;
    const category = target ? null : input.category;
    const raw = action === "create" ? input.detail : input.resolution;
    const message = typeof raw === "string" ? raw.trim() : null;
    if (!target) {
      if (
        fields !== "category,detail" ||
        typeof category !== "string" ||
        !categories.includes(category)
      )
        throw new BadRequestException();
    } else if (
      typeof action !== "string" ||
      !["claim", "release", "resolve", "confirm", "reopen", "start"].includes(
        action,
      ) ||
      (action === "start" && typeof input.urgent !== "boolean") ||
      fields !==
        (action === "start"
          ? "action,urgent,version"
          : action === "resolve"
            ? "action,resolution,version"
            : "action,version") ||
      typeof version !== "number" ||
      !Number.isInteger(version) ||
      version < 1 ||
      version > 2147483646
    )
      throw new BadRequestException();
    if (
      (action === "create" || action === "resolve") &&
      (!message ||
        message.length < 3 ||
        message.length > 500 ||
        /\p{Cc}/u.test(message))
    )
      throw new BadRequestException();
    return this.run(actor, branch, async (tx, scope) => {
      if (
        (scope.role === "student") !==
        ["create", "confirm", "reopen"].includes(String(action))
      )
        throw new ForbiddenException();
      if (action === "start") {
        const [started] = await tx.$queryRaw<
          { id: string | null }[]
        >`SELECT start_ticket(${branch}::uuid,${target}::uuid,${key}::uuid,${version}::int,${input.urgent}::boolean) AS id`;
        if (!started.id) throw new ConflictException();
        return { id: started.id };
      }
      const [row] = await tx.$queryRaw<
        { id: string | null }[]
      >`SELECT change_ticket(${branch}::uuid,${target}::uuid,${key}::uuid,${action}::text,${version}::int,${category}::text,${message}::text) AS id`;
      if (!row.id) throw new ConflictException();
      return { id: row.id };
    });
  }
}
