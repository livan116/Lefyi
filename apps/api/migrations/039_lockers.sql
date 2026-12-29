CREATE TABLE locker (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 branch_id uuid NOT NULL REFERENCES branch,
 label text NOT NULL CHECK(label ~ '^[A-Z0-9][A-Z0-9-]{0,15}$'),
 rent integer NOT NULL CHECK(rent BETWEEN 0 AND 99999999),
 deposit integer NOT NULL CHECK(deposit BETWEEN 0 AND 99999999),
 UNIQUE(branch_id,label), UNIQUE(branch_id,id)
);
CREATE TABLE locker_booking (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 locker_id uuid NOT NULL,
 student_id uuid NOT NULL,
 period daterange NOT NULL CHECK(NOT isempty(period) AND upper(period)-lower(period) BETWEEN 1 AND 365),
 state text NOT NULL DEFAULT 'pending' CHECK(state IN ('pending','approved','declined','cancelled','released')),
 collected_at timestamptz,
 refunded_at timestamptz,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 FOREIGN KEY(branch_id,locker_id) REFERENCES locker(branch_id,id),
 FOREIGN KEY(organization_id,branch_id,student_id) REFERENCES student_profile(organization_id,branch_id,id),
 EXCLUDE USING gist(locker_id WITH =,period WITH &&) WHERE(state='approved'),
 EXCLUDE USING gist(student_id WITH =,locker_id WITH =,period WITH &&) WHERE(state IN ('pending','approved'))
);
CREATE INDEX locker_queue ON locker_booking(branch_id,created_at DESC,id);
CREATE TABLE locker_event (
 actor text NOT NULL, nonce uuid NOT NULL, branch_id uuid NOT NULL REFERENCES branch,
 payload jsonb NOT NULL, result uuid NOT NULL, recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(actor,nonce)
);
ALTER TABLE locker ENABLE ROW LEVEL SECURITY;
ALTER TABLE locker_booking ENABLE ROW LEVEL SECURITY;
ALTER TABLE locker_event ENABLE ROW LEVEL SECURITY;

