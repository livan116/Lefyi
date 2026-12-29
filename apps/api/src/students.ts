import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  NotFoundException,
} from "@nestjs/common";
import { Prisma, PrismaClient } from "@prisma/client";
import { createHash } from "node:crypto";

type Student = {
  id: string;
  code: string;
  name: string;
  phone: string | null;
  version: number;
  archived: boolean;
};
const codePattern = /^[A-Z0-9][A-Z0-9-]{0,19}$/;
function fields(body: unknown, keys: string[]) {
  if (
    !body ||
    typeof body !== "object" ||
    Array.isArray(body) ||
    Object.keys(body).some((k) => !keys.includes(k))
  )
    throw new BadRequestException();
  return body as Record<string, unknown>;
}
function contact(raw: Record<string, unknown>) {
  const name =
    typeof raw.name === "string" ? raw.name.normalize("NFC").trim() : "";
  if (!name || name.length > 100 || /[\p{Cc}\p{Cs}]/u.test(name))
    throw new BadRequestException();
  const phone = raw.phone ?? null;
  if (
    phone !== null &&
    (typeof phone !== "string" || !/^\+91[6-9]\d{9}$/.test(phone))
  )
    throw new BadRequestException();
  return { name, phone };
}

export class Students {
  constructor(private db: PrismaClient) {}
  private run<T>(
    actor: string,
    branch: string,
    request: string,
    self: boolean,
    fn: (tx: Prisma.TransactionClient, org: string, role: string) => Promise<T>,
  ) {
    return this.db.$transaction(async (tx) => {
      await tx.$queryRaw`SELECT set_config('app.principal',${actor},true),set_config('app.request_id',${request},true)`;
      const [grant] = await tx.$queryRaw<
        { org: string; role: string }[]
      >`SELECT organization_id AS org,role FROM branch_access
 WHERE principal=${actor} AND branch_id=${branch}::uuid AND revoked_at IS NULL`;
      if (!grant) throw new NotFoundException();
      if (
        self
          ? grant.role !== "student"
          : !["owner", "manager", "staff"].includes(grant.role)
      )
        throw new ForbiddenException();
      return fn(tx, grant.org, grant.role);
    });
  }

  mine(actor: string, branch: string, request: string) {
    return this.run(actor, branch, request, true, async (tx, org) => {
      const [profile] = await tx.$queryRaw<
        Student[]
      >`SELECT id,code,name,phone,archived,version FROM student_profile
 WHERE organization_id=${org}::uuid AND branch_id=${branch}::uuid AND linked_principal=${actor}`;
      return { profile: profile ?? null };
    });
  }

  search(actor: string, branch: string, request: string, body: unknown) {
    const {
      query = "",
      archived = false,
      after = null,
    } = fields(body, ["query", "archived", "after"]);
    if (
      typeof query !== "string" ||
      query.length > 100 ||
      typeof archived !== "boolean" ||
      (after !== null &&
        (typeof after !== "string" || !codePattern.test(after)))
    )
      throw new BadRequestException();
    const term = query.trim().normalize("NFC");
    return this.run(actor, branch, request, false, async (tx, org) => {
      const rows = await tx.$queryRaw<
        Student[]
      >`SELECT id,code,name,phone,archived,version FROM student_profile
 WHERE organization_id=${org}::uuid AND branch_id=${branch}::uuid AND archived=${archived}
 AND code > ${after ?? ""} AND (strpos(lower(name),lower(${term}))>0 OR strpos(code,upper(${term}))>0)
 ORDER BY code LIMIT 26`;
      return {
        items: rows.slice(0, 25),
        next: rows.length > 25 ? rows[24].code : null,
      };
    });
  }

