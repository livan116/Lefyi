BEGIN;
-- A replacement increases the calendar span but never the purchased duration.
-- Rebuild the generated column for PostgreSQL 16 compatibility.
ALTER TABLE fixed_membership DROP COLUMN purchased_days;
ALTER TABLE fixed_membership ADD COLUMN replacement_day date;
ALTER TABLE fixed_membership ADD COLUMN purchased_days integer GENERATED ALWAYS AS
 (end_exclusive-first_day-coalesce(frozen_until-frozen_from,0)-(replacement_day IS NOT NULL)::int) STORED;
ALTER TABLE fixed_membership
 ADD CHECK(purchased_days BETWEEN 1 AND 365),
 ADD CHECK((plan_id IS NULL AND plan_version='pilot-week-v1' AND purchased_days=7)
  OR (plan_id IS NOT NULL AND plan_version=plan_id::text)),
 ADD CHECK(replacement_day IS NULL OR replacement_day BETWEEN first_day AND end_exclusive-1);
ALTER POLICY pristine_admission ON fixed_membership WITH CHECK(
 frozen_from IS NULL AND frozen_until IS NULL AND replacement_day IS NULL
);
ALTER TABLE reservation DROP CONSTRAINT membership_status,
 ADD CONSTRAINT membership_status CHECK(membership_id IS NULL OR status='reserved' OR
 (status='blocked' AND maintenance_reason IS NULL AND expires_at IS NULL) OR
 (status='released' AND maintenance_reason IS NULL AND released_at IS NOT NULL));

CREATE TABLE seat_release(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 organization_id uuid NOT NULL,branch_id uuid NOT NULL,student_id uuid NOT NULL,
 membership_id uuid NOT NULL,reservation_id uuid NOT NULL,seat_id uuid NOT NULL,
 starts timestamptz NOT NULL,ends timestamptz NOT NULL CHECK(ends>starts),
 replacement date NOT NULL,consented_by text NOT NULL,consented_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 state text NOT NULL DEFAULT 'listed' CHECK(state IN ('listed','withdrawn','sold','cancelled')),
 decided_at timestamptz,pass_id uuid UNIQUE, buyer uuid,
 FOREIGN KEY(organization_id,branch_id,membership_id,student_id) REFERENCES fixed_membership(organization_id,branch_id,id,student_id),
 FOREIGN KEY(organization_id,branch_id,membership_id,reservation_id) REFERENCES reservation(organization_id,branch_id,membership_id,id),
 FOREIGN KEY(organization_id,branch_id,pass_id,buyer) REFERENCES fixed_membership(organization_id,branch_id,id,student_id),
 FOREIGN KEY(organization_id,branch_id,seat_id) REFERENCES seat(organization_id,branch_id,id),
 FOREIGN KEY(consented_by,organization_id,branch_id) REFERENCES branch_access,
 CHECK((state='sold')=(pass_id IS NOT NULL) AND (buyer IS NULL)=(pass_id IS NULL) AND buyer IS DISTINCT FROM student_id)
);
CREATE UNIQUE INDEX single_release ON seat_release(membership_id) WHERE state IN ('listed','sold');
CREATE INDEX pass_queue ON seat_release(branch_id,starts,id) WHERE state='listed';
CREATE TABLE release_event(
 actor text NOT NULL,nonce uuid NOT NULL,branch_id uuid NOT NULL REFERENCES branch,
 payload jsonb NOT NULL,result jsonb NOT NULL,recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(actor,nonce)
);
ALTER TABLE seat_release ENABLE ROW LEVEL SECURITY;
ALTER TABLE release_event ENABLE ROW LEVEL SECURITY;

CREATE FUNCTION cancel_changed_release() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
 SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 UPDATE public.seat_release SET state='cancelled',decided_at=clock_timestamp()
 WHERE membership_id=NEW.id AND state='listed' AND (seat_id<>NEW.seat_id OR replacement<>NEW.end_exclusive);
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION cancel_changed_release() FROM PUBLIC;
CREATE TRIGGER cancel_changed_release AFTER UPDATE OF seat_id,end_exclusive ON fixed_membership
 FOR EACH ROW WHEN (OLD.replacement_day IS NOT DISTINCT FROM NEW.replacement_day)
 EXECUTE FUNCTION cancel_changed_release();