-- No direct grants. Only expose availability and the caller's own requests to students.
CREATE FUNCTION locker_page(scope uuid, first_day date,last_day date,queue boolean,skip_rows integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE who text:=current_setting('app.principal',true); access_role text; today date; items jsonb;
BEGIN
 SELECT a.role,(now() AT TIME ZONE b.zone)::date INTO access_role,today
 FROM public.branch_access a JOIN public.branch b ON b.id=a.branch_id
 WHERE a.branch_id=scope AND a.principal=who AND a.revoked_at IS NULL;
 IF NOT FOUND OR skip_rows NOT BETWEEN 0 AND 100000 THEN RETURN NULL; END IF;
 IF queue THEN
  SELECT jsonb_agg(t) INTO items FROM (
   SELECT r.id,l.label,l.rent,l.deposit,p.code,p.name,lower(r.period) AS start,upper(r.period)-1 AS finish,
   CASE WHEN r.state IN ('pending','approved') AND upper(r.period)<=today THEN 'expired' ELSE r.state END AS status,
   r.collected_at IS NOT NULL AS collected,r.refunded_at IS NOT NULL AS refunded
   FROM public.locker_booking r JOIN public.locker l ON l.id=r.locker_id JOIN public.student_profile p ON p.id=r.student_id
   WHERE r.branch_id=scope AND (access_role<>'student' OR p.linked_principal=who)
   ORDER BY r.created_at DESC,r.id LIMIT 26 OFFSET skip_rows
  ) t;
 ELSE
  SELECT jsonb_agg(t) INTO items FROM (
   SELECT l.id,l.label,l.rent,l.deposit,NOT EXISTS(SELECT FROM public.locker_booking r
    WHERE r.locker_id=l.id AND r.state='approved' AND r.period && daterange(first_day,last_day,'[]')) AS available
   FROM public.locker l WHERE l.branch_id=scope ORDER BY l.label LIMIT 26 OFFSET skip_rows
  ) t;
 END IF;
 RETURN coalesce(items,'[]'::jsonb);
END $$;

CREATE FUNCTION locker_action(scope uuid,nonce_id uuid,body jsonb)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE who text:=current_setting('app.principal',true); access_role text; today date;
 op text:=body->>'action'; target uuid:=(body->>'id')::uuid; prior public.locker_event;
 student uuid; org uuid; start_day date; last_day date; rec public.locker_booking; unit public.locker;
BEGIN
 SELECT a.role,a.organization_id,(now() AT TIME ZONE b.zone)::date INTO access_role,org,today
 FROM public.branch_access a JOIN public.branch b ON b.id=a.branch_id
 WHERE a.branch_id=scope AND a.principal=who AND a.revoked_at IS NULL FOR SHARE OF a;
 IF NOT FOUND THEN RETURN 'missing'; END IF;
 IF (op IN ('add','collect','refund') AND access_role<>'owner') OR
    (op IN ('request','cancel') AND access_role<>'student') OR
    (op IN ('approve','decline','release') AND access_role='student') THEN RETURN 'denied'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(who||nonce_id::text,15));
 SELECT * INTO prior FROM public.locker_event WHERE actor=who AND nonce=nonce_id;
 IF FOUND THEN
  IF prior.branch_id=scope AND prior.payload=body THEN RETURN prior.result::text; END IF;
  RETURN 'conflict';
 END IF;
 IF op='add' THEN
  INSERT INTO public.locker(branch_id,label,rent,deposit)
  VALUES(scope,body->>'label',(body->>'rent')::int,(body->>'deposit')::int) RETURNING id INTO target;
 ELSIF op='request' THEN
  start_day:=(body->>'start')::date; last_day:=(body->>'finish')::date;
  SELECT id INTO student FROM public.student_profile WHERE branch_id=scope AND linked_principal=who AND NOT archived FOR SHARE;
  IF NOT FOUND OR start_day<today OR last_day<start_day OR last_day>=start_day+365 OR start_day>today+365 THEN RETURN 'conflict'; END IF;
  PERFORM 1 FROM public.locker WHERE branch_id=scope AND id=target FOR UPDATE;
  IF NOT FOUND OR EXISTS(SELECT FROM public.locker_booking WHERE locker_id=target AND state='approved'
    AND period && daterange(start_day,last_day,'[]')) THEN RETURN 'conflict'; END IF;
  INSERT INTO public.locker_booking(organization_id,branch_id,locker_id,student_id,period)
  VALUES(org,scope,target,student,daterange(start_day,last_day,'[]')) RETURNING id INTO target;
 ELSE
  SELECT * INTO rec FROM public.locker_booking WHERE branch_id=scope AND id=target FOR UPDATE;
  IF NOT FOUND THEN RETURN 'conflict'; END IF;
  SELECT * INTO unit FROM public.locker WHERE id=rec.locker_id FOR UPDATE;
  IF op='cancel' AND rec.state='pending' AND EXISTS(SELECT FROM public.student_profile WHERE id=rec.student_id AND linked_principal=who) THEN
   UPDATE public.locker_booking SET state='cancelled' WHERE id=target;
  ELSIF op='approve' AND rec.state='pending' AND lower(rec.period)>=today AND EXISTS(SELECT FROM public.student_profile WHERE id=rec.student_id AND NOT archived FOR SHARE) THEN
   UPDATE public.locker_booking SET state='approved' WHERE id=target;
  ELSIF op='decline' AND rec.state='pending' THEN
   UPDATE public.locker_booking SET state='declined' WHERE id=target;
  ELSIF op='release' AND rec.state='approved' AND upper(rec.period)>today THEN
   UPDATE public.locker_booking SET state='released' WHERE id=target;
  ELSIF op='collect' AND rec.state='approved' AND rec.collected_at IS NULL AND unit.rent+unit.deposit>0 THEN
   UPDATE public.locker_booking SET collected_at=clock_timestamp() WHERE id=target;
  ELSIF op='refund' AND (rec.state='released' OR upper(rec.period)<=today) AND rec.collected_at IS NOT NULL AND unit.deposit>0 AND rec.refunded_at IS NULL THEN
   UPDATE public.locker_booking SET refunded_at=clock_timestamp() WHERE id=target;
  ELSE RETURN 'conflict'; END IF;
 END IF;
 INSERT INTO public.locker_event(actor,nonce,branch_id,payload,result) VALUES(who,nonce_id,scope,body,target);
 RETURN target::text;
EXCEPTION WHEN unique_violation OR exclusion_violation THEN RETURN 'conflict';
END $$;
REVOKE ALL ON FUNCTION locker_page(uuid,date,date,boolean,integer), locker_action(uuid,uuid,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION locker_page(uuid,date,date,boolean,integer), locker_action(uuid,uuid,jsonb) TO lefyi_app;
