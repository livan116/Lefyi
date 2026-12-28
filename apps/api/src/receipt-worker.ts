import { workerData, parentPort } from "node:worker_threads";
import { Pool } from "pg";
import { renderReceipt, type Receipt } from "./receipt-pdf";

const pool = new Pool({ ...workerData, max: 1, connectionTimeoutMillis: 5000 });
pool.on("error", () =>
  console.warn("Receipt worker lost its database connection."),
);
let closing = false;
let timer: NodeJS.Timeout | undefined;

async function processNext() {
  timer = undefined;
  let delay = 1000;
  try {
    // Claim in one statement. No open transaction while generating the PDF.
    const {
      rows: [job],
    } = await pool.query<{
      receipt_id: string;
      lease: string;
      snapshot: Receipt;
    }>(`
      UPDATE receipt_document SET lease=gen_random_uuid(), attempts=attempts+1,
        next_attempt=now()+interval '60 seconds'
      WHERE receipt_id=(SELECT receipt_id FROM receipt_document
        WHERE pdf IS NULL AND attempts<5 AND next_attempt<=now()
        ORDER BY next_attempt,receipt_id LIMIT 1 FOR UPDATE SKIP LOCKED)
      RETURNING receipt_id,lease,snapshot`);
    if (job) {
      delay = 0;
      try {
        const bytes = await renderReceipt(job.snapshot);
        await pool.query(
          "UPDATE receipt_document SET pdf=$3,lease=NULL WHERE receipt_id=$1 AND lease=$2",
          [job.receipt_id, job.lease, bytes],
        );
      } catch {
        await pool.query(
          `UPDATE receipt_document SET lease=NULL,
          next_attempt=now()+interval '1 second'*(power(2,attempts)+random())
          WHERE receipt_id=$1 AND lease=$2`,
          [job.receipt_id, job.lease],
        );
        console.warn(
          "Receipt rendering failed. Check the pending document queue.",
        );
      }
    }
  } catch {
    delay = 5000;
    console.warn("Receipt queue temporarily unavailable.");
  }
  if (!closing) timer = setTimeout(processNext, delay);
  else await pool.end();
}
parentPort!.once("message", () => {
  closing = true;
  if (timer) {
    clearTimeout(timer);
    void pool.end();
  }
});
void processNext();
