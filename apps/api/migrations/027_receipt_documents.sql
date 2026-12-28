-- A positive payment creates one immutable snapshot and one durable render job.
CREATE ROLE lefyi_renderer LOGIN;
CREATE TABLE receipt_document (
 receipt_id uuid PRIMARY KEY REFERENCES hall_cash(id),
 snapshot jsonb NOT NULL,
 attempts smallint NOT NULL DEFAULT 0 CHECK(attempts BETWEEN 0 AND 5),
 next_attempt timestamptz NOT NULL DEFAULT now(),
 lease uuid,
 pdf bytea CHECK(octet_length(pdf) BETWEEN 100 AND 1048576)
);
CREATE INDEX receipt_work ON receipt_document(next_attempt,receipt_id) WHERE pdf IS NULL AND attempts<5;
ALTER TABLE receipt_document ENABLE ROW LEVEL SECURITY;
CREATE POLICY receipt_read ON receipt_document FOR SELECT TO lefyi_app USING (
 EXISTS (SELECT FROM hall_cash c WHERE c.id=receipt_id)
);
GRANT SELECT(receipt_id,snapshot,pdf,attempts,next_attempt) ON receipt_document TO lefyi_app;
CREATE POLICY render_read ON receipt_document FOR SELECT TO lefyi_renderer USING (true);
CREATE POLICY render_write ON receipt_document FOR UPDATE TO lefyi_renderer USING (pdf IS NULL) WITH CHECK (true);
GRANT SELECT ON receipt_document TO lefyi_renderer;
GRANT UPDATE(attempts,next_attempt,lease,pdf) ON receipt_document TO lefyi_renderer;

CREATE VIEW receipt_source AS
 SELECT c.id AS receipt_id,jsonb_build_object(
  'number',c.id,'hall',o.name,'branch',b.name,'plan',m.plan_name,'invoice',m.invoice_number,
  'amount',c.amount,'due',c.balance_before-c.amount,'upi',c.transfer_id IS NOT NULL,
  'online',c.online_id IS NOT NULL,'first',m.first_day,'end',m.end_exclusive-1,
  'recorded',to_char(c.recorded_at AT TIME ZONE m.zone,'YYYY-MM-DD HH24:MI:SS')
 ) AS snapshot
 FROM hall_cash c JOIN fixed_membership m ON m.id=c.membership_id
 JOIN branch b ON b.id=m.branch_id JOIN organization o ON o.id=m.organization_id
 WHERE c.amount>0;
REVOKE ALL ON receipt_source FROM PUBLIC,lefyi_app,lefyi_renderer;

CREATE FUNCTION enqueue_receipt() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 INSERT INTO public.receipt_document(receipt_id,snapshot)
 SELECT receipt_id,snapshot FROM public.receipt_source WHERE receipt_id=NEW.id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Missing receipt source'; END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION enqueue_receipt() FROM PUBLIC;
CREATE TRIGGER issue_receipt AFTER INSERT ON hall_cash FOR EACH ROW WHEN (NEW.amount>0)
 EXECUTE FUNCTION enqueue_receipt();
INSERT INTO receipt_document(receipt_id,snapshot) SELECT receipt_id,snapshot FROM receipt_source;
