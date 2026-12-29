BEGIN;
-- Preserve purchased days independently of a later extension. Only the approval
-- function may set the frozen dates. Existing receipts keep their original dates.
DO $$
DECLARE item record; removed integer:=0;
BEGIN
 FOR item IN SELECT conname FROM pg_constraint WHERE conrelid='public.fixed_membership'::regclass
 AND contype='c' AND pg_get_constraintdef(oid) LIKE '%end_exclusive%' LOOP
  EXECUTE format('ALTER TABLE public.fixed_membership DROP CONSTRAINT %I',item.conname);
  removed:=removed+1;
 END LOOP;
 IF removed<>2 THEN RAISE EXCEPTION 'Unexpected term constraints'; END IF;
END $$;
ALTER TABLE fixed_membership
 ADD COLUMN frozen_from date,
 ADD COLUMN frozen_until date,
 ADD COLUMN purchased_days integer GENERATED ALWAYS AS
  (end_exclusive-first_day-coalesce(frozen_until-frozen_from,0)) STORED,
 ADD CHECK ((frozen_from IS NULL AND frozen_until IS NULL) OR
  (frozen_from IS NOT NULL AND frozen_until IS NOT NULL AND frozen_from>=first_day
   AND frozen_until-frozen_from BETWEEN 1 AND 31 AND frozen_until<=end_exclusive-(frozen_until-frozen_from))),
 ADD CHECK(purchased_days BETWEEN 1 AND 365),
 ADD CHECK((plan_id IS NULL AND plan_version='pilot-week-v1' AND purchased_days=7)
  OR (plan_id IS NOT NULL AND plan_version=plan_id::text));
CREATE POLICY pristine_admission ON fixed_membership AS RESTRICTIVE FOR INSERT TO lefyi_app
 WITH CHECK(frozen_from IS NULL AND frozen_until IS NULL);
ALTER TABLE reservation DROP CONSTRAINT membership_status,
 ADD CONSTRAINT membership_status CHECK(membership_id IS NULL OR status='reserved' OR
 (status='blocked' AND maintenance_reason IS NULL AND expires_at IS NULL));

CREATE TABLE freeze_rule(
 organization_id uuid NOT NULL, branch_id uuid NOT NULL, version int NOT NULL CHECK(version>0),
 max_days int NOT NULL CHECK(max_days BETWEEN 0 AND 31),
 notice int NOT NULL CHECK(notice BETWEEN 1 AND 90),
 min_term int NOT NULL CHECK(min_term BETWEEN 1 AND 365),
 actor text NOT NULL, created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(branch_id,version), FOREIGN KEY(actor,organization_id,branch_id) REFERENCES branch_access
);
CREATE TABLE member_change(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 organization_id uuid NOT NULL,branch_id uuid NOT NULL,student_id uuid NOT NULL,membership_id uuid NOT NULL,
 kind text NOT NULL CHECK(kind IN ('freeze','transfer')),
 requester text NOT NULL, reason text NOT NULL CHECK(length(btrim(reason)) BETWEEN 1 AND 120),
 requested_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 old_label text NOT NULL,target_label text,old_end date NOT NULL,
 starts_on date,until_day date,rule_version int NOT NULL,
 state text NOT NULL DEFAULT 'pending' CHECK(state IN ('pending','approved','declined','withdrawn')),
 decided_by text,decided_at timestamptz,
 CHECK((state='pending')=(decided_at IS NULL) AND (decided_by IS NULL)=(decided_at IS NULL)),
 CHECK((kind='transfer' AND target_label IS NOT NULL AND starts_on IS NULL AND until_day IS NULL)
 OR (kind='freeze' AND target_label IS NULL AND starts_on IS NOT NULL AND until_day>starts_on)),
 FOREIGN KEY(organization_id,branch_id,membership_id,student_id) REFERENCES fixed_membership(organization_id,branch_id,id,student_id),
 FOREIGN KEY(requester,organization_id,branch_id) REFERENCES branch_access,
 FOREIGN KEY(decided_by,organization_id,branch_id) REFERENCES branch_access
);
CREATE UNIQUE INDEX one_change ON member_change(membership_id) WHERE state='pending';
CREATE INDEX member_change_history ON member_change(membership_id,requested_at DESC);
CREATE TABLE change_event(
 actor text NOT NULL,nonce uuid NOT NULL,term uuid NOT NULL REFERENCES fixed_membership,
 payload jsonb NOT NULL,result jsonb NOT NULL,created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(actor,nonce)
);
ALTER TABLE freeze_rule ENABLE ROW LEVEL SECURITY;
ALTER TABLE member_change ENABLE ROW LEVEL SECURITY;
ALTER TABLE change_event ENABLE ROW LEVEL SECURITY;
CREATE POLICY change_queue ON member_change FOR SELECT TO lefyi_app USING(
 EXISTS(SELECT FROM branch_access a WHERE a.branch_id=member_change.branch_id AND a.role='owner')
);
GRANT SELECT(id,branch_id,membership_id,student_id,kind,requested_at,state) ON member_change TO lefyi_app;
CREATE INDEX branch_change_queue ON member_change(branch_id,requested_at,id) WHERE state='pending';

