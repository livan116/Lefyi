CREATE TABLE sandbox_order (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 membership_id uuid NOT NULL,
 student_id uuid NOT NULL,
 actor text NOT NULL,
 request_key uuid NOT NULL,
 request_id uuid NOT NULL UNIQUE,
 amount integer NOT NULL CHECK(amount>0),
 state text NOT NULL DEFAULT 'pending' CHECK(state IN ('pending','captured','failed','review')),
 payment_id uuid NOT NULL UNIQUE DEFAULT gen_random_uuid(),
 outcome text CHECK(outcome IN ('captured','failed')),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(actor,request_key),
 UNIQUE(membership_id,id),
 FOREIGN KEY(organization_id,branch_id,membership_id,student_id) REFERENCES fixed_membership(organization_id,branch_id,id,student_id),
 FOREIGN KEY(actor,organization_id,branch_id) REFERENCES branch_access
);
CREATE UNIQUE INDEX sandbox_open ON sandbox_order(membership_id) WHERE state IN ('pending','review');
CREATE TABLE sandbox_event (
 event_id uuid PRIMARY KEY,
 order_id uuid NOT NULL REFERENCES sandbox_order,
 payload jsonb NOT NULL,
 received_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 result text NOT NULL CHECK(result IN ('captured','failed','review','mismatch','duplicate'))
);
ALTER TABLE sandbox_event ENABLE ROW LEVEL SECURITY;
ALTER TABLE sandbox_order ENABLE ROW LEVEL SECURITY;
CREATE POLICY scoped_orders ON sandbox_order FOR SELECT TO lefyi_app USING(
 EXISTS(SELECT FROM fixed_membership m WHERE m.id=membership_id)
);
GRANT SELECT(id,membership_id,amount,state,created_at,actor,outcome) ON sandbox_order TO lefyi_app;
ALTER TABLE hall_cash ADD COLUMN online_id uuid UNIQUE,
 ADD FOREIGN KEY(membership_id,online_id) REFERENCES sandbox_order(membership_id,id),
 ADD CHECK(online_id IS NULL OR (amount>0 AND transfer_id IS NULL));
GRANT SELECT(online_id) ON hall_cash TO lefyi_app;

