import "reflect-metadata";
import {
  Controller,
  Body,
  BadRequestException,
  Query,
  Res,
  Delete,
  Get,
  Put,
  Post,
  Req,
  HttpCode,
  Param,
  Module,
  Headers,
  ParseUUIDPipe,
  UnauthorizedException,
  HttpException,
  StreamableFile,
  Inject,
} from "@nestjs/common";
import { APP_GUARD, NestFactory } from "@nestjs/core";
import { ThrottlerModule, ThrottlerGuard } from "@nestjs/throttler";
import helmet from "helmet";
import { randomUUID } from "node:crypto";
import type { Request, Response, NextFunction } from "express";
import { Workspaces } from "./workspaces";
import { Capacity } from "./capacity";
import { Students } from "./students";
import { Memberships } from "./memberships";
import { Collections } from "./collections";
import { SandboxPayments } from "./sandbox-payments";
import { Attendance } from "./attendance";
import { parseHours } from "./hours";
import { registerHall, setupBranch } from "./branch-setup";
import { Staff } from "./staff";
import { Closures } from "./closures";
import { Tickets } from "./tickets";
import { Lockers } from "./lockers";
import { Admissions } from "./admissions";
import type { NestExpressApplication } from "@nestjs/platform-express";
import { DemoIdentity, type Identity } from "./identity";

