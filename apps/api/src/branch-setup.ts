import {
  BadRequestException,
  ConflictException,
  NotFoundException,
} from "@nestjs/common";
import type { PrismaClient } from "@prisma/client";
import { parseHours } from "./hours";
function cleanName(name: unknown) {
  if (
    typeof name !== "string" ||
    /[\p{Cc}\p{Cs}\p{Zl}\p{Zp}\u202a-\u202e\u2066-\u2069]/u.test(name)
  )
    throw new BadRequestException();
  const label = name.trim().normalize("NFC").replace(/ +/g, " ");
  if (!/[\p{L}\p{N}]/u.test(label) || label.length > 60)
    throw new BadRequestException();
  return label;
}

export async function registerHall(
  db: PrismaClient,
  actor: string,
  key: string,
  request: string,
  body: unknown,
) {
  if (
    !body ||
    typeof body !== "object" ||
    Object.keys(body).sort().join(",") !== "branch,organization"
  )
    throw new BadRequestException();
  const data = body as Record<string, unknown>;
  const hall = cleanName(data.organization),
    site = cleanName(data.branch);
  return db.$transaction(async (tx) => {
    await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
    const [{ id }] = await tx.$queryRaw<
      { id: string }[]
    >`SELECT register_hall(${hall},${site},${key}::uuid,${request}::uuid) AS id`;
    if (id === "denied") throw new NotFoundException();
    if (id === "conflict") throw new ConflictException();
    return { id };
  });
}

export async function setupBranch(
  db: PrismaClient,
  principal: string,
  org: string,
  key: string,
  request: string,
  body: unknown,
) {
  if (
    !body ||
    typeof body !== "object" ||
    Object.keys(body).sort().join(",") !== "closes,name,opens,seats"
  )
    throw new BadRequestException();
  const { name, opens, closes, seats } = body as {
    name: string;
    opens: string;
    closes: string;
    seats: number;
  };
  parseHours({ opens, closes, version: 1 });
  if (!Number.isSafeInteger(seats) || seats < 0 || seats > 100)
    throw new BadRequestException();
  const label = cleanName(name);
  return db.$transaction(async (tx) => {
    await tx.$queryRaw`SELECT set_config('app.principal',${principal},true)`;
    const [{ id }] = await tx.$queryRaw<
      { id: string }[]
    >`SELECT setup_branch(${org}::uuid,${label},${opens}::time,${closes}::time,${seats}::integer,${key}::uuid,${request}::uuid) AS id`;
    if (id === "denied") throw new NotFoundException();
    if (id === "conflict") throw new ConflictException();
    return { id };
  });
}