CREATE FUNCTION day_passes(scope uuid,term uuid,skip_rows integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE who text:=current_setting('app.principal',true); access_role text; result jsonb;
BEGIN
 SELECT role INTO access_role FROM public.branch_access WHERE branch_id=scope AND principal=who AND revoked_at IS NULL;
 IF NOT FOUND OR skip_rows IS NULL OR skip_rows NOT BETWEEN 0 AND 99999 THEN RETURN NULL; END IF;
 IF term IS NULL THEN
  IF access_role<>'owner' THEN RETURN NULL; END IF;
 ELSIF access_role<>'student' OR NOT EXISTS(SELECT FROM public.fixed_membership f JOIN public.student_profile p ON p.id=f.student_id
  WHERE f.id=term AND f.branch_id=scope AND f.seat_id IS NOT NULL AND p.linked_principal=who AND NOT p.archived) THEN RETURN NULL;
 END IF;
 SELECT coalesce(jsonb_agg(t),'[]') INTO result FROM (
 SELECT l.id,s.label AS seat,to_char(l.starts AT TIME ZONE m.zone,'YYYY-MM-DD HH24:MI') AS start,
 to_char(l.ends AT TIME ZONE m.zone,'YYYY-MM-DD HH24:MI') AS finish,l.replacement,
 CASE WHEN l.state='listed' AND (l.starts AT TIME ZONE m.zone)::date<=(now() AT TIME ZONE m.zone)::date THEN 'expired' ELSE l.state END AS state
 FROM public.seat_release l JOIN public.fixed_membership m ON m.id=l.membership_id
 JOIN public.seat s ON s.id=l.seat_id JOIN public.student_profile p ON p.id=l.student_id
 WHERE l.branch_id=scope AND l.consented_by=p.linked_principal AND NOT p.archived AND
 ((term IS NOT NULL AND l.membership_id=term AND l.consented_by=who)
 OR (term IS NULL AND l.state='listed' AND (l.starts AT TIME ZONE m.zone)::date>(now() AT TIME ZONE m.zone)::date
 AND EXISTS(SELECT FROM public.branch_access a WHERE a.branch_id=scope AND a.role='student' AND a.principal=l.consented_by AND a.revoked_at IS NULL)))
 ORDER BY CASE WHEN term IS NULL THEN l.starts END,l.consented_at DESC,l.id LIMIT 26 OFFSET skip_rows
 ) t;
 RETURN result;
END $$;

CREATE FUNCTION day_pass_action(scope uuid,nonce_id uuid,body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE who text:=current_setting('app.principal',true); access_role text; op text:=body->>'action';
 prior public.release_event; l public.seat_release; m public.fixed_membership; slot public.reservation;
 plan public.shift_plan; target uuid; original uuid; term_id uuid; result jsonb; session_day date; today date;
 new_pass uuid; bonus_start timestamptz; bonus_end timestamptz; label text; buyer_code text;
BEGIN
 PERFORM pg_advisory_xact_lock_shared(hashtextextended(scope::text,0));
 SELECT role INTO access_role FROM public.branch_access WHERE branch_id=scope AND principal=who AND revoked_at IS NULL FOR SHARE;
 IF NOT FOUND OR nonce_id IS NULL OR op IS NULL OR NOT ((access_role='owner' AND op='sell') OR
   (access_role='student' AND op IN ('list','withdraw'))) THEN RETURN '{"error":"denied"}'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(who||nonce_id::text,44));
 SELECT * INTO prior FROM public.release_event WHERE actor=who AND nonce=nonce_id;
 IF FOUND THEN
  IF prior.branch_id=scope AND prior.payload=body THEN RETURN prior.result; END IF;
  RETURN '{"error":"conflict"}';
 END IF;
 IF op='list' THEN
  IF body->'consent' IS DISTINCT FROM 'true'::jsonb THEN RETURN '{"error":"denied"}'; END IF;
  term_id:=(body->>'term')::uuid;
 ELSE
  SELECT * INTO l FROM public.seat_release WHERE id=(body->>'id')::uuid AND branch_id=scope;
  IF NOT FOUND OR (op='withdraw' AND l.consented_by<>who) THEN RETURN '{"error":"denied"}'; END IF;
  term_id:=l.membership_id;
 END IF;
 SELECT student_id INTO original FROM public.fixed_membership WHERE id=term_id AND branch_id=scope AND seat_id IS NOT NULL;
 IF NOT FOUND THEN RETURN '{"error":"denied"}'; END IF;
 IF op='sell' THEN
  target:=(body->>'student')::uuid;
  IF target IS NULL OR target=original OR body->'allowCredit' IS DISTINCT FROM 'true'::jsonb THEN RETURN '{"error":"conflict"}'; END IF;
 END IF;
 PERFORM 1 FROM public.student_profile WHERE id IN(original,target) ORDER BY id FOR UPDATE;
 PERFORM 1 FROM public.student_profile p JOIN public.branch_access a ON a.branch_id=p.branch_id AND a.principal=p.linked_principal
 WHERE p.id=original AND p.branch_id=scope AND NOT p.archived AND a.role='student' AND a.revoked_at IS NULL
 AND p.linked_principal=CASE WHEN op='sell' THEN l.consented_by ELSE who END FOR SHARE OF a;
 IF NOT FOUND THEN RETURN '{"error":"denied"}'; END IF;
 SELECT * INTO m FROM public.fixed_membership WHERE id=term_id FOR UPDATE;
 SELECT s.label INTO label FROM public.seat s WHERE s.id=m.seat_id;
 today:=(clock_timestamp() AT TIME ZONE m.zone)::date;
 IF op<>'list' THEN
  SELECT * INTO l FROM public.seat_release WHERE id=(body->>'id')::uuid FOR UPDATE;
  IF l.state<>'listed' OR (l.starts AT TIME ZONE m.zone)::date<=today THEN RETURN '{"error":"conflict"}'; END IF;
 END IF;
 IF op='withdraw' THEN
  UPDATE public.seat_release SET state='withdrawn',decided_at=clock_timestamp() WHERE id=l.id;
  result:=jsonb_build_object('id',l.id,'state','withdrawn');
 ELSE
  IF m.purchased_days<2 OR m.replacement_day IS NOT NULL OR m.end_exclusive>today+365
   OR EXISTS(SELECT FROM public.member_change WHERE membership_id=m.id AND state='pending')
   OR EXISTS(SELECT FROM public.fixed_membership WHERE renews=m.id)
   OR EXISTS(SELECT FROM public.renewal_request WHERE membership_id=m.id AND state='pending')
   OR EXISTS(SELECT FROM public.sandbox_order WHERE renewal_source=m.id AND state IN ('pending','review'))
   THEN RETURN '{"error":"conflict"}'; END IF;
  session_day:=CASE WHEN op='list' THEN (body->>'day')::date ELSE (l.starts AT TIME ZONE m.zone)::date END;
  SELECT * INTO slot FROM public.reservation WHERE membership_id=m.id AND seat_id=m.seat_id AND status='reserved'
   AND starts=(session_day+m.opens) AT TIME ZONE m.zone AND ends=(session_day+(m.closes<m.opens)::int+m.closes) AT TIME ZONE m.zone FOR UPDATE;
  IF NOT FOUND OR session_day<=today OR EXISTS(SELECT FROM public.branch_closure c WHERE c.branch_id=scope AND c.removed_at IS NULL
    AND ((c.closed_on>=session_day AND c.closed_on<=session_day+(m.closes<m.opens AND m.closes<>'00:00')::int)
    OR (c.closed_on>=m.end_exclusive AND c.closed_on<=m.end_exclusive+(m.closes<m.opens AND m.closes<>'00:00')::int)))
   THEN RETURN '{"error":"conflict"}'; END IF;
  IF op='list' THEN
   IF body->>'seat' IS DISTINCT FROM label OR (body->>'replacement')::date IS DISTINCT FROM m.end_exclusive
    OR body->>'opens' IS DISTINCT FROM to_char(m.opens,'HH24:MI') OR body->>'closes' IS DISTINCT FROM to_char(m.closes,'HH24:MI')
    THEN RETURN '{"error":"conflict"}'; END IF;
   UPDATE public.seat_release SET state='cancelled',decided_at=clock_timestamp() WHERE membership_id=m.id AND state='listed'
    AND (starts AT TIME ZONE m.zone)::date<=today;
   INSERT INTO public.seat_release(organization_id,branch_id,student_id,membership_id,reservation_id,seat_id,starts,ends,replacement,consented_by)
   VALUES(m.organization_id,scope,original,m.id,slot.id,m.seat_id,slot.starts,slot.ends,m.end_exclusive,who) RETURNING * INTO l;
   result:=jsonb_build_object('id',l.id,'state','listed');
  ELSE
   IF l.reservation_id<>slot.id OR l.starts<>slot.starts OR l.ends<>slot.ends OR l.seat_id<>m.seat_id OR l.replacement<>m.end_exclusive THEN RETURN '{"error":"conflict"}'; END IF;
   SELECT code INTO buyer_code FROM public.student_profile WHERE id=target AND branch_id=scope AND NOT archived;
   IF NOT FOUND OR buyer_code IS DISTINCT FROM body->>'code' THEN RETURN '{"error":"conflict"}'; END IF;
   SELECT p.* INTO plan FROM public.shift_plan p JOIN public.branch b ON p.branch_id=b.id
    WHERE p.id=(body->>'plan')::uuid AND p.branch_id=scope AND p.branch_version=b.version AND p.days=1
    AND p.opens=m.opens AND p.closes=m.closes AND p.price_paise>0 AND p.price_paise=(body->>'price')::int;
   IF NOT FOUND THEN RETURN '{"error":"conflict"}'; END IF;
   bonus_start:=(m.end_exclusive+m.opens) AT TIME ZONE m.zone;
   bonus_end:=(m.end_exclusive+(m.closes<m.opens)::int+m.closes) AT TIME ZONE m.zone;
   UPDATE public.reservation SET status='expired',updated_at=now() WHERE seat_id=m.seat_id AND status='hold' AND expires_at<=clock_timestamp();
   UPDATE public.fixed_membership SET replacement_day=m.end_exclusive,end_exclusive=m.end_exclusive+1 WHERE id=m.id;
   INSERT INTO public.reservation(organization_id,branch_id,seat_id,actor,request_key,starts,ends,status,expires_at,membership_id)
   VALUES(m.organization_id,scope,m.seat_id,who,gen_random_uuid(),bonus_start,bonus_end,'reserved',NULL,m.id);
   UPDATE public.reservation SET status='released',released_by=l.consented_by,released_at=clock_timestamp(),updated_at=clock_timestamp() WHERE id=slot.id;
   INSERT INTO public.fixed_membership(organization_id,branch_id,student_id,seat_id,seat_label,plan_version,plan_id,plan_name,price_paise,first_day,end_exclusive,opens,closes,zone,actor,request_key,request_id)
    VALUES(m.organization_id,scope,target,m.seat_id,label,plan.id::text,plan.id,plan.name,plan.price_paise,session_day,session_day+1,m.opens,m.closes,m.zone,who,gen_random_uuid(),gen_random_uuid()) RETURNING id INTO new_pass;
   INSERT INTO public.reservation(organization_id,branch_id,seat_id,actor,request_key,starts,ends,status,expires_at,membership_id)
   VALUES(m.organization_id,scope,m.seat_id,who,gen_random_uuid(),slot.starts,slot.ends,'reserved',NULL,new_pass);
   UPDATE public.seat_release SET state='sold',decided_at=clock_timestamp(),pass_id=new_pass,buyer=target WHERE id=l.id;
   result:=jsonb_build_object('id',l.id,'state','sold','membership',new_pass,'invoice','H-'||new_pass::text);
  END IF;
 END IF;
 INSERT INTO public.release_event VALUES(who,nonce_id,scope,body,result,clock_timestamp());
 RETURN result;
EXCEPTION WHEN unique_violation OR exclusion_violation OR check_violation THEN RETURN '{"error":"conflict"}';
END $$;
REVOKE ALL ON FUNCTION day_passes(uuid,uuid,integer),day_pass_action(uuid,uuid,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION day_passes(uuid,uuid,integer),day_pass_action(uuid,uuid,jsonb) TO lefyi_app;
COMMIT;