-- Derive both price and account from the locked membership. Only the local
-- simulator can supply a provider outcome. An outcome alone never credits dues.
CREATE FUNCTION sandbox_checkout(scope uuid,profile uuid,invoice uuid,nonce uuid,trace uuid,target uuid,choice text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 caller text:=current_setting('app.principal',true);
 bill public.fixed_membership%ROWTYPE;
 item public.sandbox_order%ROWTYPE;
 due integer;
BEGIN
 SELECT m.* INTO bill FROM public.fixed_membership m JOIN public.branch_access a
 ON a.branch_id=m.branch_id AND a.organization_id=m.organization_id
 JOIN public.student_profile p ON p.id=m.student_id
 WHERE m.id=invoice AND m.branch_id=scope AND m.student_id=profile
 AND a.principal=caller AND a.revoked_at IS NULL AND (a.role='owner' OR (a.role='student' AND p.linked_principal=caller))
 FOR UPDATE OF m FOR SHARE OF a;
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF target IS NULL THEN
   SELECT * INTO item FROM public.sandbox_order WHERE actor=caller AND request_key=nonce;
   IF FOUND THEN
     IF item.membership_id<>invoice THEN RETURN NULL; END IF;
   ELSE
     SELECT bill.price_paise-coalesce(sum(amount),0) INTO due FROM public.hall_cash WHERE membership_id=invoice;
     IF due<=0 THEN RETURN NULL; END IF;
     INSERT INTO public.sandbox_order(organization_id,branch_id,membership_id,student_id,actor,request_key,request_id,amount)
     VALUES(bill.organization_id,scope,invoice,profile,caller,nonce,trace,due)
     ON CONFLICT DO NOTHING RETURNING * INTO item;
     IF NOT FOUND THEN RETURN NULL; END IF;
   END IF;
 ELSE
   SELECT * INTO item FROM public.sandbox_order WHERE id=target AND membership_id=invoice FOR UPDATE;
   IF NOT FOUND THEN RETURN NULL; END IF;
   IF choice IS NOT NULL THEN
     IF item.actor<>caller OR (item.outcome IS NOT NULL AND item.outcome<>choice) THEN RETURN NULL; END IF;
     UPDATE public.sandbox_order SET outcome=choice WHERE id=target AND outcome IS NULL RETURNING * INTO item;
     IF NOT FOUND THEN SELECT * INTO item FROM public.sandbox_order WHERE id=target; END IF;
   END IF;
 END IF;
 RETURN jsonb_build_object('order',item.id,'account',item.organization_id,'amount',item.amount,'currency','INR',
   'payment',item.payment_id,'outcome',item.outcome,'state',item.state);
END $$;

CREATE FUNCTION sandbox_apply(event uuid,data jsonb)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 item public.sandbox_order%ROWTYPE;
 bill public.fixed_membership%ROWTYPE;
 existing public.sandbox_event%ROWTYPE;
 result_code text;
 due integer;
BEGIN
 SELECT m.* INTO bill FROM public.fixed_membership m JOIN public.sandbox_order o ON o.membership_id=m.id
 WHERE o.id=(data->>'order')::uuid FOR UPDATE OF m;
 IF NOT FOUND THEN RETURN 'unknown'; END IF;
 SELECT * INTO item FROM public.sandbox_order WHERE id=(data->>'order')::uuid FOR UPDATE;
 PERFORM pg_advisory_xact_lock(hashtextextended(event::text,23));
 SELECT * INTO existing FROM public.sandbox_event WHERE event_id=event;
 IF FOUND THEN
   IF existing.payload<>data THEN RETURN 'conflict'; END IF;
   RETURN existing.result;
 END IF;
 IF item.outcome IS NULL OR data<>jsonb_build_object('order',item.id,'account',item.organization_id,'amount',item.amount,
   'currency','INR','payment',item.payment_id,'outcome',item.outcome) THEN
   result_code:='mismatch';
 ELSIF item.state<>'pending' THEN result_code:='duplicate';
 ELSIF item.outcome='failed' THEN result_code:='failed';
 ELSE
   SELECT bill.price_paise-coalesce(sum(amount),0) INTO due FROM public.hall_cash WHERE membership_id=item.membership_id;
   IF due<>item.amount THEN result_code:='review';
   ELSE
     INSERT INTO public.hall_cash(organization_id,branch_id,student_id,membership_id,actor,request_key,request_id,amount,balance_before,online_id)
     VALUES(item.organization_id,item.branch_id,item.student_id,item.membership_id,item.actor,gen_random_uuid(),item.request_id,item.amount,due,item.id);
     result_code:='captured';
   END IF;
 END IF;
 IF result_code IN ('review','captured','failed') THEN
   UPDATE public.sandbox_order SET state=result_code WHERE id=item.id;
 END IF;
 INSERT INTO public.sandbox_event(event_id,order_id,payload,result) VALUES(event,item.id,data,result_code);
 RETURN result_code;
END $$;
REVOKE ALL ON FUNCTION sandbox_checkout(uuid,uuid,uuid,uuid,uuid,uuid,text),sandbox_apply(uuid,jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION sandbox_checkout(uuid,uuid,uuid,uuid,uuid,uuid,text),sandbox_apply(uuid,jsonb) TO lefyi_app;

ALTER POLICY submit_close ON cash_close WITH CHECK (
 submitted_by=current_setting('app.principal',true) AND EXISTS(
 SELECT FROM branch_access a JOIN branch b ON b.id=a.branch_id
 WHERE a.branch_id=cash_close.branch_id AND a.role IN ('manager','staff') AND a.principal=submitted_by AND a.revoked_at IS NULL
 AND day<(statement_timestamp() AT TIME ZONE b.zone)::date
 AND (receipts,refunds)=(SELECT coalesce(sum(c.amount) FILTER(WHERE c.amount>0),0),
 coalesce(-sum(c.amount) FILTER(WHERE c.amount<0),0)
 FROM hall_cash c JOIN fixed_membership m ON m.id=c.membership_id
 WHERE m.branch_id=b.id AND c.transfer_id IS NULL AND c.online_id IS NULL AND (c.recorded_at AT TIME ZONE b.zone)::date=cash_close.day))
);

CREATE OR REPLACE FUNCTION refund_cash(scope uuid,profile uuid,invoice uuid,source_id uuid,nonce uuid,trace uuid,
 returned integer,expected integer,reason text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 caller text:=current_setting('app.principal',true);
 bill public.fixed_membership%ROWTYPE;
 prior public.hall_cash%ROWTYPE;
 available integer;
 due integer;
 reversal uuid;
BEGIN
 PERFORM pg_advisory_xact_lock_shared(hashtextextended(scope::text,18));
 SELECT m.* INTO bill FROM public.fixed_membership m JOIN public.branch_access a
 ON a.branch_id=m.branch_id AND a.organization_id=m.organization_id
 WHERE m.id=invoice AND m.branch_id=scope AND m.student_id=profile
 AND a.principal=caller AND a.revoked_at IS NULL AND a.role='owner'
 FOR UPDATE OF m FOR SHARE OF a;
 IF NOT FOUND THEN RETURN NULL; END IF;
 SELECT * INTO prior FROM public.hall_cash WHERE actor=caller AND request_key=nonce;
 IF FOUND THEN
   IF prior.membership_id=invoice AND prior.reverses=source_id AND prior.amount=-returned
    AND prior.refund_reason=reason AND prior.refundable_before=expected THEN RETURN prior.id; END IF;
   RETURN NULL;
 END IF;
 SELECT c.amount+coalesce((SELECT sum(r.amount) FROM public.hall_cash r
   WHERE r.reverses=c.id),0)
 INTO available FROM public.hall_cash c WHERE c.id=source_id AND c.membership_id=invoice
 AND c.transfer_id IS NULL AND c.online_id IS NULL AND c.amount>0;
 IF NOT FOUND OR expected IS DISTINCT FROM available OR returned<=0 OR returned>available THEN RETURN NULL; END IF;
 SELECT bill.price_paise-coalesce(sum(amount),0) INTO due FROM public.hall_cash WHERE membership_id=invoice;
 INSERT INTO public.hall_cash(organization_id,branch_id,student_id,membership_id,actor,request_key,
 request_id,amount,balance_before,reverses,refund_reason,refundable_before)
 VALUES(bill.organization_id,scope,profile,invoice,caller,nonce,trace,-returned,due,source_id,reason,expected)
 ON CONFLICT DO NOTHING RETURNING id INTO reversal;
 RETURN reversal;
END $$;
REVOKE ALL ON FUNCTION refund_cash(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION refund_cash(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,text) TO lefyi_app;