  importRows(
    actor: string,
    branch: string,
    request: string,
    key: string,
    body: unknown,
  ) {
    const { rows, commit } = fields(body, ["rows", "commit"]);
    if (
      !Array.isArray(rows) ||
      !rows.length ||
      rows.length > 100 ||
      typeof commit !== "boolean"
    )
      throw new BadRequestException();
    return this.run(actor, branch, request, false, async (tx, org, role) => {
      if (role !== "owner") throw new ForbiddenException();
      const errors: { row: number; message: string }[] = [];
      const seen = new Set<string>();
      const normalized = rows.map((row, i) => {
        const data = fields(row, ["code", "name", "phone"]);
        const code =
          typeof data.code === "string" ? data.code.trim().toUpperCase() : "";
        const issue = (message: string) => errors.push({ row: i + 2, message });
        if (!codePattern.test(code)) issue("Invalid code");
        else if (seen.has(code)) issue("Duplicate code in file");
        seen.add(code);
        try {
          return { code, ...contact(data) };
        } catch (e) {
          if (!(e instanceof BadRequestException)) throw e;
          issue("Check name or +91 phone number");
          return { code, name: "", phone: null };
        }
      });
      const digest = createHash("sha256")
        .update(JSON.stringify(normalized))
        .digest("hex");
      const codes = normalized.map((r) => r.code);
      if (commit) {
        await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtextextended(${actor}||${key},41))`;
        const [prior] = await tx.$queryRaw<
          { digest: string; branch: string }[]
        >`SELECT digest,branch_id AS branch FROM student_import WHERE actor=${actor} AND nonce=${key}::uuid`;
        if (prior) {
          if (
            prior.branch !== branch ||
            prior.digest !== digest ||
            errors.length
          )
            throw new ConflictException();
          return { created: rows.length, errors: [] };
        }
      }
      const existing = new Set(
        (
          await tx.$queryRaw<
            { code: string }[]
          >`SELECT code FROM student_profile WHERE branch_id=${branch}::uuid AND organization_id=${org}::uuid AND code IN (${Prisma.join(codes)})`
        ).map((r) => r.code),
      );
      codes.forEach((code, i) => {
        if (existing.has(code))
          errors.push({ row: i + 2, message: "Code already registered" });
      });
      if (!commit || errors.length) return { created: 0, errors };
      const saved =
        await tx.$executeRaw`INSERT INTO student_import(branch_id,actor,nonce,digest,codes) VALUES(${branch}::uuid,${actor},${key}::uuid,${digest},ARRAY[${Prisma.join(codes)}]) ON CONFLICT DO NOTHING`;
      if (!saved) throw new ConflictException();
      for (const row of normalized.sort((a, b) => (a.code < b.code ? -1 : 1))) {
        await tx.$executeRaw`SELECT set_config('app.request_id',gen_random_uuid()::text,true)`;
        const inserted =
          await tx.$executeRaw`INSERT INTO student_profile(organization_id,branch_id,created_by,request_key,code,name,phone)
        VALUES(${org}::uuid,${branch}::uuid,${actor},gen_random_uuid(),${row.code},${row.name},${row.phone})
        ON CONFLICT DO NOTHING`;
        if (!inserted) throw new ConflictException();
      }
      return { created: rows.length, errors: [] };
    });
  }

  create(
    actor: string,
    branch: string,
    request: string,
    key: string,
    body: unknown,
  ) {
    const data = fields(body, ["name", "phone", "code"]);
    const { name, phone } = contact(data);
    const code =
      typeof data.code === "string" ? data.code.trim().toUpperCase() : "";
    if (!codePattern.test(code)) throw new BadRequestException();
    return this.run(actor, branch, request, false, async (tx, org) => {
      const [created] = await tx.$queryRaw<
        Student[]
      >`INSERT INTO student_profile(organization_id,branch_id,created_by,request_key,code,name,phone)
 VALUES(${org}::uuid,${branch}::uuid,${actor},${key}::uuid,${code},${name},${phone})
 ON CONFLICT DO NOTHING RETURNING id,code,name,phone,archived,version`;
      if (created) return created;
      const [prior] = await tx.$queryRaw<
        Student[]
      >`SELECT id,code,name,phone,archived,version FROM student_profile
 WHERE organization_id=${org}::uuid AND branch_id=${branch}::uuid AND created_by=${actor} AND request_key=${key}::uuid`;
      if (
        !prior ||
        prior.code !== code ||
        prior.name !== name ||
        prior.phone !== phone ||
        prior.archived
      )
        throw new ConflictException();
      return prior;
    });
  }

  edit(
    actor: string,
    branch: string,
    request: string,
    id: string,
    body: unknown,
  ) {
    const data = fields(body, ["name", "phone", "archived", "version"]);
    const { name, phone } = contact(data);
    const { version, archived } = data;
    if (
      typeof version !== "number" ||
      !Number.isSafeInteger(version) ||
      version < 1 ||
      version > 2147483647 ||
      typeof archived !== "boolean" ||
      !("phone" in data)
    )
      throw new BadRequestException();
    return this.run(actor, branch, request, false, async (tx, org) => {
      const [prior] = await tx.$queryRaw<
        Student[]
      >`SELECT id,code,name,phone,archived,version FROM student_profile
 WHERE organization_id=${org}::uuid AND branch_id=${branch}::uuid AND id=${id}::uuid FOR UPDATE`;
      if (!prior) throw new NotFoundException();
      if (prior.version !== version) throw new ConflictException();
      if (archived && !prior.archived) {
        const [active] = await tx.$queryRaw<
          unknown[]
        >`SELECT id FROM fixed_membership
        WHERE student_id=${id}::uuid AND organization_id=${org}::uuid AND branch_id=${branch}::uuid
        AND ((end_exclusive-1+(closes<opens)::int+closes) AT TIME ZONE zone)>now() LIMIT 1`;
        if (active) throw new ConflictException();
      }
      if (
        (prior.archived || archived) &&
        (name !== prior.name || phone !== prior.phone)
      )
        throw new BadRequestException();
      if (
        prior.archived === archived &&
        prior.name === name &&
        prior.phone === phone
      )
        return prior;
      const [row] = await tx.$queryRaw<
        Student[]
      >`UPDATE student_profile SET name=${name},phone=${phone},archived=${archived}
 WHERE organization_id=${org}::uuid AND branch_id=${branch}::uuid AND id=${id}::uuid AND version=${version}
 RETURNING id,code,name,phone,archived,version`;
      if (!row) throw new ConflictException();
      return row;
    });
  }
}
