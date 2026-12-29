import {
  readFileSync,
  mkdtempSync,
  mkdirSync,
  existsSync,
  writeFileSync,
} from "node:fs";
import { randomBytes } from "node:crypto";
import { tmpdir, homedir } from "node:os";
import { join } from "node:path";
import { Workspaces } from "./workspaces";
import { DemoIdentity } from "./identity";
import { createApp } from "./app";
import { Client } from "pg";
import { Worker } from "node:worker_threads";
import { execFileSync } from "node:child_process";
import { rmSync } from "node:fs";

export async function local() {
  const auth = new DemoIdentity();
  const bin =
    process.env.PG_BIN ??
    (process.platform === "win32" ? "C:/Program Files/PostgreSQL/18/bin" : "");
  const test = process.env.NODE_ENV === "test";
  const base = test
    ? mkdtempSync(join(tmpdir(), "lefyi-"))
    : join(homedir(), ".lefyi-demo");
  mkdirSync(base, { recursive: true, mode: 0o700 });
  const databaseDir = join(base, "db");
  const credentials = join(base, "local.key");
  if (!existsSync(credentials))
    writeFileSync(credentials, randomBytes(32).toString("hex"), {
      mode: 0o600,
      flag: "wx",
    });
  const port = test ? 55437 : 55438;
  const run = (name: string, args: string[]) =>
    execFileSync(join(bin, name), args, {
      windowsHide: true,
      timeout: 65000,
      stdio: "ignore",
    });
  if (!existsSync(join(databaseDir, "PG_VERSION")))
    run("initdb", [
      "-D",
      databaseDir,
      "--locale=C",
      "--encoding=UTF8",
      "-U",
      "postgres",
      "--auth=scram-sha-256",
      "--pwfile=" + credentials,
    ]);
  const control = (...args: string[]) =>
    run("pg_ctl", ["-D", databaseDir, "-w", ...args]);
  control(
    "-l",
    join(base, "postgres.log"),
    "-o",
    // The demo connects over loopback only. Distribution socket directories
    // may be writable exclusively by the system PostgreSQL account.
    "-h 127.0.0.1 -c unix_socket_directories= -p " + port,
    "start",
  );
  function stop() {
    control("stop", "-m", "fast");
    if (test) rmSync(base, { recursive: true });
  }
  const admin = new Client({
    host: "127.0.0.1",
    port,
    user: "postgres",
    database: "postgres",
    password: readFileSync(credentials, "utf8"),
  });
  try {
    await admin.connect();
    await applySchema(admin);
    const renderKey = randomBytes(32).toString("hex");
    await admin.query("ALTER ROLE lefyi_renderer PASSWORD '" + renderKey + "'");
    const password = randomBytes(32).toString("hex");
    await admin.query("ALTER ROLE lefyi_app PASSWORD '" + password + "'");
    const store = new Workspaces(
      `postgresql://lefyi_app:${password}@127.0.0.1:${port}/postgres`,
    );
    const app = await createApp(store, auth);
    const renderer = new Worker(join(__dirname, "receipt-worker.js"), {
      workerData: {
        host: "127.0.0.1",
        port,
        database: "postgres",
        user: "lefyi_renderer",
        password: renderKey,
      },
    });
    renderer.on("error", () =>
      console.error(
        "Receipt worker unavailable. Pending payments remain queued.",
      ),
    );
    return {
      testCluster: test ? { base, bin, port } : undefined,
      admin,
      store,
      app,
      async close() {
        await app.close();
        if (renderer.threadId !== -1) {
          await new Promise<void>((resolve) => {
            const timeout = setTimeout(() => void renderer.terminate(), 5000);
            renderer.once("exit", () => {
              clearTimeout(timeout);
              resolve();
            });
            renderer.postMessage("shutdown");
          });
        }
        await store.db.$disconnect();
        await admin.end();
        stop();
      },
    };
  } catch (error) {
    await admin.end();
    stop();
    throw error;
  }
}