function bearer(header?: string) {
  const token = header?.match(/^Bearer ([^ ]+)$/)?.[1];
  if (!token) throw new UnauthorizedException();
  return token;
}
import { focus } from "./focus";
const uuid = new ParseUUIDPipe({ version: "4" });
@Controller("me")
class DirectoryController {
  constructor(
    @Inject("identity") private auth: Identity,
    private store: Workspaces,
    private capacity: Capacity,
    private closures: Closures,
    private tickets: Tickets,
    private lockers: Lockers,
    private admissions: Admissions,
    private collections: Collections,
  ) {}
  @Get("branches/:id/collections")
  async report(
    @Headers("authorization") header: string,
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Query() query: Record<string, unknown>,
  ) {
    return this.collections.report(
      await this.auth.verify(bearer(header)),
      id,
      query,
    );
  }
  @Get("branches/:id/register/:day")
  async register(
    @Headers("authorization") header: string,
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Param("day") day: string,
  ) {
    return this.collections.register(
      await this.auth.verify(bearer(header)),
      id,
      day,
    );
  }
  @Post("branches/:id/register/:day")
  @HttpCode(200)
  async count(
    @Headers("authorization") header: string,
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Param("day") day: string,
    @Body() body: unknown,
    @Res({ passthrough: true }) res: Response,
  ) {
    return this.collections.register(
      await this.auth.verify(bearer(header)),
      id,
      day,
      { body, request: res.get("X-Request-Id")! },
    );
  }
  @Put("branches/:id/tickets/:ticket/photo")
  @HttpCode(204)
  async attach(
    @Headers("authorization") header: string,
    @Param("id", uuid) id: string,
    @Param("ticket", uuid) ticket: string,
    @Req() req: Request,
  ) {
    const actor = await this.auth.verify(bearer(header));
    const mime = req.headers["content-type"] ?? "";
    if (!["image/jpeg", "image/png"].includes(mime))
      throw new BadRequestException();
    const parts: Buffer[] = [];
    let size = 0;
    for await (const chunk of req) {
      size += chunk.length;
      if (size > 2097152) throw new HttpException("Too large", 413);
      parts.push(chunk);
    }
    await this.tickets.photo(actor, id, ticket, {
      bytes: Buffer.concat(parts),
      mime,
    });
  }
  @Get("branches/:id/tickets/:ticket/photo")
  async photo(
    @Headers("authorization") header: string,
    @Param("id", uuid) id: string,
    @Param("ticket", uuid) ticket: string,
  ) {
    return new StreamableFile(
      await this.tickets.photo(
        await this.auth.verify(bearer(header)),
        id,
        ticket,
      ),
      { type: "image/jpeg", disposition: 'inline; filename="ticket.jpg"' },
    );
  }
  @Get("branches/:id/enquiries")
  async enquiries(
    @Headers("authorization") header: string,
    @Param("id", uuid) id: string,
    @Query() query: Record<string, unknown>,
  ) {
    return this.admissions.list(
      await this.auth.verify(bearer(header)),
      id,
      query,
    );
  }
  @Post("branches/:id/enquiries")
  async manageEnquiry(
    @Headers("authorization") header: string,
    @Param("id", uuid) id: string,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
  ) {
    return this.admissions.change(
      await this.auth.verify(bearer(header)),
      id,
      key,
      body,
    );
  }
  @Get("branches/:id/lockers")
  lockerPage(
    @Headers("authorization") header: string,
    @Param("id", uuid) id: string,
    @Query() query: Record<string, unknown>,
  ) {
    return this.auth
      .verify(bearer(header))
      .then((actor) => this.lockers.list(actor, id, query));
  }
  @Post("branches/:id/lockers")
  async changeLocker(
    @Headers("authorization") header: string,
    @Param("id", uuid) id: string,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
  ) {
    return this.lockers.change(
      await this.auth.verify(bearer(header)),
      id,
      key,
      body,
    );
  }
  @Get("branches/:id/tickets")
  async queue(
    @Headers("authorization") header: string,
    @Param("id", uuid) id: string,
    @Query() query: Record<string, unknown>,
  ) {
    return this.tickets.list(await this.auth.verify(bearer(header)), id, query);
  }
  @Post("branches/:id/tickets")
  async reportIssue(
    @Headers("authorization") header: string,
    @Param("id", uuid) id: string,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
  ) {
    return this.tickets.change(
      await this.auth.verify(bearer(header)),
      id,
      null,
      key,
      body,
    );
  }
  @Post("branches/:id/tickets/:ticket/actions")
  @HttpCode(200)
  async ticketAction(
    @Headers("authorization") header: string,
    @Param("id", uuid) id: string,
    @Param("ticket", uuid) ticket: string,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
  ) {
    return this.tickets.change(
      await this.auth.verify(bearer(header)),
      id,
      ticket,
      key,
      body,
    );
  }
  @Get("branches/:id/closures")
  async days(
    @Headers("authorization") header: string,
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
  ) {
    return this.closures.list(await this.auth.verify(bearer(header)), id);
  }
  @Put("branches/:id/closures/:day")
  async closeDay(
    @Headers("authorization") header: string,
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Param("day") day: string,
    @Res({ passthrough: true }) res: Response,
  ) {
    return this.closures.list(await this.auth.verify(bearer(header)), id, {
      day,
      request: res.get("X-Request-Id")!,
    });
  }
  @Delete("branches/:id/closures/:closure")
  async reopen(
    @Headers("authorization") header: string,
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Param("closure", new ParseUUIDPipe({ version: "4" })) remove: string,
    @Res({ passthrough: true }) res: Response,
  ) {
    return this.closures.list(await this.auth.verify(bearer(header)), id, {
      remove,
      request: res.get("X-Request-Id")!,
    });
  }
  @Get("branches/:id/comparison")
  async comparison(
    @Headers("authorization") header: string,
    @Param("id", uuid) id: string,
  ) {
    return this.store.comparison(await this.auth.verify(bearer(header)), id);
  }
  @Get("branches/:id/focus")
  async study(
    @Headers("authorization") header: string,
    @Param("id", uuid) id: string,
  ) {
    return focus(this.store.db, await this.auth.verify(bearer(header)), id);
  }
  @Post("branches/:id/focus")
  async trackStudy(
    @Headers("authorization") header: string,
    @Param("id", uuid) id: string,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
  ) {
    const nonce = await uuid.transform(key, { type: "custom" });
    if (!nonce) throw new BadRequestException();
    return focus(this.store.db, await this.auth.verify(bearer(header)), id, {
      key: nonce,
      body,
    });
  }
  @Get("branches/:id/dashboard")
  async dashboard(
    @Headers("authorization") header: string,
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
  ) {
    return this.store.dashboard(await this.auth.verify(bearer(header)), id);
  }
  @Post("branches/:id/seats")
  async addSeat(
    @Headers("authorization") header: string,
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Body() body: unknown,
  ) {
    return this.capacity.add(await this.auth.verify(bearer(header)), id, body);
  }
  @Get("branches/:id/seats")
  async availability(
    @Headers("authorization") header: string,
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Query() query: unknown,
  ) {
    return this.capacity.list(
      await this.auth.verify(bearer(header)),
      id,
      query,
    );
  }
  @Post("branches/:id/seats/:seat/layout")
  async placeSeat(
    @Headers("authorization") header: string,
    @Param("id", uuid) id: string,
    @Param("seat", uuid) seat: string,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
  ) {
    const nonce = await uuid.transform(key, { type: "custom" });
    if (!nonce) throw new BadRequestException();
    return this.capacity.place(
      await this.auth.verify(bearer(header)),
      id,
      seat,
      nonce,
      body,
    );
  }
  @Post("branches/:id/seats/:seat/maintenance")
  async blockSeat(
    @Headers("authorization") header: string,
    @Param("id", uuid) id: string,
    @Param("seat", uuid) seat: string,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
  ) {
    const requestKey = await uuid.transform(key, { type: "custom" });
    if (!requestKey) throw new BadRequestException();
    return this.capacity.block(
      await this.auth.verify(bearer(header)),
      id,
      seat,
      requestKey,
      body,
    );
  }
  @Delete("branches/:id/seats/:seat/intervals/:target")
  @HttpCode(204)
  async releaseSeat(
    @Headers("authorization") header: string,
    @Param("id", uuid) id: string,
    @Param("seat", uuid) seat: string,
    @Param("target", uuid) target: string,
  ) {
    await this.capacity.release(
      await this.auth.verify(bearer(header)),
      id,
      seat,
      target,
    );
  }
  @Post("branches/:id/seats/:seat/holds")
  async hold(
    @Headers("authorization") header: string,
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Param("seat", new ParseUUIDPipe({ version: "4" })) seat: string,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
  ) {
    const requestKey = await new ParseUUIDPipe({ version: "4" }).transform(
      key,
      { type: "custom" },
    );
    if (!requestKey) throw new BadRequestException();
    return this.capacity.hold(
      await this.auth.verify(bearer(header)),
      id,
      seat,
      requestKey,
      body,
    );
  }
  @Get("branches")
  async list(@Headers("authorization") header: string) {
    return this.store.directory(await this.auth.verify(bearer(header)));
  }
  @Put("branches/:id/hours")
  async updateHours(
    @Headers("authorization") header: string,
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
    @Body() body: unknown,
    @Res({ passthrough: true }) response: Response,
  ) {
    return this.store.updateHours(
      await this.auth.verify(bearer(header)),
      id,
      parseHours(body),
      response.get("X-Request-Id")!,
    );
  }
  @Put("branches/:id")
  async select(
    @Headers("authorization") header: string,
    @Param("id", new ParseUUIDPipe({ version: "4" })) id: string,
  ) {
    return this.store.directory(await this.auth.verify(bearer(header)), id);
  }
}
@Controller("me/branches/:branch/students")
class StudentController {
  constructor(
    @Inject("identity") private auth: Identity,
    private students: Students,
    private memberships: Memberships,
    private collections: Collections,
    private attendance: Attendance,
  ) {}
  @Get("fee-reminders")
  async inbox(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
  ) {
    return this.memberships.inbox(
      await this.auth.verify(bearer(header)),
      branch,
    );
  }
  @Put("fee-reminders/preferences")
  async reminderPreference(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Body() body: unknown,
  ) {
    if (
      !body ||
      typeof body !== "object" ||
      Object.keys(body).join() !== "enabled" ||
      typeof (body as { enabled?: unknown }).enabled !== "boolean"
    )
      throw new BadRequestException();
    return this.memberships.inbox(
      await this.auth.verify(bearer(header)),
      branch,
      { enabled: (body as { enabled: boolean }).enabled },
    );
  }
  @Put("fee-reminders/:id/read")
  async readReminder(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("id", uuid) id: string,
  ) {
    return this.memberships.inbox(
      await this.auth.verify(bearer(header)),
      branch,
      { id },
    );
  }
  @Post("fee-reminders/:membership")
  @HttpCode(200)
  async remind(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("membership", uuid) term: string,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
  ) {
    const nonce = await uuid.transform(key, { type: "custom" });
    if (
      !nonce ||
      !body ||
      typeof body !== "object" ||
      Object.keys(body).join() !== "expectedPaise"
    )
      throw new BadRequestException();
    const expected = (body as { expectedPaise: unknown }).expectedPaise;
    if (
      typeof expected !== "number" ||
      !Number.isSafeInteger(expected) ||
      expected < 1 ||
      expected > 99999999
    )
      throw new BadRequestException();
    return this.memberships.remind(
      await this.auth.verify(bearer(header)),
      branch,
      term,
      nonce,
      expected,
    );
  }
  @Get("day-passes")
  async dayPasses(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Query() query: Record<string, unknown>,
  ) {
    return this.memberships.dayPasses(
      await this.auth.verify(bearer(header)),
      branch,
      query,
    );
  }
  @Post("day-passes")
  async changeDayPass(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
  ) {
    const nonce = await uuid.transform(key, { type: "custom" });
    if (!nonce) throw new BadRequestException();
    return this.memberships.dayPassAction(
      await this.auth.verify(bearer(header)),
      branch,
      nonce,
      body,
    );
  }
  @Get("changes")
  async pendingChanges(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Query() query: Record<string, unknown>,
  ) {
    return this.memberships.pendingChanges(
      await this.auth.verify(bearer(header)),
      branch,
      query,
    );
  }
  @Get("expiring")
  async expiring(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Query() query: Record<string, unknown>,
  ) {
    return this.memberships.expiring(
      await this.auth.verify(bearer(header)),
      branch,
      query,
    );
  }
  @Get("dues")
  async dues(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Query() query: Record<string, unknown>,
  ) {
    return this.memberships.dues(
      await this.auth.verify(bearer(header)),
      branch,
      query,
    );
  }
  @Post(":student/attendance/:visit/correction")
  @HttpCode(200)
  async correction(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("student", uuid) student: string,
    @Param("visit", uuid) visit: string,
    @Body() body: unknown,
    @Res({ passthrough: true }) res: Response,
  ) {
    return this.attendance.correction(
      await this.auth.verify(bearer(header)),
      branch,
      student,
      visit,
      res.get("X-Request-Id")!,
      body,
    );
  }
  @Get(":student/attendance")
  async visits(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("student", uuid) student: string,
  ) {
    return this.attendance.visit(
      await this.auth.verify(bearer(header)),
      branch,
      student,
    );
  }
  @Post(":student/attendance/proof")
  async proof(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("student", uuid) student: string,
  ) {
    return this.attendance.issue(
      await this.auth.verify(bearer(header)),
      branch,
      student,
    );
  }
  @Post(":student/attendance/scan")
  @HttpCode(200)
  async scan(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("student", uuid) student: string,
    @Headers("idempotency-key") key: string,
    @Res({ passthrough: true }) res: Response,
    @Body() body: unknown,
  ) {
    const requestKey = await uuid.transform(key, { type: "custom" });
    const code = (body as { code?: unknown } | null)?.code;
    if (
      !requestKey ||
      typeof code !== "string" ||
      !/^[A-Za-z0-9_-]{43}$/.test(code)
    )
      throw new BadRequestException();
    return this.attendance.visit(
      await this.auth.verify(bearer(header)),
      branch,
      student,
      { key: requestKey, requestId: res.get("X-Request-Id")!, code },
    );
  }
  @Post(":student/attendance/check-in")
  @HttpCode(200)
  async enter(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("student", uuid) student: string,
    @Headers("idempotency-key") key: string,
    @Res({ passthrough: true }) res: Response,
  ) {
    const requestKey = await uuid.transform(key, { type: "custom" });
    if (!requestKey) throw new BadRequestException();
    return this.attendance.visit(
      await this.auth.verify(bearer(header)),
      branch,
      student,
      { key: requestKey, requestId: res.get("X-Request-Id")! },
    );
  }
  @Post(":student/attendance/:visit/check-out")
  @HttpCode(200)
  async leave(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("student", uuid) student: string,
    @Param("visit", uuid) visit: string,
    @Headers("idempotency-key") key: string,
    @Res({ passthrough: true }) res: Response,
  ) {
    const requestKey = await uuid.transform(key, { type: "custom" });
    if (!requestKey) throw new BadRequestException();
    return this.attendance.visit(
      await this.auth.verify(bearer(header)),
      branch,
      student,
      { key: requestKey, requestId: res.get("X-Request-Id")!, visit },
    );
  }
  @Get("floating/:member/:day")
  async floating(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("member", uuid) member: string,
    @Param("day") day: string,
  ) {
    return this.memberships.floating(
      await this.auth.verify(bearer(header)),
      branch,
      member,
      day,
    );
  }
  @Post("floating/:member/:day/:seat")
  async bookFloating(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("member", uuid) member: string,
    @Param("day") day: string,
    @Param("seat", uuid) seat: string,
    @Headers("idempotency-key") key: string,
  ) {
    const nonce = await uuid.transform(key, { type: "custom" });
    if (!nonce) throw new BadRequestException();
    return this.memberships.floating(
      await this.auth.verify(bearer(header)),
      branch,
      member,
      day,
      seat,
      nonce,
    );
  }
  @Get("plans")
  async plans(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
  ) {
    return this.memberships.plans(
      await this.auth.verify(bearer(header)),
      branch,
    );
  }
  @Post("plans")
  async plan(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Body() body: unknown,
    @Headers("idempotency-key") key: string,
    @Res({ passthrough: true }) res: Response,
  ) {
    const nonce = await uuid.transform(key, { type: "custom" });
    if (!nonce) throw new BadRequestException();
    return this.memberships.createPlan(
      await this.auth.verify(bearer(header)),
      branch,
      nonce,
      res.get("X-Request-Id")!,
      body,
    );
  }
  @Get("weekly-seats")
  async weeklySeats(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Query("start") start: string,
    @Query("planId") planId?: string,
  ) {
    return this.memberships.weeklySeats(
      await this.auth.verify(bearer(header)),
      branch,
      start,
      planId,
    );
  }
  @Get(":student/memberships/:membership/invoice/receipts/:receipt")
  async receipt(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("student", uuid) student: string,
    @Param("membership", uuid) membership: string,
    @Param("receipt", uuid) receipt: string,
    @Query("format") format: unknown,
    @Res({ passthrough: true }) res: Response,
  ) {
    if (format !== undefined && format !== "pdf" && format !== "text")
      throw new BadRequestException();
    const content = await this.collections.receipt(
      await this.auth.verify(bearer(header)),
      branch,
      student,
      membership,
      receipt,
      format === "pdf",
    );
    if (content === null) {
      res.status(202).set("Retry-After", "1");
      return { status: "pending" };
    }
    if (Buffer.isBuffer(content)) {
      res.type("application/pdf").attachment("lefyi-" + receipt + ".pdf");
      return new StreamableFile(content, { type: "application/pdf" });
    }
    res.type("text/plain").attachment("lefyi-" + receipt + ".txt");
    return content;
  }
  @Get(":student/memberships/:membership/invoice")
  async invoice(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("student", uuid) student: string,
    @Param("membership", uuid) membership: string,
  ) {
    return this.collections.invoice(
      await this.auth.verify(bearer(header)),
      branch,
      student,
      membership,
    );
  }
  @Post(":student/memberships/:membership/invoice/receipts/:receipt/refunds")
  @HttpCode(200)
  async refund(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("student", uuid) student: string,
    @Param("membership", uuid) membership: string,
    @Param("receipt", uuid) receipt: string,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
    @Res({ passthrough: true }) res: Response,
  ) {
    const nonce = await uuid.transform(key, { type: "custom" });
    if (!nonce) throw new BadRequestException();
    if (
      !(this.auth instanceof DemoIdentity) &&
      (body as { method?: string } | null)?.method === "sandbox"
    )
      throw new BadRequestException();
    return this.collections.invoice(
      await this.auth.verify(bearer(header)),
      branch,
      student,
      membership,
      { key: nonce, trace: res.get("X-Request-Id")!, body, refund: receipt },
    );
  }
  @Post(":student/memberships/:membership/invoice/transfers")
  @HttpCode(200)
  async transfer(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("student", uuid) student: string,
    @Param("membership", uuid) membership: string,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
    @Res({ passthrough: true }) res: Response,
  ) {
    const nonce = await uuid.transform(key, { type: "custom" });
    if (!nonce) throw new BadRequestException();
    return this.collections.invoice(
      await this.auth.verify(bearer(header)),
      branch,
      student,
      membership,
      { key: nonce, trace: res.get("X-Request-Id")!, body, transfer: true },
    );
  }
  @Post(":student/memberships/:membership/invoice/cash")
  @HttpCode(200)
  async cash(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("student", uuid) student: string,
    @Param("membership", uuid) membership: string,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
    @Res({ passthrough: true }) res: Response,
  ) {
    const nonce = await uuid.transform(key, { type: "custom" });
    if (!nonce) throw new BadRequestException();
    return this.collections.invoice(
      await this.auth.verify(bearer(header)),
      branch,
      student,
      membership,
      { key: nonce, trace: res.get("X-Request-Id")!, body },
    );
  }
  @Get(":student/memberships")
  async history(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("student", uuid) student: string,
  ) {
    return this.memberships.history(
      await this.auth.verify(bearer(header)),
      branch,
      student,
    );
  }
  @Get(":student/memberships/:membership/changes")
  async termChanges(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("student", uuid) student: string,
    @Param("membership", uuid) term: string,
  ) {
    return this.memberships.changes(
      await this.auth.verify(bearer(header)),
      branch,
      student,
      term,
    );
  }
  @Post(":student/memberships/:membership/changes")
  async termChange(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("student", uuid) student: string,
    @Param("membership", uuid) term: string,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
  ) {
    const nonce = await uuid.transform(key, { type: "custom" });
    if (!nonce) throw new BadRequestException();
    return this.memberships.changes(
      await this.auth.verify(bearer(header)),
      branch,
      student,
      term,
      { key: nonce, body },
    );
  }
  @Put(":student/memberships/:membership/renewal-request")
  async requestRenewal(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("student", uuid) student: string,
    @Param("membership", uuid) membership: string,
    @Body() body: unknown,
  ) {
    return this.memberships.requestRenewal(
      await this.auth.verify(bearer(header)),
      branch,
      student,
      membership,
      body,
    );
  }
  @Post(":student/memberships/:membership/renewals")
  async renew(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("student", uuid) student: string,
    @Param("membership", uuid) membership: string,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
    @Res({ passthrough: true }) res: Response,
  ) {
    const nonce = await uuid.transform(key, { type: "custom" });
    if (!nonce) throw new BadRequestException();
    return this.memberships.admit(
      await this.auth.verify(bearer(header)),
      branch,
      student,
      nonce,
      res.get("X-Request-Id")!,
      body,
      membership.toLowerCase(),
    );
  }
  @Post(":student/memberships")
  async admit(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("student", uuid) student: string,
    @Headers("idempotency-key") key: string,
    @Res({ passthrough: true }) res: Response,
    @Body() body: unknown,
  ) {
    const requestKey = await uuid.transform(key, { type: "custom" });
    if (!requestKey) throw new BadRequestException();
    return this.memberships.admit(
      await this.auth.verify(bearer(header)),
      branch,
      student,
      requestKey,
      res.get("X-Request-Id")!,
      body,
    );
  }
  @Get("mine")
  async mine(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Res({ passthrough: true }) res: Response,
  ) {
    return this.students.mine(
      await this.auth.verify(bearer(header)),
      branch,
      res.get("X-Request-Id")!,
    );
  }
  @Post("import")
  @HttpCode(200)
  async importStudents(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Res({ passthrough: true }) res: Response,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
  ) {
    const nonce = await uuid.transform(key, { type: "custom" });
    if (!nonce) throw new BadRequestException();
    return this.students.importRows(
      await this.auth.verify(bearer(header)),
      branch,
      res.get("X-Request-Id")!,
      nonce,
      body,
    );
  }
  @Post("search")
  @HttpCode(200)
  async search(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Res({ passthrough: true }) res: Response,
    @Body() body: unknown,
  ) {
    return this.students.search(
      await this.auth.verify(bearer(header)),
      branch,
      res.get("X-Request-Id")!,
      body,
    );
  }
  @Post()
  async create(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Res({ passthrough: true }) res: Response,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
  ) {
    const requestKey = await uuid.transform(key, { type: "custom" });
    if (!requestKey) throw new BadRequestException();
    return this.students.create(
      await this.auth.verify(bearer(header)),
      branch,
      res.get("X-Request-Id")!,
      requestKey,
      body,
    );
  }
  @Put(":student")
  async edit(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Res({ passthrough: true }) res: Response,
    @Param("student", uuid) student: string,
    @Body() body: unknown,
  ) {
    return this.students.edit(
      await this.auth.verify(bearer(header)),
      branch,
      res.get("X-Request-Id")!,
      student,
      body,
    );
  }
}
@Controller("me/organizations")
class SetupController {
  constructor(
    @Inject("identity") private auth: Identity,
    private store: Workspaces,
  ) {}
  @Post()
  async firstHall(
    @Headers("authorization") header: string,
    @Res({ passthrough: true }) res: Response,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
  ) {
    const actor = await this.auth.verify(bearer(header));
    const nonce = await uuid.transform(key, { type: "custom" });
    if (!nonce) throw new BadRequestException();
    return registerHall(
      this.store.db,
      actor,
      nonce,
      res.get("X-Request-Id")!,
      body,
    );
  }
  @Post(":org/branches")
  async create(
    @Headers("authorization") header: string,
    @Param("org", uuid) org: string,
    @Res({ passthrough: true }) res: Response,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
  ) {
    const principal = await this.auth.verify(bearer(header));
    const nonce = await uuid.transform(key, { type: "custom" });
    if (!nonce) throw new BadRequestException();
    return setupBranch(
      this.store.db,
      principal,
      org,
      nonce,
      res.get("X-Request-Id")!,
      body,
    );
  }
}
@Controller("me")
class StaffController {
  constructor(
    @Inject("identity") private auth: Identity,
    private staff: Staff,
  ) {}
  @Get("invitations")
  async inbox(@Headers("authorization") header: string) {
    return this.staff.list(await this.auth.verify(bearer(header)));
  }
  @Get("branches/:branch/invitations")
  async team(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
  ) {
    return this.staff.list(await this.auth.verify(bearer(header)), branch);
  }
  @Post("branches/:branch/invitations")
  async invite(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Headers("idempotency-key") key: string,
    @Res({ passthrough: true }) res: Response,
    @Body() body: unknown,
  ) {
    const caller = await this.auth.verify(bearer(header));
    const nonce = await uuid.transform(key, { type: "custom" });
    if (
      !nonce ||
      !body ||
      typeof body !== "object" ||
      Object.keys(body).join(",") !== "recipient" ||
      (body as { recipient: string }).recipient !== "recruit"
    )
      throw new BadRequestException();
    return this.staff.change(
      caller,
      branch,
      "invite",
      res.get("X-Request-Id")!,
      nonce,
    );
  }
  @Post("invitations/:id/:action")
  @HttpCode(200)
  async change(
    @Headers("authorization") header: string,
    @Param("id", uuid) id: string,
    @Param("action") action: string,
    @Res({ passthrough: true }) res: Response,
  ) {
    return this.staff.change(
      await this.auth.verify(bearer(header)),
      id,
      action,
      res.get("X-Request-Id")!,
      null,
    );
  }
}
@Controller("sandbox")
class SandboxController {
  constructor(
    @Inject("identity") private auth: DemoIdentity,
    private payments: SandboxPayments,
  ) {}
  @Post("branches/:branch/students/:student/memberships/:membership/checkout")
  @HttpCode(200)
  async checkout(
    @Headers("authorization") header: string,
    @Param("branch", uuid) branch: string,
    @Param("student", uuid) student: string,
    @Param("membership", uuid) membership: string,
    @Headers("idempotency-key") key: string,
    @Body() body: unknown,
    @Res({ passthrough: true }) res: Response,
  ) {
    return this.payments.run(
      await this.auth.verify(bearer(header)),
      branch,
      student,
      membership,
      res.get("X-Request-Id")!,
      body,
      key,
    );
  }
  @Post("webhook")
  @HttpCode(200)
  webhook(
    @Req() req: Request & { rawBody?: Buffer },
    @Headers("x-sandbox-signature") signature: string,
  ) {
    return this.payments.ingest(req.rawBody, signature);
  }
}
@Controller("demo")
class DemoController {
  constructor(@Inject("identity") private auth: DemoIdentity) {}
  @Post(":actor")
  login(@Param("actor") actor: string) {
    return this.auth.issue(actor);
  }
  @Delete()
  logout(@Headers("authorization") header: string) {
    this.auth.revoke(bearer(header));
    return { signedOut: true };
  }
}
export async function createApp(store: Workspaces, identity: Identity) {
  await store.checkRole();
  @Module({
    imports: [ThrottlerModule.forRoot([{ ttl: 60000, limit: 60 }])],
    controllers: [
      DirectoryController,
      StudentController,
      ...(identity instanceof DemoIdentity
        ? [DemoController, SetupController, StaffController, SandboxController]
        : []),
    ],
    providers: [
      { provide: "identity", useValue: identity },
      { provide: Workspaces, useValue: store },
      { provide: Closures, useValue: new Closures(store.db) },
      { provide: Tickets, useValue: new Tickets(store.db) },
      { provide: Lockers, useValue: new Lockers(store.db) },
      { provide: Admissions, useValue: new Admissions(store.db) },
      { provide: Staff, useValue: new Staff(store.db) },
      { provide: Capacity, useValue: new Capacity(store.db) },
      { provide: Students, useValue: new Students(store.db) },
      { provide: Memberships, useValue: new Memberships(store.db) },
      { provide: Collections, useValue: new Collections(store.db) },
      ...(identity instanceof DemoIdentity
        ? [
            {
              provide: SandboxPayments,
              useValue: new SandboxPayments(store.db),
            },
          ]
        : []),
      { provide: Attendance, useValue: new Attendance(store.db) },
      { provide: APP_GUARD, useClass: ThrottlerGuard },
    ],
  })
  class ApiModule {}
  const app = await NestFactory.create<NestExpressApplication>(ApiModule, {
    logger: false,
    abortOnError: false,
    bodyParser: false,
    rawBody: true,
  });
  app.setGlobalPrefix("api/v1");
  app.use(helmet());
  app.use((_req: Request, res: Response, next: NextFunction) => {
    res.set("Cache-Control", "no-store").set("X-Request-Id", randomUUID());
    next();
  });
  app.useBodyParser("json", {
    limit: "64kb",
    type: (req) =>
      req.method === "POST" &&
      /^\/api\/v1\/me\/branches\/[a-f0-9-]+\/students\/import$/i.test(
        (req as Request).path,
      ) &&
      !!(req as Request).is("application/json"),
  });
  app.useBodyParser("json", { limit: "4kb" });
  app.useGlobalFilters({
    catch(error, host) {
      const res = host.switchToHttp().getResponse<Response>();
      const status = error instanceof HttpException ? error.getStatus() : 503;
      const codes: Record<number, string> = {
        400: "invalid_request",
        401: "sign_in_required",
        403: "access_denied",
        404: "not_found",
        409: "conflict",
        422: "invalid_window",
        429: "rate_limited",
      };
      res.status(status).json({
        code: codes[status] ?? "unavailable",
        requestId: res.get("X-Request-Id"),
      });
    },
  });
  await app.init();
  return app;
}
