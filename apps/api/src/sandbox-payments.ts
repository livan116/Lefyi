import {
  BadRequestException,
  ConflictException,
  UnauthorizedException,
} from "@nestjs/common";
import type { PrismaClient } from "@prisma/client";
import {
  createHmac,
  randomBytes,
  randomUUID,
  timingSafeEqual,
} from "node:crypto";

const identifier =
  /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i;
type ProviderRecord = {
  order: string;
  account: string;
  amount: number;
  currency: "INR";
  payment: string;
  outcome: "failed" | "captured" | null;
  state: string;
};

// Process-local signing key. Reconciliation recreates a signed delivery from
// the stored simulator outcome after a restart, without trusting Flutter.
export class SandboxPayments {
  private readonly secret = randomBytes(32);
  constructor(private db: PrismaClient) {}
  private timer?: NodeJS.Timeout;
  onModuleInit() {
    this.timer = setInterval(() => {
      this.reconcile().catch(() =>
        console.warn("Sandbox reconciliation failed. Retrying next minute."),
      );
    }, 60000);
    this.timer.unref();
  }
  onModuleDestroy() {
    clearInterval(this.timer);
  }
  async reconcile() {
    const [row] = await this.db.$queryRaw<
      { count: number }[]
    >`SELECT sandbox_reconcile() AS count`;
    return row.count;
  }
  sign(bytes: Buffer) {
    return createHmac("sha256", this.secret).update(bytes).digest("hex");
  }
  async ingest(bytes: Buffer | undefined, signature: string | undefined) {
    if (
      !bytes ||
      !signature ||
      !/^[a-f0-9]{64}$/.test(signature) ||
      !timingSafeEqual(
        Buffer.from(this.sign(bytes), "hex"),
        Buffer.from(signature, "hex"),
      )
    )
      throw new UnauthorizedException();
    let payload;
    try {
      payload = JSON.parse(bytes.toString("utf8"));
    } catch {
      throw new BadRequestException();
    }
    if (
      !payload ||
      typeof payload.event !== "string" ||
      !identifier.test(payload.event) ||
      typeof payload.order !== "string" ||
      !identifier.test(payload.order)
    )
      throw new BadRequestException();
    const { event, ...data } = payload;
    const [{ result }] = await this.db.$queryRaw<
      { result: string }[]
    >`SELECT sandbox_apply(${event}::uuid,${JSON.stringify(data)}::jsonb) AS result`;
    if (["unknown", "conflict", "mismatch"].includes(result))
      throw new ConflictException();
    return { result };
  }
  async run(
    actor: string,
    branch: string,
    student: string,
    membership: string,
    trace: string,
    body: unknown,
    key?: string,
  ) {
    if (!body || typeof body !== "object" || Array.isArray(body))
      throw new BadRequestException();
    const { order, action } = body as Record<string, unknown>;
    const fields = Object.keys(body).sort().join(",");
    if (fields === "action" && action === "offerRenewal") {
      if (!key || !identifier.test(key)) throw new BadRequestException();
      return this.db.$transaction(async (tx) => {
        await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
        const [row] = await tx.$queryRaw<
          { order: string | null }[]
        >`SELECT offer_renewal(${branch}::uuid,${student}::uuid,${membership}::uuid,${key}::uuid,${trace}::uuid) AS "order"`;
        if (!row.order) throw new ConflictException();
        const [offer] = await tx.$queryRaw<
          { order: string; state: string; amountPaise: number }[]
        >`SELECT id AS "order",state,amount AS "amountPaise" FROM sandbox_order WHERE id=${row.order}::uuid`;
        if (!offer) throw new ConflictException();
        return offer;
      });
    }
    if (fields === "") {
      if (!key || !identifier.test(key)) throw new BadRequestException();
    } else if (
      fields !== "action,order" ||
      typeof order !== "string" ||
      !identifier.test(order) ||
      typeof action !== "string" ||
      !["capture", "fail", "delay", "reconcile", "return"].includes(action)
    )
      throw new BadRequestException();
    if (action === "return") {
      return this.db.$transaction(async (tx) => {
        await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
        const [row] = await tx.$queryRaw<
          { amount: number | null }[]
        >`SELECT sandbox_return(${branch}::uuid,${student}::uuid,${membership}::uuid,${order}::uuid,${trace}::uuid) AS amount`;
        if (row.amount === null) throw new ConflictException();
        return { order, state: "returned", amountPaise: row.amount };
      });
    }
    const outcome =
      action === "fail"
        ? "failed"
        : action === "capture" || action === "delay"
          ? "captured"
          : null;
    const record = await this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
      const lookup = async (invoice: string) => {
        const [row] = await tx.$queryRaw<
          { item: ProviderRecord | null }[]
        >`SELECT sandbox_checkout(${branch}::uuid,${student}::uuid,${invoice}::uuid,${order ? null : key}::uuid,${trace}::uuid,${order ?? null}::uuid,${outcome}::text) AS item`;
        return row.item;
      };
      // Acquire the source invoice lock before resolving a concurrent capture.
      // A fresh statement then sees the order on its new invoice.
      const original = await lookup(membership);
      if (original) return original;
      if (order) {
        const [destination] = await tx.$queryRaw<
          { id: string }[]
        >`SELECT o.membership_id AS id FROM sandbox_order o JOIN fixed_membership m ON m.id=o.renewal_source WHERE o.id=${order}::uuid AND m.id=${membership}::uuid AND m.student_id=${student}::uuid AND m.branch_id=${branch}::uuid AND o.state='captured'`;
        if (destination) {
          const moved = await lookup(destination.id);
          if (moved) return moved;
        }
      }
      throw new ConflictException();
    });
    const { state, ...details } = record;
    if (!order || action === "delay" || !details.outcome || state !== "pending")
      return { order: details.order, state, amountPaise: details.amount };
    const bytes = Buffer.from(
      JSON.stringify({ event: randomUUID(), ...details }),
    );
    const { result } = await this.ingest(bytes, this.sign(bytes));
    return { order: details.order, state: result, amountPaise: details.amount };
  }
}
