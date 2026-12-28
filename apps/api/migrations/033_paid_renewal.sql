-- The source remains the checkout anchor until a verified capture creates
-- the new invoice. Only the new invoice receives a ledger entry.
ALTER TABLE sandbox_order
 ADD COLUMN renewal_source uuid REFERENCES renewal_request(membership_id),
 ADD COLUMN offered_by text,
 ADD COLUMN offer_key uuid,
 ADD FOREIGN KEY (offered_by,organization_id,branch_id) REFERENCES branch_access,
 ADD UNIQUE (offered_by,offer_key),
 ADD CHECK ((renewal_source IS NULL AND offered_by IS NULL AND offer_key IS NULL)
 OR (renewal_source IS NOT NULL AND offered_by IS NOT NULL AND offer_key IS NOT NULL));
GRANT SELECT(renewal_source) ON sandbox_order TO lefyi_app;
CREATE INDEX renewal_orders ON sandbox_order(renewal_source,created_at DESC) WHERE renewal_source IS NOT NULL;

CREATE FUNCTION offer_renewal(scope uuid,profile uuid,source uuid,nonce uuid,trace uuid)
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
 AND m.end_exclusive+(m.end_exclusive-m.first_day)<=(now() AT TIME ZONE m.zone)::date+366
 FOR UPDATE OF m FOR SHARE OF a;
 IF NOT FOUND OR bill.price_paise<>(SELECT coalesce(sum(amount),0) FROM public.hall_cash WHERE membership_id=source)
 OR EXISTS(SELECT FROM public.fixed_membership WHERE student_id=profile AND first_day>=bill.end_exclusive)
 OR EXISTS(SELECT FROM public.branch_closure WHERE branch_id=scope AND removed_at IS NULL
   AND closed_on>=bill.end_exclusive AND closed_on<bill.end_exclusive+(bill.end_exclusive-bill.first_day)+(bill.closes<bill.opens AND bill.closes<>time '00:00')::int)
 OR EXISTS(SELECT FROM public.reservation r CROSS JOIN generate_series(0,bill.end_exclusive-bill.first_day-1) dates(i)
   WHERE r.seat_id=bill.seat_id AND (r.status IN ('reserved','blocked') OR (r.status='hold' AND r.expires_at>clock_timestamp()))
   AND tstzrange(r.starts,r.ends,'[)') && tstzrange((bill.end_exclusive+i+bill.opens) AT TIME ZONE bill.zone,
   (bill.end_exclusive+i+(bill.closes<bill.opens)::int+bill.closes) AT TIME ZONE bill.zone,'[)'))
 THEN RETURN NULL; END IF;
 INSERT INTO public.sandbox_order(organization_id,branch_id,membership_id,student_id,actor,request_key,request_id,amount,renewal_source,offered_by,offer_key)
 VALUES(bill.organization_id,scope,source,profile,payer,gen_random_uuid(),trace,bill.price_paise,source,caller,nonce)
 ON CONFLICT DO NOTHING RETURNING id INTO target;
 RETURN target;
END $$;

-- Keep the invoice-only implementation private. Reconciliation and signed
-- deliveries both use the dispatcher below.
ALTER FUNCTION sandbox_apply(uuid,jsonb) RENAME TO apply_invoice_payment;
REVOKE EXECUTE ON FUNCTION apply_invoice_payment(uuid,jsonb) FROM lefyi_app;

CREATE FUNCTION sandbox_apply(event uuid,data jsonb) RETURNS text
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
 duration:=bill.end_exclusive-bill.first_day;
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

-- Close undecided offers on withdrawal, rejection or owner credit.
CREATE FUNCTION close_renewal_offer() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 UPDATE public.sandbox_order SET outcome='failed',state='failed'
 WHERE renewal_source=NEW.membership_id AND state='pending' AND outcome IS NULL;
 RETURN NEW;
END $$;
CREATE TRIGGER close_offer AFTER UPDATE OF state ON renewal_request FOR EACH ROW
 WHEN (NEW.state<>'pending') EXECUTE FUNCTION close_renewal_offer();
REVOKE ALL ON FUNCTION offer_renewal(uuid,uuid,uuid,uuid,uuid),sandbox_apply(uuid,jsonb),close_renewal_offer() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION offer_renewal(uuid,uuid,uuid,uuid,uuid),sandbox_apply(uuid,jsonb) TO lefyi_app;
