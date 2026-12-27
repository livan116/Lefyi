import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  NotFoundException,
} from "@nestjs/common";
import { PrismaClient } from "@prisma/client";

type Payment = { key: string; trace: string; body: unknown };
function parse(body: unknown) {
  if (
    !body ||
    typeof body !== "object" ||
    Object.keys(body).sort().join(",") !== "amountPaise,expectedPaise"
  )
    throw new BadRequestException();
  const { amountPaise, expectedPaise } = body as Record<string, number>;
  if (
    ![amountPaise, expectedPaise].every(
      (n) => Number.isSafeInteger(n) && n > 0 && n <= 99999999,
    )
  )
    throw new BadRequestException();
  return { amountPaise, expectedPaise };
}
export class Collections {
  constructor(private db: PrismaClient) {}
  invoice(
    actor: string,
    branch: string,
    student: string,
    id: string,
    payment?: Payment,
  ) {
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
      const [bill] = await tx.$queryRaw<
        { role: string; totalPaise: number; invoiceNumber: string }[]
      >`
 SELECT a.role,m.price_paise AS "totalPaise",m.invoice_number AS "invoiceNumber" FROM fixed_membership m JOIN branch_access a ON a.branch_id=m.branch_id AND a.organization_id=m.organization_id
 WHERE m.branch_id=${branch}::uuid AND m.student_id=${student}::uuid AND m.id=${id}::uuid AND m.price_paise>0 AND a.principal=${actor} AND a.revoked_at IS NULL`;
      if (!bill) throw new NotFoundException();
      let receiptId: string | null = null;
      if (payment) {
        if (!["owner", "manager", "staff"].includes(bill.role))
          throw new ForbiddenException();
        const { amountPaise, expectedPaise } = parse(payment.body);
        const [result] = await tx.$queryRaw<
          { id: string | null }[]
        >`SELECT record_cash(${branch}::uuid,${student}::uuid,${id}::uuid,${payment.key}::uuid,${payment.trace}::uuid,${amountPaise}::int,${expectedPaise}::int) AS id`;
        if (!result.id) throw new ConflictException();
        receiptId = result.id;
      }
      const receipts = await tx.$queryRaw<
        {
          id: string;
          amountPaise: number;
          balancePaise: number;
          recordedAt: Date;
        }[]
      >`
 SELECT id,amount AS "amountPaise",balance_before-amount AS "balancePaise",recorded_at AS "recordedAt" FROM hall_cash WHERE membership_id=${id}::uuid ORDER BY balance_before`;
      const paidPaise = receipts.reduce((sum, r) => sum + r.amountPaise, 0);
      const duePaise = bill.totalPaise - paidPaise;
      return {
        invoiceNumber: bill.invoiceNumber,
        totalPaise: bill.totalPaise,
        paidPaise,
        duePaise,
        status: duePaise === 0 ? "paid" : paidPaise ? "partial" : "unpaid",
        receiptId,
        receipts,
      };
    });
  }
}
