ALTER TABLE service_ticket ADD COLUMN urgent boolean NOT NULL DEFAULT false,
 ADD COLUMN started_at timestamptz,
 ADD COLUMN maintenance boolean GENERATED ALWAYS AS (category IN ('ac','wifi','charging','water','washroom','furniture')) STORED;
CREATE INDEX maintenance_queue ON service_ticket(branch_id,created_at,id)
 WHERE maintenance AND status IN ('open','assigned');
CREATE FUNCTION reset_ticket_work() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF NEW.status='open' THEN NEW.started_at:=NULL; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER reset_ticket_work BEFORE UPDATE OF status ON service_ticket FOR EACH ROW EXECUTE FUNCTION reset_ticket_work();

CREATE FUNCTION start_ticket(scope uuid,target uuid,nonce_key uuid,expected integer,priority boolean)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 caller text:=current_setting('app.principal',true);
 prior public.ticket_activity%ROWTYPE;
 item public.service_ticket%ROWTYPE;
BEGIN
 PERFORM 1 FROM public.branch_access WHERE principal=caller AND branch_id=scope
 AND role IN ('owner','manager','staff') AND revoked_at IS NULL FOR SHARE;
 IF NOT FOUND THEN RETURN NULL; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(nonce_key::text,34));
 SELECT * INTO prior FROM public.ticket_activity WHERE actor=caller AND nonce=nonce_key;
 IF FOUND THEN
   IF prior.ticket_id=target AND prior.version=expected+1 AND prior.action='start' AND prior.note=priority::text
   AND EXISTS(SELECT FROM public.service_ticket WHERE id=target AND branch_id=scope) THEN RETURN target; END IF;
   RETURN NULL;
 END IF;
 UPDATE public.service_ticket SET urgent=priority,started_at=clock_timestamp(),updated_at=clock_timestamp(),version=version+1
 WHERE id=target AND branch_id=scope AND assignee=caller AND status='assigned' AND version=expected AND started_at IS NULL RETURNING * INTO item;
 IF NOT FOUND THEN RETURN NULL; END IF;
 INSERT INTO public.ticket_activity(ticket_id,version,actor,nonce,action,note) VALUES(target,item.version,caller,nonce_key,'start',priority::text);
 RETURN target;
END $$;
REVOKE ALL ON FUNCTION start_ticket(uuid,uuid,uuid,integer,boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION start_ticket(uuid,uuid,uuid,integer,boolean) TO lefyi_app;

CREATE TABLE ticket_photo (
 ticket_id uuid PRIMARY KEY REFERENCES service_ticket,
 storage_id uuid UNIQUE NOT NULL DEFAULT gen_random_uuid(),
 uploaded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 image bytea NOT NULL CHECK(octet_length(image) BETWEEN 4 AND 2097152 AND substring(image FROM 1 FOR 3)=decode('ffd8ff','hex'))
);
ALTER TABLE ticket_photo ENABLE ROW LEVEL SECURITY;
CREATE POLICY visible_photo ON ticket_photo FOR SELECT TO lefyi_app USING (
 EXISTS(SELECT FROM service_ticket t WHERE t.id=ticket_id));
CREATE POLICY attach_photo ON ticket_photo FOR INSERT TO lefyi_app WITH CHECK (
 EXISTS(SELECT FROM service_ticket t JOIN branch_access a ON t.branch_id=a.branch_id AND a.principal=t.reporter
 WHERE t.id=ticket_id AND t.reporter=current_setting('app.principal',true) AND t.status='open' AND a.role='student' AND a.revoked_at IS NULL));
GRANT SELECT(ticket_id,image),INSERT(ticket_id,image) ON ticket_photo TO lefyi_app;
