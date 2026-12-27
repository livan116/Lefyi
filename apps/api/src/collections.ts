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
  register(
    actor: string,
    branch: string,
    day: string,
    edit?: { body: unknown; request: string },
  ) {
    if (
      !/^\d{4}-\d\d-\d\d$/.test(day) ||
      !Number.isFinite(Date.parse(day)) ||
      new Date(day).toISOString().slice(0, 10) !== day ||
      day.startsWith("0000")
    )
      throw new BadRequestException();
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
      const [access] = await tx.$queryRaw<
        { org: string; role: string; zone: string; complete: boolean }[]
      >`
       SELECT a.organization_id AS org,a.role,b.zone,${day}::date<(statement_timestamp() AT TIME ZONE b.zone)::date AS complete
       FROM branch_access a JOIN branch b ON b.id=a.branch_id
       WHERE a.branch_id=${branch}::uuid AND a.principal=${actor} AND a.revoked_at IS NULL AND a.role IN ('owner','manager','staff')`;
      if (!access) throw new NotFoundException();
      if (!access.complete) throw new BadRequestException();
      // Drain any collections begun just before midnight before counting the completed day.
      await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtextextended(${branch}::uuid::text,18))`;
      const [total] = await tx.$queryRaw<{ amount: bigint; count: number }[]>`
       SELECT coalesce(sum(c.amount),0) AS amount,count(*)::int AS count FROM hall_cash c JOIN fixed_membership m ON m.id=c.membership_id
       WHERE m.branch_id=${branch}::uuid AND c.recorded_at>=${day}::date::timestamp AT TIME ZONE ${access.zone}
        AND c.recorded_at<(${day}::date+1)::timestamp AT TIME ZONE ${access.zone}`;
      const cashPaise = Number(total.amount);
      const data = edit?.body as Record<string, unknown> | undefined;
      const adding =
        data &&
        Object.keys(data).sort().join(",") ===
          "amountPaise,category,requestKey";
      if (adding) {
        if (access.role !== "owner") throw new ForbiddenException();
        const { category, amountPaise, requestKey } = data;
        if (
          typeof category !== "string" ||
          !["supplies", "utilities", "maintenance", "withdrawal"].includes(
            category,
          ) ||
          typeof amountPaise !== "number" ||
          !Number.isSafeInteger(amountPaise) ||
          amountPaise < 1 ||
          amountPaise > 99999999 ||
          typeof requestKey !== "string" ||
          !/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(
            requestKey,
          )
        )
          throw new BadRequestException();
        const [prior] = await tx.$queryRaw<
          { same: boolean }[]
        >`SELECT branch_id=${branch}::uuid AND day=${day}::date AND category=${category} AND amount=${amountPaise} AS same FROM drawer_entry WHERE actor=${actor} AND request_key=${requestKey}::uuid`;
        if (prior && !prior.same) throw new ConflictException();
        if (!prior) {
          const n =
            await tx.$executeRaw`INSERT INTO drawer_entry(organization_id,branch_id,day,category,amount,actor,request_key,request_id)
          SELECT ${access.org}::uuid,${branch}::uuid,${day}::date,${category},${amountPaise},${actor},${requestKey}::uuid,${edit!.request}::uuid
          WHERE NOT EXISTS(SELECT FROM cash_close WHERE branch_id=${branch}::uuid AND day=${day}::date) ON CONFLICT DO NOTHING`;
          if (!n) throw new ConflictException();
        }
      }
      const outgoing = await tx.$queryRaw<
        { id: string; category: string; amountPaise: number }[]
      >`SELECT id,category,amount AS "amountPaise" FROM drawer_entry WHERE branch_id=${branch}::uuid AND day=${day}::date ORDER BY recorded_at DESC,id`;
      const outgoingPaise = outgoing.reduce((sum, e) => sum + e.amountPaise, 0);
      if (edit && !adding) {
        if (!edit.body || typeof edit.body !== "object")
          throw new BadRequestException();
        const fields = Object.keys(edit.body).sort().join(",");
        const { openingPaise, countedPaise, decision } = edit.body as {
          openingPaise: number;
          countedPaise: number;
          decision: string;
        };
        if (
          fields === "countedPaise,openingPaise" ||
          fields === "countedPaise,openingPaise,outgoingPaise"
        ) {
          if (access.role === "owner") throw new ForbiddenException();
          if ((data?.outgoingPaise ?? 0) !== outgoingPaise)
            throw new ConflictException();
          if (
            ![openingPaise, countedPaise].every(
              (n) => Number.isSafeInteger(n) && n >= 0 && n <= 99999999,
            )
          )
            throw new BadRequestException();
          const n =
            await tx.$executeRaw`INSERT INTO cash_close(organization_id,branch_id,day,opening,counted,receipts,submitted_by,submission,outgoing)
            VALUES(${access.org}::uuid,${branch}::uuid,${day}::date,${openingPaise},${countedPaise},${total.amount},${actor},${edit.request}::uuid,${outgoingPaise}) ON CONFLICT DO NOTHING`;
          if (!n) throw new ConflictException();
        } else if (
          fields === "decision" &&
          ["accepted", "investigate"].includes(decision)
        ) {
          if (access.role !== "owner") throw new ForbiddenException();
          const n =
            await tx.$executeRaw`UPDATE cash_close SET decision=${decision},reviewed_at=clock_timestamp(),reviewed_by=${actor},review=${edit.request}::uuid WHERE branch_id=${branch}::uuid AND day=${day}::date AND decision IS NULL AND receipts=${total.amount}`;
          if (!n) throw new ConflictException();
        } else throw new BadRequestException();
      }
      const [row] = await tx.$queryRaw<
        {
          opening: number;
          counted: number;
          decision: string | null;
          receipts: bigint;
        }[]
      >`SELECT opening,counted,decision,receipts FROM cash_close WHERE branch_id=${branch}::uuid AND day=${day}::date`;
      const expectedPaise = row
        ? row.opening + Number(row.receipts) - outgoingPaise
        : null;
      return {
        outgoing,
        outgoingPaise,
        day,
        receiptCount: total.count,
        cashPaise,
        close: row
          ? {
              openingPaise: row.opening,
              countedPaise: row.counted,
              expectedPaise,
              variancePaise: row.counted - expectedPaise!,
              decision: row.decision,
            }
          : null,
      };
    });
  }
  receipt(
    actor: string,
    branch: string,
    student: string,
    id: string,
    receipt: string,
  ) {
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
      const [row] = await tx.$queryRaw<
        {
          hall: string;
          branch: string;
          plan: string;
          invoice: string;
          number: string;
          amount: number;
          due: number;
          recorded: string;
          first: string;
          end: string;
        }[]
      >`
        SELECT o.name AS hall,b.name AS branch,m.plan_name AS plan,m.invoice_number AS invoice,c.id AS number,c.amount,
        c.balance_before-c.amount AS due,to_char(c.recorded_at AT TIME ZONE m.zone,'YYYY-MM-DD HH24:MI:SS') AS recorded,
        to_char(m.first_day,'YYYY-MM-DD') AS first,to_char(m.end_exclusive-1,'YYYY-MM-DD') AS end
        FROM hall_cash c JOIN fixed_membership m ON m.id=c.membership_id
        JOIN branch b ON b.id=m.branch_id JOIN organization o ON o.id=m.organization_id
        WHERE c.id=${receipt}::uuid AND m.id=${id}::uuid AND m.branch_id=${branch}::uuid AND m.student_id=${student}::uuid`;
      if (!row) throw new NotFoundException();
      const money = (value: number) =>
        "INR " +
        Math.floor(value / 100) +
        "." +
        String(value % 100).padStart(2, "0");
      const clean = (value: string) =>
        value.replace(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/gu, " ");
      return [
        "LEFYI   /   DEMO CASH RECEIPT",
        clean(row.hall) + "  /  " + clean(row.branch),
        "",
        "Receipt R-" + row.number,
        "Invoice " + row.invoice,
        "Recorded " + row.recorded + " IST",
        "",
        clean(row.plan),
        "Session dates " + row.first + " to " + row.end,
        "Cash received " + money(row.amount),
        "Balance at issue " + money(row.due),
        "",
        "Sandbox only. No tax applied. This is not a tax invoice.",
        "",
      ].join("\n");
    });
  }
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
        await tx.$executeRaw`SELECT pg_advisory_xact_lock_shared(hashtextextended(${branch}::uuid::text,18))`;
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
