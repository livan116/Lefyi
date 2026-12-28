import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  NotFoundException,
  ServiceUnavailableException,
} from "@nestjs/common";
import { PrismaClient } from "@prisma/client";
import { type Receipt, clean, money } from "./receipt-pdf";

type Payment = {
  key: string;
  trace: string;
  body: unknown;
  transfer?: boolean;
  refund?: string;
};
function parseTransfer(body: unknown, role: string) {
  if (!body || typeof body !== "object") throw new BadRequestException();
  const fields = Object.keys(body).sort().join(",");
  const { amountPaise, reference, transferId, decision } = body as Record<
    string,
    unknown
  >;
  if (
    fields === "amountPaise,reference" &&
    typeof reference === "string" &&
    /^[0-9]{12}$/.test(reference) &&
    typeof amountPaise === "number" &&
    Number.isSafeInteger(amountPaise) &&
    amountPaise > 0 &&
    amountPaise <= 99999999
  ) {
    if (!["manager", "staff"].includes(role)) throw new ForbiddenException();
    return { amountPaise, reference, transferId: null, decision: null };
  }
  if (
    fields === "decision,transferId" &&
    (decision === "matched" || decision === "rejected") &&
    typeof transferId === "string" &&
    /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i.test(
      transferId,
    )
  ) {
    if (role !== "owner") throw new ForbiddenException();
    return { amountPaise: null, reference: null, transferId, decision };
  }
  throw new BadRequestException();
}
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
function validDay(day: unknown): day is string {
  return (
    typeof day === "string" &&
    /^\d{4}-\d\d-\d\d$/.test(day) &&
    Number.isFinite(Date.parse(day)) &&
    new Date(day).toISOString().slice(0, 10) === day &&
    !day.startsWith("0000")
  );
}
export class Collections {
  constructor(private db: PrismaClient) {}
  report(actor: string, branch: string, query: Record<string, unknown>) {
    const { from, to } = query;
    if (
      Object.keys(query).length !== 2 ||
      !validDay(from) ||
      !validDay(to) ||
      from > to ||
      Date.parse(to) - Date.parse(from) > 91 * 86400000
    )
      throw new BadRequestException();
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
      const [{ data }] = await tx.$queryRaw<
        { data: object | null }[]
      >`SELECT collection_report(${branch}::uuid,${from}::date,${to}::date) || operating_costs(${branch}::uuid,${from}::date,${to}::date) AS data`;
      if (!data) throw new NotFoundException();
      return data;
    });
  }
  register(
    actor: string,
    branch: string,
    day: string,
    edit?: { body: unknown; request: string },
  ) {
    if (!validDay(day)) throw new BadRequestException();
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
      const [total] = await tx.$queryRaw<
        { amount: bigint; refunded: bigint; count: number }[]
      >`
       SELECT coalesce(sum(c.amount) FILTER(WHERE c.amount>0),0) AS amount,coalesce(-sum(c.amount) FILTER(WHERE c.amount<0),0) AS refunded,
       (count(*) FILTER(WHERE c.amount>0))::int AS count FROM hall_cash c JOIN fixed_membership m ON m.id=c.membership_id
       WHERE m.branch_id=${branch}::uuid AND c.transfer_id IS NULL AND c.online_id IS NULL AND c.return_method IS NULL AND c.recorded_at>=${day}::date::timestamp AT TIME ZONE ${access.zone}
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
          ![
            "supplies",
            "utilities",
            "maintenance",
            "withdrawal",
            "rent",
            "internet",
            "salaries",
            "other",
          ].includes(category) ||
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
            await tx.$executeRaw`INSERT INTO cash_close(organization_id,branch_id,day,opening,counted,receipts,submitted_by,submission,outgoing,refunds)
            VALUES(${access.org}::uuid,${branch}::uuid,${day}::date,${openingPaise},${countedPaise},${total.amount},${actor},${edit.request}::uuid,${outgoingPaise},${total.refunded}) ON CONFLICT DO NOTHING`;
          if (!n) throw new ConflictException();
        } else if (
          fields === "decision" &&
          ["accepted", "investigate"].includes(decision)
        ) {
          if (access.role !== "owner") throw new ForbiddenException();
          const n =
            await tx.$executeRaw`UPDATE cash_close SET decision=${decision},reviewed_at=clock_timestamp(),reviewed_by=${actor},review=${edit.request}::uuid WHERE branch_id=${branch}::uuid AND day=${day}::date AND decision IS NULL AND receipts=${total.amount} AND refunds=${total.refunded} AND outgoing=${outgoingPaise}`;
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
        ? row.opening +
          Number(row.receipts) -
          outgoingPaise -
          Number(total.refunded)
        : null;
      return {
        outgoing,
        outgoingPaise,
        day,
        receiptCount: total.count,
        cashPaise,
        refundedPaise: Number(total.refunded),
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
    pdf = false,
  ) {
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${actor},true)`;
      const [document] = await tx.$queryRaw<
        { snapshot: Receipt; bytes: Uint8Array | null; failed: boolean }[]
      >`
        SELECT d.snapshot,CASE WHEN ${pdf} THEN d.pdf END AS bytes,
          d.attempts>=5 AND d.next_attempt<=now() AS failed
        FROM receipt_document d JOIN hall_cash c ON c.id=d.receipt_id
        JOIN fixed_membership m ON m.id=c.membership_id
        WHERE c.id=${receipt}::uuid AND m.id=${id}::uuid AND m.branch_id=${branch}::uuid AND m.student_id=${student}::uuid`;
      if (!document) throw new NotFoundException();
      if (pdf) {
        if (document.bytes) return Buffer.from(document.bytes);
        if (document.failed) throw new ServiceUnavailableException();
        return null;
      }
      const row = document.snapshot;
      return [
        row.online
          ? "LEFYI   /   SIMULATED ONLINE RECEIPT"
          : row.upi
            ? "LEFYI   /   DEMO MANUAL UPI RECEIPT"
            : "LEFYI   /   DEMO CASH RECEIPT",
        clean(row.hall) + "  /  " + clean(row.branch),
        "",
        "Receipt R-" + row.number,
        "Invoice " + row.invoice,
        "Recorded " + row.recorded + " IST",
        "",
        clean(row.plan),
        "Session dates " + row.first + " to " + row.end,
        (row.online
          ? "Simulated online payment "
          : row.upi
            ? "UPI manually matched by owner (no provider verification) "
            : "Cash received ") + money(row.amount),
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
      let refundId: string | null = null;
      if (payment?.refund) {
        if (bill.role !== "owner") throw new ForbiddenException();
        const body = payment.body;
        if (!body || typeof body !== "object") throw new BadRequestException();
        const { method = "cash", reference } = body as Record<string, unknown>;
        const fields = Object.keys(body).sort().join(",");
        const valid =
          method === "cash"
            ? fields === "amountPaise,expectedPaise,reason"
            : method === "manual_upi"
              ? fields ===
                  "amountPaise,expectedPaise,method,reason,reference" &&
                typeof reference === "string" &&
                /^[0-9]{12}$/.test(reference)
              : method === "sandbox" &&
                fields === "amountPaise,expectedPaise,method,reason";
        if (!valid) throw new BadRequestException();
        const { amountPaise, expectedPaise, reason } = body as Record<
          string,
          unknown
        >;
        parse({ amountPaise, expectedPaise });
        if (
          typeof reason !== "string" ||
          !["duplicate", "wrong_amount", "wrong_invoice"].includes(reason)
        )
          throw new BadRequestException();
        const [result] = await tx.$queryRaw<
          { id: string | null }[]
        >`SELECT refund_receipt(${branch}::uuid,${student}::uuid,${id}::uuid,${payment.refund}::uuid,${payment.key}::uuid,${payment.trace}::uuid,${amountPaise}::int,${expectedPaise}::int,${reason}::text,${method}::text,${reference ?? null}::text) AS id`;
        if (!result.id) throw new ConflictException();
        refundId = result.id;
      } else if (payment?.transfer) {
        const { amountPaise, reference, transferId, decision } = parseTransfer(
          payment.body,
          bill.role,
        );
        const [result] = await tx.$queryRaw<
          { ok: boolean }[]
        >`SELECT manual_upi(${branch}::uuid,${student}::uuid,${id}::uuid,${payment.key}::uuid,${payment.trace}::uuid,${amountPaise}::int,${reference}::text,${transferId}::uuid,${decision}::text) AS ok`;
        if (!result.ok) throw new ConflictException();
      } else if (payment) {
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
      // A concurrent match must appear with its receipt in the same snapshot.
      const [{ receipts, transfers, refunds, checkout }] = await tx.$queryRaw<
        {
          checkout: {
            id: string;
            amountPaise: number;
            state: string;
            canSimulate: boolean;
          } | null;
          refunds: {
            method: "cash" | "manual_upi" | "sandbox";
            id: string;
            receiptId: string;
            amountPaise: number;
            balancePaise: number;
            reason: string;
            recordedAt: string;
          }[];
          receipts: {
            id: string;
            amountPaise: number;
            balancePaise: number;
            recordedAt: string;
            method: "cash" | "manual_upi" | "sandbox";
          }[];
          transfers: {
            id: string;
            amountPaise: number;
            reference: string;
            reportedAt: string;
            status: string;
          }[];
        }[]
      >`
        SELECT (SELECT jsonb_build_object('id',id,'amountPaise',amount,'state',state,'renewal',coalesce(renewal_source=membership_id,false),'canSimulate',actor=${actor} AND outcome IS NULL AND state='pending')
          FROM sandbox_order WHERE membership_id=${id}::uuid ORDER BY created_at DESC,id LIMIT 1) AS checkout,
        coalesce((SELECT jsonb_agg(jsonb_build_object(
          'id',id,'amountPaise',amount,'balancePaise',balance_before-amount,'recordedAt',recorded_at,
          'method',CASE WHEN online_id IS NOT NULL THEN 'sandbox' WHEN transfer_id IS NULL THEN 'cash' ELSE 'manual_upi' END) ORDER BY recorded_at DESC,id)
          FROM hall_cash WHERE membership_id=${id}::uuid AND amount>0),'[]'::jsonb) AS receipts,
        coalesce((SELECT jsonb_agg(jsonb_build_object(
          'id',id,'receiptId',reverses,'method',coalesce(return_method,'cash'),'amountPaise',-amount,'balancePaise',balance_before-amount,'reason',refund_reason,'recordedAt',recorded_at)
          ORDER BY recorded_at DESC,id) FROM hall_cash WHERE membership_id=${id}::uuid AND amount<0),'[]'::jsonb) AS refunds,
        coalesce((SELECT jsonb_agg(jsonb_build_object(
          'id',id,'amountPaise',amount,'reference',reference,'reportedAt',reported_at,
          'status',coalesce(decision,'pending')) ORDER BY reported_at DESC,id)
          FROM hall_transfer WHERE membership_id=${id}::uuid),'[]'::jsonb) AS transfers`;
      const refundedPaise = refunds.reduce((sum, r) => sum + r.amountPaise, 0);
      const paidPaise =
        receipts.reduce((sum, r) => sum + r.amountPaise, 0) - refundedPaise;
      const duePaise = bill.totalPaise - paidPaise;
      return {
        invoiceNumber: bill.invoiceNumber,
        totalPaise: bill.totalPaise,
        paidPaise,
        duePaise,
        status: duePaise === 0 ? "paid" : paidPaise ? "partial" : "unpaid",
        receiptId,
        checkout,
        refunds,
        refundedPaise,
        refundId,
        transfers,
        receipts,
      };
    });
  }
}
