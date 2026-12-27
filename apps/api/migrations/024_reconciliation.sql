ALTER TABLE sandbox_order ADD COLUMN decided_at timestamptz;
UPDATE sandbox_order SET decided_at=created_at WHERE outcome IS NOT NULL;
CREATE FUNCTION sandbox_decision_time() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 NEW.decided_at:=clock_timestamp();
 RETURN NEW;
END $$;
CREATE TRIGGER stamp_decision BEFORE UPDATE OF outcome ON sandbox_order
 FOR EACH ROW WHEN (OLD.outcome IS NULL AND NEW.outcome IS NOT NULL)
 EXECUTE FUNCTION sandbox_decision_time();
CREATE INDEX sandbox_delayed ON sandbox_order(decided_at,id)
 WHERE state='pending' AND decided_at IS NOT NULL;

-- The demo worker can only replay stored outcomes. It cannot supply a new
-- amount or choose which tenant to credit. Never return cross-tenant data.
CREATE FUNCTION sandbox_reconcile() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 item public.sandbox_order%ROWTYPE;
 processed integer:=0;
BEGIN
 IF NOT pg_try_advisory_xact_lock(24,1) THEN RETURN 0; END IF;
 FOR item IN SELECT * FROM public.sandbox_order WHERE state='pending'
 AND decided_at<=now()-interval '2 minutes' ORDER BY decided_at,id LIMIT 20
 LOOP
   PERFORM public.sandbox_apply(gen_random_uuid(),jsonb_build_object(
     'order',item.id,'account',item.organization_id,'amount',item.amount,
     'currency','INR','payment',item.payment_id,'outcome',item.outcome));
   processed:=processed+1;
 END LOOP;
 RETURN processed;
END $$;
REVOKE ALL ON FUNCTION sandbox_reconcile() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION sandbox_reconcile() TO lefyi_app;