CREATE FUNCTION membership_changes(scope uuid,profile uuid,term uuid,nonce_id uuid,body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE who text:=current_setting('app.principal',true); access_role text; linked text; m public.fixed_membership;
 op text:=body->>'action'; prior public.change_event; req public.member_change; cfg public.freeze_rule;
 result jsonb; today date; first_date date; last_date date; extra integer; new_seat uuid;
 n integer; at_time timestamptz; reserved_ids uuid[];
BEGIN
 PERFORM pg_advisory_xact_lock_shared(hashtextextended(scope::text,0));
 SELECT a.role,p.linked_principal INTO access_role,linked FROM public.student_profile p JOIN public.branch_access a
 ON a.branch_id=p.branch_id AND a.organization_id=p.organization_id
 WHERE p.id=profile AND p.branch_id=scope AND NOT p.archived AND a.principal=who AND a.revoked_at IS NULL
 AND (a.role='owner' OR (a.role='student' AND p.linked_principal=who))
 FOR UPDATE OF p FOR SHARE OF a;
 IF NOT FOUND THEN RETURN '{"error":"denied"}'; END IF;
 SELECT * INTO m FROM public.fixed_membership WHERE id=term AND branch_id=scope AND student_id=profile FOR UPDATE;
 IF NOT FOUND OR m.seat_id IS NULL THEN RETURN '{"error":"missing"}'; END IF;
 IF op='policy' THEN PERFORM pg_advisory_xact_lock(hashtextextended(scope::text,43)); END IF;
 SELECT * INTO cfg FROM public.freeze_rule WHERE branch_id=scope ORDER BY version DESC LIMIT 1;
 IF NOT FOUND THEN cfg.version:=0; cfg.max_days:=7; cfg.notice:=1; cfg.min_term:=3; END IF;
 IF body IS NULL THEN
  RETURN jsonb_build_object('policy',jsonb_build_object('version',cfg.version,'maxDays',cfg.max_days,'notice',cfg.notice,'minTerm',cfg.min_term),
   'seat',m.seat_label,'endExclusive',m.end_exclusive,'items',coalesce((SELECT jsonb_agg(t) FROM (
    SELECT id,kind,state,reason,old_label AS "fromSeat",target_label AS "toSeat",old_end AS "oldEnd",
    starts_on AS start,until_day-1 AS finish,old_end+(until_day-starts_on) AS "newEnd",requester=who AS mine,
    to_char(requested_at AT TIME ZONE m.zone,'YYYY-MM-DD HH24:MI') AS requested
    FROM public.member_change WHERE membership_id=term ORDER BY requested_at DESC,id LIMIT 25)t),'[]'::jsonb));
 END IF;
 IF nonce_id IS NULL OR (access_role<>'owner' AND op IN ('approve','decline','policy')) THEN RETURN '{"error":"denied"}'; END IF;
 SELECT * INTO prior FROM public.change_event WHERE actor=who AND nonce=nonce_id;
 IF FOUND THEN
  IF prior.term=term AND prior.payload=body THEN RETURN prior.result; END IF;
  RETURN '{"error":"conflict"}';
 END IF;
 today:=(clock_timestamp() AT TIME ZONE m.zone)::date;
 IF op='policy' THEN
  IF (body->>'version')::int IS DISTINCT FROM cfg.version THEN RETURN '{"error":"conflict"}'; END IF;
  INSERT INTO public.freeze_rule(organization_id,branch_id,version,max_days,notice,min_term,actor)
  VALUES(m.organization_id,scope,cfg.version+1,(body->>'maxDays')::int,(body->>'notice')::int,(body->>'minTerm')::int,who);
  result:=jsonb_build_object('state','saved','version',cfg.version+1);
 ELSE
  IF op IN ('freeze','transfer') THEN
   IF body->>'seat' IS DISTINCT FROM m.seat_label OR (body->>'endExclusive')::date IS DISTINCT FROM m.end_exclusive
    OR (body->>'version')::int IS DISTINCT FROM cfg.version THEN RETURN '{"error":"conflict"}'; END IF;
   INSERT INTO public.member_change(organization_id,branch_id,student_id,membership_id,kind,requester,reason,old_label,target_label,old_end,starts_on,until_day,rule_version)
   VALUES(m.organization_id,scope,profile,term,op,who,body->>'reason',m.seat_label,body->>'target',m.end_exclusive,
   (body->>'start')::date,(body->>'finish')::date+1,cfg.version) RETURNING * INTO req;
  ELSE
   SELECT * INTO req FROM public.member_change WHERE id=(body->>'id')::uuid AND membership_id=term AND state='pending' FOR UPDATE;
   IF NOT FOUND THEN RETURN '{"error":"conflict"}'; END IF;
   IF op='withdraw' AND req.requester<>who THEN RETURN '{"error":"denied"}'; END IF;
   IF op NOT IN ('withdraw','approve','decline') THEN RETURN '{"error":"conflict"}'; END IF;
  END IF;
  IF op IN ('freeze','transfer','approve') THEN
   IF m.seat_label<>req.old_label OR m.end_exclusive<>req.old_end OR (req.requester<>who AND req.requester IS DISTINCT FROM linked AND NOT EXISTS(
    SELECT FROM public.branch_access WHERE branch_id=scope AND principal=req.requester AND role='owner' AND revoked_at IS NULL))
    OR EXISTS(SELECT FROM public.renewal_request WHERE membership_id=term AND state='pending')
    OR EXISTS(SELECT FROM public.sandbox_order WHERE renewal_source=term AND state IN ('pending','review'))
    OR EXISTS(SELECT FROM public.fixed_membership WHERE renews=term)
    OR NOT EXISTS(SELECT FROM public.reservation WHERE membership_id=term AND starts>clock_timestamp() AND status='reserved')
    THEN RAISE EXCEPTION 'Term not eligible' USING ERRCODE='P0043'; END IF;
   IF req.kind='freeze' THEN
    first_date:=req.starts_on; last_date:=req.until_day; extra:=last_date-first_date;
    IF m.frozen_from IS NOT NULL OR cfg.version<>req.rule_version OR extra NOT BETWEEN 1 AND cfg.max_days
     OR m.purchased_days<cfg.min_term OR first_date<greatest(today+cfg.notice,m.first_day) OR last_date>m.end_exclusive
     OR m.end_exclusive+extra>today+366 OR EXISTS(SELECT FROM public.branch_closure WHERE branch_id=scope AND removed_at IS NULL
       AND ((closed_on>=first_date AND closed_on<last_date+(m.closes<m.opens AND m.closes<>'00:00')::int)
        OR (closed_on>=m.end_exclusive AND closed_on<m.end_exclusive+extra+(m.closes<m.opens AND m.closes<>'00:00')::int)))
     THEN RAISE EXCEPTION 'Unavailable freeze' USING ERRCODE='P0043'; END IF;
    IF op='approve' THEN
     UPDATE public.reservation SET status='expired',updated_at=now() WHERE seat_id=m.seat_id AND status='hold' AND expires_at<=clock_timestamp();
     UPDATE public.fixed_membership SET frozen_from=first_date,frozen_until=last_date,end_exclusive=m.end_exclusive+extra WHERE id=term;
     INSERT INTO public.reservation(organization_id,branch_id,seat_id,actor,request_key,starts,ends,status,expires_at,membership_id)
      SELECT m.organization_id,scope,m.seat_id,who,gen_random_uuid(),(m.end_exclusive+i+m.opens) AT TIME ZONE m.zone,
       (m.end_exclusive+i+(m.closes<m.opens)::int+m.closes) AT TIME ZONE m.zone,'reserved',NULL,term
       FROM generate_series(0,extra-1) i ORDER BY i;
     UPDATE public.reservation SET status='blocked',updated_at=now() WHERE membership_id=term AND status='reserved'
      AND (starts AT TIME ZONE m.zone)::date>=first_date AND (starts AT TIME ZONE m.zone)::date<last_date;
     GET DIAGNOSTICS n=ROW_COUNT;
     IF n<>extra THEN RAISE EXCEPTION 'Incomplete freeze' USING ERRCODE='P0043'; END IF;
    END IF;
   ELSE
    SELECT id INTO new_seat FROM public.seat WHERE branch_id=scope AND label=req.target_label;
    IF NOT FOUND OR new_seat=m.seat_id THEN RAISE EXCEPTION 'Invalid transfer' USING ERRCODE='P0043'; END IF;
    IF op='approve' THEN
     at_time:=clock_timestamp();
     IF EXISTS(SELECT FROM public.attendance_session WHERE student_id=profile AND checked_out IS NULL)
      OR EXISTS(SELECT FROM public.reservation WHERE membership_id=term AND starts<=at_time AND ends>at_time)
      THEN RETURN '{"error":"conflict"}'; END IF;
     UPDATE public.reservation SET status='expired',updated_at=now() WHERE seat_id=new_seat AND status='hold' AND expires_at<=at_time;
     -- Claim all target ranges before moving the original rows. These holds
     -- never leave the transaction and arbitrate with concurrent bookings.
     WITH claimed AS (
      INSERT INTO public.reservation(organization_id,branch_id,seat_id,actor,request_key,starts,ends)
      SELECT organization_id,branch_id,new_seat,who,gen_random_uuid(),starts,ends
      FROM public.reservation WHERE membership_id=term AND starts>at_time AND status IN ('reserved','blocked')
      ORDER BY starts RETURNING id
     ) SELECT array_agg(id) INTO reserved_ids FROM claimed;
     UPDATE public.reservation SET status='released',released_at=clock_timestamp(),released_by=who WHERE id=ANY(reserved_ids);
     UPDATE public.fixed_membership SET seat_id=new_seat,seat_label=req.target_label WHERE id=term;
     UPDATE public.reservation SET seat_id=new_seat,updated_at=at_time WHERE membership_id=term AND starts>at_time AND status IN ('reserved','blocked');
     GET DIAGNOSTICS n=ROW_COUNT;
     IF n=0 OR n<>cardinality(reserved_ids) THEN RAISE EXCEPTION 'No future sessions' USING ERRCODE='P0043'; END IF;
    END IF;
   END IF;
  END IF;
  IF op IN ('withdraw','decline','approve') THEN
   UPDATE public.member_change SET state=CASE op WHEN 'approve' THEN 'approved' WHEN 'withdraw' THEN 'withdrawn' ELSE 'declined' END,
    decided_by=who,decided_at=clock_timestamp() WHERE id=req.id RETURNING * INTO req;
  END IF;
  result:=jsonb_build_object('id',req.id,'state',req.state);
 END IF;
 INSERT INTO public.change_event VALUES(who,nonce_id,term,body,result,clock_timestamp());
 RETURN result;
EXCEPTION WHEN exclusion_violation OR unique_violation OR check_violation OR SQLSTATE 'P0043' THEN RETURN '{"error":"conflict"}';
END $$;
REVOKE ALL ON FUNCTION membership_changes(uuid,uuid,uuid,uuid,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION membership_changes(uuid,uuid,uuid,uuid,jsonb) TO lefyi_app;

-- Renewal always buys the original number of sessions after the new end date.
CREATE OR REPLACE FUNCTION check_renewal() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
 SET search_path=pg_catalog,pg_temp AS $$
DECLARE original public.fixed_membership%ROWTYPE;
BEGIN
 SELECT * INTO original FROM public.fixed_membership m
 WHERE m.id=NEW.renews AND m.organization_id=NEW.organization_id
 AND m.branch_id=NEW.branch_id AND m.student_id=NEW.student_id
 AND m.seat_id IS NOT DISTINCT FROM NEW.seat_id
 AND m.plan_version=NEW.plan_version AND m.price_paise=NEW.price_paise
 AND m.opens=NEW.opens AND m.closes=NEW.closes
 AND m.end_exclusive=NEW.first_day AND m.purchased_days=NEW.end_exclusive-NEW.first_day
 FOR UPDATE;
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF original.price_paise<>(SELECT coalesce(sum(amount),0) FROM public.hall_cash WHERE membership_id=original.id)
 THEN RETURN NULL; END IF;
 RETURN NEW;
END $$;
CREATE OR REPLACE FUNCTION offer_renewal(scope uuid,profile uuid,source uuid,nonce uuid,trace uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 caller text:=current_setting('app.principal',true);
 bill public.fixed_membership%ROWTYPE;
 payer text;
 prior public.sandbox_order%ROWTYPE;
 target uuid;
BEGIN
 PERFORM pg_advisory_xact_lock_shared(hashtextextended(scope::text,0));
 SELECT p.linked_principal INTO payer FROM public.student_profile p JOIN public.branch_access a ON a.branch_id=p.branch_id
 WHERE p.id=profile AND p.branch_id=scope AND NOT p.archived AND a.principal=caller AND a.role='owner'
 AND a.revoked_at IS NULL FOR UPDATE OF p FOR SHARE OF a;
 IF payer IS NULL THEN RETURN NULL; END IF;
 SELECT * INTO prior FROM public.sandbox_order WHERE offered_by=caller AND offer_key=nonce;
 IF FOUND THEN
   IF prior.renewal_source=source AND prior.student_id=profile THEN RETURN prior.id; END IF;
   RETURN NULL;
 END IF;
 SELECT m.* INTO bill FROM public.fixed_membership m
 JOIN public.renewal_request r ON r.membership_id=m.id
 JOIN public.branch_access a ON a.branch_id=m.branch_id AND a.principal=payer
 JOIN public.branch b ON b.id=m.branch_id
 JOIN public.shift_plan s ON s.id=m.plan_id AND s.branch_version=b.version
 WHERE m.id=source AND m.student_id=profile AND m.branch_id=scope AND m.price_paise>0
 AND r.state='pending' AND r.requester=payer AND a.role='student' AND a.revoked_at IS NULL
 AND m.end_exclusive>(now() AT TIME ZONE m.zone)::date
 AND m.end_exclusive+(m.purchased_days)<=(now() AT TIME ZONE m.zone)::date+366
 FOR UPDATE OF m FOR SHARE OF a;
 IF NOT FOUND OR bill.price_paise<>(SELECT coalesce(sum(amount),0) FROM public.hall_cash WHERE membership_id=source)
 OR EXISTS(SELECT FROM public.fixed_membership WHERE student_id=profile AND first_day>=bill.end_exclusive)
 OR EXISTS(SELECT FROM public.branch_closure WHERE branch_id=scope AND removed_at IS NULL
   AND closed_on>=bill.end_exclusive AND closed_on<bill.end_exclusive+(bill.purchased_days)+(bill.closes<bill.opens AND bill.closes<>time '00:00')::int)
 OR EXISTS(SELECT FROM public.reservation r CROSS JOIN generate_series(0,bill.purchased_days-1) dates(i)
   WHERE r.seat_id=bill.seat_id AND (r.status IN ('reserved','blocked') OR (r.status='hold' AND r.expires_at>clock_timestamp()))
   AND tstzrange(r.starts,r.ends,'[)') && tstzrange((bill.end_exclusive+i+bill.opens) AT TIME ZONE bill.zone,
   (bill.end_exclusive+i+(bill.closes<bill.opens)::int+bill.closes) AT TIME ZONE bill.zone,'[)'))
 THEN RETURN NULL; END IF;
 INSERT INTO public.sandbox_order(organization_id,branch_id,membership_id,student_id,actor,request_key,request_id,amount,renewal_source,offered_by,offer_key)
 VALUES(bill.organization_id,scope,source,profile,payer,gen_random_uuid(),trace,bill.price_paise,source,caller,nonce)
 ON CONFLICT DO NOTHING RETURNING id INTO target;
 RETURN target;
END $$;
CREATE OR REPLACE FUNCTION sandbox_apply(event uuid,data jsonb) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 item public.sandbox_order%ROWTYPE;
 bill public.fixed_membership%ROWTYPE;
 prior public.sandbox_event%ROWTYPE;
 next_id uuid;
 duration int;
 allocated int;
 result_code text;
BEGIN
 SELECT * INTO item FROM public.sandbox_order WHERE id=(data->>'order')::uuid;
 IF item.renewal_source IS NULL THEN RETURN public.apply_invoice_payment(event,data); END IF;
 PERFORM pg_advisory_xact_lock_shared(hashtextextended(item.branch_id::text,0));
 PERFORM 1 FROM public.student_profile WHERE id=item.student_id FOR UPDATE;
 SELECT * INTO bill FROM public.fixed_membership WHERE id=item.renewal_source FOR UPDATE;
 SELECT * INTO item FROM public.sandbox_order WHERE id=item.id FOR UPDATE;
 PERFORM pg_advisory_xact_lock(hashtextextended(event::text,23));
 SELECT * INTO prior FROM public.sandbox_event WHERE event_id=event;
 IF FOUND THEN
   IF prior.payload<>data THEN RETURN 'conflict'; END IF;
   RETURN prior.result;
 END IF;
 IF item.outcome IS DISTINCT FROM 'captured' OR item.state<>'pending' OR
 data<>jsonb_build_object('order',item.id,'account',item.organization_id,'amount',item.amount,
 'currency','INR','payment',item.payment_id,'outcome',item.outcome)
 THEN RETURN public.apply_invoice_payment(event,data); END IF;
 duration:=bill.purchased_days;
 BEGIN
   PERFORM 1 FROM public.renewal_request r JOIN public.student_profile p ON p.id=r.student_id
   JOIN public.branch_access a ON a.branch_id=r.branch_id AND a.principal=item.actor
   JOIN public.branch_access o ON o.branch_id=r.branch_id AND o.principal=item.offered_by
   JOIN public.branch b ON b.id=r.branch_id
   JOIN public.shift_plan s ON s.id=bill.plan_id AND s.branch_version=b.version
   WHERE r.membership_id=bill.id AND r.state='pending' AND r.requester=item.actor
   AND NOT p.archived AND p.linked_principal=item.actor
   AND a.role='student' AND a.revoked_at IS NULL AND o.role='owner' AND o.revoked_at IS NULL
   FOR SHARE OF a,o;
   IF NOT FOUND OR bill.end_exclusive<=(clock_timestamp() AT TIME ZONE bill.zone)::date
   OR item.amount<>bill.price_paise OR EXISTS(SELECT FROM public.fixed_membership
    WHERE student_id=bill.student_id AND first_day>=bill.end_exclusive)
   OR EXISTS(SELECT FROM public.branch_closure WHERE branch_id=bill.branch_id AND removed_at IS NULL
     AND closed_on>=bill.end_exclusive AND closed_on<bill.end_exclusive+duration+(bill.closes<bill.opens AND bill.closes<>time '00:00')::int)
   THEN RAISE EXCEPTION 'Renewal unavailable' USING ERRCODE='P0033'; END IF;
   INSERT INTO public.fixed_membership(organization_id,branch_id,student_id,seat_id,seat_label,plan_version,price_paise,
    first_day,end_exclusive,opens,closes,zone,actor,request_key,request_id,plan_id,plan_name,renews)
   VALUES(bill.organization_id,bill.branch_id,bill.student_id,bill.seat_id,bill.seat_label,bill.plan_version,bill.price_paise,
    bill.end_exclusive,bill.end_exclusive+duration,bill.opens,bill.closes,bill.zone,item.offered_by,gen_random_uuid(),
    item.request_id,bill.plan_id,bill.plan_name,bill.id)
   ON CONFLICT DO NOTHING RETURNING id INTO next_id;
   IF next_id IS NULL THEN RAISE EXCEPTION 'Term conflict' USING ERRCODE='P0033'; END IF;
   IF bill.seat_id IS NOT NULL THEN
     UPDATE public.reservation SET status='expired',updated_at=now()
     WHERE seat_id=bill.seat_id AND status='hold' AND expires_at<=clock_timestamp();
     INSERT INTO public.reservation(organization_id,branch_id,seat_id,actor,request_key,starts,ends,status,expires_at,membership_id)
     SELECT bill.organization_id,bill.branch_id,bill.seat_id,item.offered_by,gen_random_uuid(),
       (bill.end_exclusive+i+bill.opens) AT TIME ZONE bill.zone,
       (bill.end_exclusive+i+(bill.closes<bill.opens)::int+bill.closes) AT TIME ZONE bill.zone,
       'reserved',NULL,next_id FROM generate_series(0,duration-1) AS dates(i) ORDER BY i ON CONFLICT DO NOTHING;
     GET DIAGNOSTICS allocated=ROW_COUNT;
     IF allocated<>duration THEN RAISE EXCEPTION 'Seat conflict' USING ERRCODE='P0033'; END IF;
   END IF;
   UPDATE public.sandbox_order SET membership_id=next_id WHERE id=item.id;
   result_code:=public.apply_invoice_payment(event,data);
   IF result_code<>'captured' THEN RAISE EXCEPTION 'Capture conflict' USING ERRCODE='P0033'; END IF;
   RETURN result_code;
 EXCEPTION WHEN SQLSTATE 'P0033' THEN
   UPDATE public.sandbox_order SET state='review' WHERE id=item.id;
   INSERT INTO public.sandbox_event(event_id,order_id,payload,result) VALUES(event,item.id,data,'review');
   RETURN 'review';
 END;
END $$;
COMMIT;
