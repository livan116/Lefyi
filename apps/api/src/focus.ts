import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
} from "@nestjs/common";
import type { PrismaClient } from "@prisma/client";

type EventRow = {
  revision: number;
  action: string;
  subject: string | null;
  goal: number;
  exam: string | null;
  at_time: Date;
};

export async function focus(
  db: PrismaClient,
  actor: string,
  branch: string,
  change?: { key: string; body: unknown },
) {
  return db.$transaction(async (tx) => {
    await tx.$executeRaw`SELECT set_config('app.principal',${actor},true),pg_advisory_xact_lock(hashtextextended(${actor}||${branch}::uuid::text,46))`;
    const [access] = await tx.$queryRaw<
      { organization_id: string }[]
    >`SELECT organization_id FROM branch_access WHERE principal=${actor} AND branch_id=${branch}::uuid AND role='student' AND revoked_at IS NULL`;
    if (!access) throw new ForbiddenException();
    const latest = async () =>
      (
        await tx.$queryRaw<
          EventRow[]
        >`SELECT revision,action,subject,goal,exam::text,at_time FROM focus_event WHERE principal=${actor} AND branch_id=${branch}::uuid ORDER BY revision DESC LIMIT 1`
      )[0];
    let last = await latest();
    const running = () => last?.action === "start" || last?.action === "resume";
    if (change) {
      const { body, key } = change;
      if (!body || typeof body !== "object") throw new BadRequestException();
      const { action, revision, subject, goal, exam } = body as Record<
        string,
        unknown
      >;
      const fields = Object.keys(body).sort().join();
      if (
        typeof action !== "string" ||
        !["start", "pause", "resume", "stop", "settings"].includes(action) ||
        typeof revision !== "number" ||
        !Number.isSafeInteger(revision) ||
        revision < 0 ||
        revision > 2147483646 ||
        fields !==
          (action === "start"
            ? "action,revision,subject"
            : action === "settings"
              ? "action,exam,goal,revision"
              : "action,revision")
      )
        throw new BadRequestException();
      if (
        action === "start" &&
        (typeof subject !== "string" ||
          subject.trim() !== subject ||
          !subject ||
          subject.length > 50 ||
          /\p{C}/u.test(subject))
      )
        throw new BadRequestException();
      if (
        action === "settings" &&
        (typeof goal !== "number" ||
          !Number.isInteger(goal) ||
          goal < 1 ||
          goal > 1440 ||
          (exam !== null &&
            (typeof exam !== "string" ||
              !/^20\d\d-\d\d-\d\d$/.test(exam) ||
              !Number.isFinite(Date.parse(exam)) ||
              new Date(exam).toISOString().slice(0, 10) !== exam)))
      )
        throw new BadRequestException();
      const [prior] = await tx.$queryRaw<
        EventRow[]
      >`SELECT revision,action,subject,goal,exam::text FROM focus_event WHERE principal=${actor} AND branch_id=${branch}::uuid AND nonce=${key}::uuid`;
      if (prior) {
        if (
          prior.revision !== revision + 1 ||
          prior.action !== action ||
          (action === "start" && prior.subject !== subject) ||
          (action === "settings" &&
            (prior.goal !== goal || prior.exam !== exam))
        )
          throw new ConflictException();
      } else {
        const allowed = running()
          ? ["pause", "stop"]
          : last?.action === "pause"
            ? ["resume", "stop"]
            : ["start", "settings"];
        if ((last?.revision ?? 0) !== revision || !allowed.includes(action))
          throw new ConflictException();
        await tx.$executeRaw`INSERT INTO focus_event(principal,organization_id,branch_id,revision,nonce,action,subject,goal,exam)
 VALUES(${actor},${access.organization_id}::uuid,${branch}::uuid,${revision + 1},${key}::uuid,${action},${action === "settings" ? null : (subject ?? last?.subject ?? null)},${goal ?? last?.goal ?? 60}::int,${action === "settings" ? exam : (last?.exam ?? null)}::date)`;
        last = await latest();
      }
    }
    const [{ now, today }] = await tx.$queryRaw<
      { now: Date; today: string }[]
    >`SELECT statement_timestamp() AS now,(statement_timestamp() AT TIME ZONE 'Asia/Kolkata')::date::text AS today`;
    const active = running() || last?.action === "pause";
    const [summary] = await tx.$queryRaw<
      {
        elapsed: number;
        breaks: number;
        days: { day: string; subject: string; seconds: number }[];
      }[]
    >`
 WITH history AS (
 SELECT revision,subject,action,at_time AS a,lead(at_time,1,${now}::timestamptz) OVER(ORDER BY revision) AS b,
 max(revision) FILTER(WHERE action='start') OVER() AS current_start
 FROM focus_event WHERE branch_id=${branch}::uuid AND principal=${actor}
 ), totals AS (
 SELECT coalesce(floor(sum(extract(epoch FROM b-a)) FILTER(WHERE action IN ('start','resume'))),0)::int AS elapsed,
 coalesce(floor(sum(extract(epoch FROM b-a)) FILTER(WHERE action='pause')),0)::int AS breaks
 FROM history WHERE revision>=current_start
 ), daily AS (
 SELECT (${today}::date-i)::text AS day,subject,
 floor(sum(extract(epoch FROM least(b,d+interval '1 day')-greatest(a,d))))::int AS seconds
 FROM generate_series(0,27) i CROSS JOIN LATERAL (SELECT (${today}::date-i)::timestamp AT TIME ZONE 'Asia/Kolkata' AS d) bounds
 JOIN history ON a<d+interval '1 day' AND b>d AND action IN ('start','resume')
 GROUP BY i,subject
 )
 SELECT elapsed,breaks,coalesce((SELECT jsonb_agg(daily ORDER BY day,subject) FROM daily),'[]') AS days FROM totals`;
    return {
      revision: last?.revision ?? 0,
      state: running() ? "running" : active ? "paused" : "idle",
      subject: active ? last.subject : null,
      goal: last?.goal ?? 60,
      exam: last?.exam ?? null,
      today,
      elapsed: active ? summary.elapsed : 0,
      breaks: active ? summary.breaks : 0,
      days: summary.days,
    };
  });
}
