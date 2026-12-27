CREATE TABLE hall_transfer (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 membership_id uuid NOT NULL,
 student_id uuid NOT NULL,
 amount integer NOT NULL CHECK(amount BETWEEN 1 AND 99999999),
 reference text NOT NULL CHECK(reference ~ '^[0-9]{12}$'),
 reporter text NOT NULL,
 report_key uuid NOT NULL,
 report_trace uuid NOT NULL UNIQUE,
 reported_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 decision text CHECK(decision IN ('matched','rejected')),
 reviewer text,
 review_key uuid,
 review_trace uuid UNIQUE,
 reviewed_at timestamptz,
 UNIQUE(reporter,report_key), UNIQUE(reviewer,review_key),
 FOREIGN KEY(organization_id,branch_id,membership_id,student_id)
 REFERENCES fixed_membership(organization_id,branch_id,id,student_id),
 FOREIGN KEY(reporter,organization_id,branch_id) REFERENCES branch_access,
 FOREIGN KEY(reviewer,organization_id,branch_id) REFERENCES branch_access,
 CHECK ((decision IS NULL AND reviewer IS NULL AND review_key IS NULL AND review_trace IS NULL AND reviewed_at IS NULL)
 OR (decision IS NOT NULL AND reviewer IS NOT NULL AND reviewer<>reporter AND review_key IS NOT NULL AND review_trace IS NOT NULL AND reviewed_at IS NOT NULL))
);
CREATE UNIQUE INDEX transfer_reference ON hall_transfer(organization_id,reference) WHERE decision IS DISTINCT FROM 'rejected';
CREATE INDEX transfer_history ON hall_transfer(membership_id,reported_at);
ALTER TABLE hall_transfer ENABLE ROW LEVEL SECURITY;
CREATE POLICY transfer_reader ON hall_transfer FOR SELECT TO lefyi_app USING(
 EXISTS(SELECT FROM branch_access a WHERE a.branch_id=hall_transfer.branch_id AND a.role IN ('owner','staff','manager') AND a.revoked_at IS NULL)
);
GRANT SELECT(id,membership_id,amount,reference,reported_at,decision) ON hall_transfer TO lefyi_app;
-- Reuse the invoice's append-only receipt rows. NULL denotes a cash receipt.
ALTER TABLE hall_cash ADD COLUMN transfer_id uuid UNIQUE REFERENCES hall_transfer;
GRANT SELECT(transfer_id) ON hall_cash TO lefyi_app;
ALTER POLICY submit_close ON cash_close WITH CHECK (
 submitted_by=current_setting('app.principal',true) AND EXISTS(
 SELECT FROM branch_access a JOIN branch b ON b.id=a.branch_id
 WHERE a.branch_id=cash_close.branch_id AND a.role IN ('manager','staff') AND a.principal=submitted_by AND a.revoked_at IS NULL
 AND day<(statement_timestamp() AT TIME ZONE b.zone)::date
 AND receipts=(SELECT coalesce(sum(c.amount),0) FROM hall_cash c JOIN fixed_membership m ON m.id=c.membership_id
 WHERE m.branch_id=b.id AND c.transfer_id IS NULL AND (c.recorded_at AT TIME ZONE b.zone)::date=cash_close.day))
);

CREATE FUNCTION manual_upi(scope uuid,profile uuid,invoice uuid,nonce uuid,trace uuid,
 paid integer,ref text,target uuid,outcome text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 caller text:=current_setting('app.principal',true);
 bill public.fixed_membership%ROWTYPE;
 item public.hall_transfer%ROWTYPE;
 due integer;
BEGIN
 SELECT m.* INTO bill FROM public.fixed_membership m JOIN public.branch_access a
 ON a.branch_id=m.branch_id AND a.organization_id=m.organization_id
 WHERE m.id=invoice AND m.branch_id=scope AND m.student_id=profile AND m.price_paise>0
 AND a.principal=caller AND a.revoked_at IS NULL
 AND ((target IS NULL AND a.role IN ('manager','staff')) OR (target IS NOT NULL AND a.role='owner'))
 FOR UPDATE OF m FOR SHARE OF a;
 IF NOT FOUND THEN RETURN false; END IF;
 SELECT bill.price_paise-coalesce(sum(amount),0) INTO due FROM public.hall_cash WHERE membership_id=invoice;
 IF target IS NULL THEN
   SELECT * INTO item FROM public.hall_transfer WHERE reporter=caller AND report_key=nonce;
   IF FOUND THEN RETURN item.membership_id=invoice AND item.reference=ref AND item.amount=paid; END IF;
   IF paid>due OR paid<=0 THEN RETURN false; END IF;
   INSERT INTO public.hall_transfer(organization_id,branch_id,membership_id,student_id,amount,reference,reporter,report_key,report_trace)
   VALUES(bill.organization_id,scope,invoice,profile,paid,ref,caller,nonce,trace) ON CONFLICT DO NOTHING;
   RETURN FOUND;
 END IF;
 SELECT * INTO item FROM public.hall_transfer WHERE id=target AND membership_id=invoice FOR UPDATE;
 IF NOT FOUND OR item.reporter=caller THEN RETURN false; END IF;
 IF item.decision IS NOT NULL THEN
   RETURN item.decision=outcome AND item.review_key=nonce AND item.reviewer=caller;
 END IF;
 IF outcome='matched' THEN
   IF item.amount>due THEN RETURN false; END IF;
   INSERT INTO public.hall_cash(organization_id,branch_id,student_id,membership_id,actor,request_key,request_id,amount,balance_before,transfer_id)
   VALUES(bill.organization_id,scope,profile,invoice,caller,gen_random_uuid(),trace,item.amount,due,item.id);
 ELSIF outcome IS DISTINCT FROM 'rejected' THEN RETURN false;
 END IF;
 UPDATE public.hall_transfer SET decision=outcome,reviewer=caller,review_key=nonce,review_trace=trace,reviewed_at=clock_timestamp() WHERE id=target;
 RETURN true;
EXCEPTION WHEN unique_violation THEN RETURN false;
END $$;
REVOKE ALL ON FUNCTION manual_upi(uuid,uuid,uuid,uuid,uuid,integer,text,uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION manual_upi(uuid,uuid,uuid,uuid,uuid,integer,text,uuid,text) TO lefyi_app;
