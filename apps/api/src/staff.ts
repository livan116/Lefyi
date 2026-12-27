import {
  BadRequestException,
  ConflictException,
  NotFoundException,
} from "@nestjs/common";
import type { PrismaClient } from "@prisma/client";

export class Staff {
  constructor(private db: PrismaClient) {}
  async list(actor: string, branch?: string) {
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
      if (branch) {
        const rows = await tx.$queryRaw<
          unknown[]
        >`SELECT 1 FROM branch_access WHERE branch_id=${branch}::uuid AND role='owner' AND revoked_at IS NULL`;
        if (!rows.length) throw new NotFoundException();
      }
      const [result] = await tx.$queryRaw<
        { items: unknown[] }[]
      >`SELECT staff_list(${branch ?? null}::uuid) AS items`;
      return result;
    });
  }
  async change(
    actor: string,
    target: string,
    operation: string,
    request: string,
    nonce: string | null,
  ) {
    if (
      !["invite", "accept", "decline", "cancel", "revoke"].includes(
        operation,
      ) ||
      (operation === "invite") !== !!nonce
    )
      throw new BadRequestException();
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
      const [{ id }] = await tx.$queryRaw<
        { id: string }[]
      >`SELECT staff_change(${operation},${target}::uuid,${nonce}::uuid,${request}::uuid) AS id`;
      if (id === "denied") throw new NotFoundException();
      if (id === "conflict") throw new ConflictException();
      return { id };
    });
  }
}
