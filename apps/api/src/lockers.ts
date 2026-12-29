import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  NotFoundException,
} from "@nestjs/common";
import { PrismaClient } from "@prisma/client";

const uuid =
  /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i;
function dates(a: unknown, b: unknown) {
  const valid = (v: unknown): v is string =>
    typeof v === "string" &&
    /^20\d\d-\d\d-\d\d$/.test(v) &&
    Number.isFinite(Date.parse(v)) &&
    new Date(v).toISOString().startsWith(v);
  if (
    !valid(a) ||
    !valid(b) ||
    a > b ||
    Date.parse(b) - Date.parse(a) >= 365 * 86400000
  )
    throw new BadRequestException();
}
export class Lockers {
  constructor(private db: PrismaClient) {}
  list(actor: string, branch: string, q: Record<string, unknown>) {
    const { start, finish, view, offset = "0" } = q;
    if (
      Object.keys(q).some(
        (k) => !["start", "finish", "view", "offset"].includes(k),
      ) ||
      !["inventory", "requests"].includes(String(view)) ||
      typeof view !== "string" ||
      typeof offset !== "string" ||
      !/^\d{1,5}$/.test(offset)
    )
      throw new BadRequestException();
    dates(start, finish);
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
      const [page] = await tx.$queryRaw<
        { items: unknown[] | null }[]
      >`SELECT locker_page(${branch}::uuid,${start}::date,${finish}::date,${view === "requests"},${Number(offset)}::int) AS items`;
      if (!page.items) throw new NotFoundException();
      return { items: page.items.slice(0, 25), more: page.items.length > 25 };
    });
  }
  change(actor: string, branch: string, key: string, body: unknown) {
    if (
      typeof key !== "string" ||
      !uuid.test(key) ||
      !body ||
      typeof body !== "object" ||
      Array.isArray(body)
    )
      throw new BadRequestException();
    const { action, id, label, rent, deposit, start, finish } = body as Record<
      string,
      unknown
    >;
    const money = (v: unknown) =>
      typeof v === "number" && Number.isInteger(v) && v >= 0 && v <= 99999999;
    if (action === "add") {
      if (
        Object.keys(body).length !== 4 ||
        typeof label !== "string" ||
        !/^[A-Z0-9][A-Z0-9-]{0,15}$/.test(label) ||
        !money(rent) ||
        !money(deposit)
      )
        throw new BadRequestException();
    } else {
      if (
        typeof id !== "string" ||
        !uuid.test(id) ||
        typeof action !== "string"
      )
        throw new BadRequestException();
      if (action === "request" && Object.keys(body).length === 4)
        dates(start, finish);
      else if (
        Object.keys(body).length !== 2 ||
        ![
          "approve",
          "cancel",
          "decline",
          "collect",
          "release",
          "refund",
        ].includes(action)
      )
        throw new BadRequestException();
    }
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
      const [{ id }] = await tx.$queryRaw<
        { id: string }[]
      >`SELECT locker_action(${branch}::uuid,${key}::uuid,${JSON.stringify(body)}::jsonb) AS id`;
      if (id === "missing") throw new NotFoundException();
      if (id === "denied") throw new ForbiddenException();
      if (id === "conflict") throw new ConflictException();
      return { id };
    });
  }
}