export async function applySchema(admin: Client) {
  if (
    !(await admin.query("SELECT to_regclass('public.branch') AS installed"))
      .rows[0].installed
  ) {
    await admin.query("BEGIN");
    await admin.query(readFileSync("migrations/001_workspace.sql", "utf8"));
    await admin.query(readFileSync("demo.sql", "utf8"));
    await admin.query("COMMIT");
  }
  if (
    !(
      await admin.query("SELECT to_regclass('public.hours_audit') AS installed")
    ).rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/002_hours.sql", "utf8"));
  }
  if (
    !(
      await admin.query("SELECT to_regclass('public.reservation') AS installed")
    ).rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/003_capacity.sql", "utf8"));
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.student_profile') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query("BEGIN");
    await admin.query(readFileSync("migrations/004_students.sql", "utf8"));
    await admin.query(readFileSync("demo-student.sql", "utf8"));
    await admin.query("COMMIT");
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.fixed_membership') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(
      readFileSync("migrations/005_fixed_admission.sql", "utf8"),
    );
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.attendance_session') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/006_attendance.sql", "utf8"));
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.branch_setup') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/007_branch_setup.sql", "utf8"));
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.staff_invitation') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/008_staff.sql", "utf8"));
  }
  if (
    !(await admin.query("SELECT to_regclass('public.shift_plan') AS installed"))
      .rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/009_plans.sql", "utf8"));
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.one_booking_per_session') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/010_floating.sql", "utf8"));
  }
  if (
    !(
      await admin.query(
        "SELECT 1 FROM pg_constraint WHERE conrelid='public.fixed_membership'::regclass AND conname='student_session_window'",
      )
    ).rowCount
  ) {
    await admin.query(
      readFileSync("migrations/011_membership_windows.sql", "utf8"),
    );
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.branch_closure') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/012_closures.sql", "utf8"));
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.owner_registration') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/013_first_hall.sql", "utf8"));
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.departure_correction') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/014_corrections.sql", "utf8"));
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.checkin_proof') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(
      readFileSync("migrations/015_checkin_proofs.sql", "utf8"),
    );
  }
  if (
    !(
      await admin.query(
        "SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='departure_correction' AND column_name='reason'",
      )
    ).rowCount
  ) {
    await admin.query(
      readFileSync("migrations/016_staff_corrections.sql", "utf8"),
    );
  }
  if (
    !(
      await admin.query(
        "SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='fixed_membership' AND column_name='invoice_number'",
      )
    ).rowCount
  ) {
    await admin.query(readFileSync("migrations/017_hall_prices.sql", "utf8"));
  }
  if (
    !(await admin.query("SELECT to_regclass('public.hall_cash') AS installed"))
      .rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/018_cash.sql", "utf8"));
  }
  if (
    !(await admin.query("SELECT to_regclass('public.cash_close') AS installed"))
      .rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/019_register.sql", "utf8"));
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.drawer_entry') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/020_drawer.sql", "utf8"));
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.hall_transfer') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/021_transfers.sql", "utf8"));
  }
  if (
    !(
      await admin.query(
        // Migration 028 replaces the function. The source index survives upgrades.
        "SELECT to_regclass('public.refund_source') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/022_refunds.sql", "utf8"));
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.sandbox_order') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/023_checkout.sql", "utf8"));
  }
  if (
    !(
      await admin.query(
        "SELECT to_regprocedure('public.sandbox_reconcile()') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(
      readFileSync("migrations/024_reconciliation.sql", "utf8"),
    );
  }
  if (
    !(
      await admin.query(
        "SELECT to_regprocedure('public.sandbox_return(uuid,uuid,uuid,uuid,uuid)') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(
      readFileSync("migrations/025_checkout_returns.sql", "utf8"),
    );
  }
  if (
    !(
      await admin.query(
        "SELECT to_regprocedure('public.collection_report(uuid,date,date)') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(
      readFileSync("migrations/026_collection_report.sql", "utf8"),
    );
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.receipt_document') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(
      readFileSync("migrations/027_receipt_documents.sql", "utf8"),
    );
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.upi_return_reference') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(
      readFileSync("migrations/028_payment_returns.sql", "utf8"),
    );
  }
  if (
    !(
      await admin.query(
        "SELECT to_regprocedure('public.check_renewal()') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/029_renewals.sql", "utf8"));
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.fee_reminder') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/030_fee_reminders.sql", "utf8"));
  }
  if (
    !(
      await admin.query(
        "SELECT to_regprocedure('public.reminder_actionable(uuid)') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(
      readFileSync("migrations/031_reminder_review.sql", "utf8"),
    );
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.renewal_request') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(
      readFileSync("migrations/032_renewal_requests.sql", "utf8"),
    );
  }
  if (
    !(
      await admin.query(
        "SELECT to_regprocedure('public.offer_renewal(uuid,uuid,uuid,uuid,uuid)') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/033_paid_renewal.sql", "utf8"));
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.service_ticket') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/034_tickets.sql", "utf8"));
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.ticket_photo') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(readFileSync("migrations/035_ticket_work.sql", "utf8"));
  }
  if (
    !(
      await admin.query(
        "SELECT to_regprocedure('public.release_capacity(uuid,uuid,uuid)') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(
      readFileSync("migrations/036_seat_operations.sql", "utf8"),
    );
  }
  if (
    !(
      await admin.query(
        "SELECT to_regprocedure('public.operating_costs(uuid,date,date)') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(
      readFileSync("migrations/037_operating_costs.sql", "utf8"),
    );
  }
  if (
    !(
      await admin.query(
        "SELECT has_column_privilege('lefyi_app','public.hall_cash','branch_id','SELECT') AS installed",
      )
    ).rows[0].installed
  ) {
    await admin.query(
      readFileSync("migrations/038_dashboard_cash.sql", "utf8"),
    );
  }
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.locker_event') AS installed",
      )
    ).rows[0].installed
  )
    await admin.query(readFileSync("migrations/039_lockers.sql", "utf8"));
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.student_import') AS installed",
      )
    ).rows[0].installed
  )
    await admin.query(
      readFileSync("migrations/040_student_import.sql", "utf8"),
    );
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.enquiry_activity') AS installed",
      )
    ).rows[0].installed
  )
    await admin.query(readFileSync("migrations/041_admissions.sql", "utf8"));
  if (
    !(await admin.query("SELECT to_regclass('public.queue_rule') AS installed"))
      .rows[0].installed
  )
    await admin.query(readFileSync("migrations/042_queue_rules.sql", "utf8"));
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.member_change') AS installed",
      )
    ).rows[0].installed
  )
    await admin.query(
      readFileSync("migrations/043_member_changes.sql", "utf8"),
    );
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.seat_release') AS installed",
      )
    ).rows[0].installed
  )
    await admin.query(readFileSync("migrations/044_day_passes.sql", "utf8"));
  if (
    !(
      await admin.query(
        "SELECT to_regclass('public.seat_layout_version') AS installed",
      )
    ).rows[0].installed
  )
    await admin.query(readFileSync("migrations/045_layout.sql", "utf8"));
  if (
    !(
      await admin.query("SELECT to_regclass('public.focus_event') AS installed")
    ).rows[0].installed
  )
    await admin.query(readFileSync("migrations/046_focus.sql", "utf8"));
}
