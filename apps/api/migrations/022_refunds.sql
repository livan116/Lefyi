-- A balance can recur after a refund. The membership lock serializes writes.
ALTER TABLE hall_cash
 DROP CONSTRAINT hall_cash_membership_id_balance_before_key,
 DROP CONSTRAINT hall_cash_amount_check,
 ADD COLUMN reverses uuid,
 ADD COLUMN refund_reason text,
 ADD COLUMN refundable_before integer,
 ADD UNIQUE(membership_id,id),
 ADD FOREIGN KEY(membership_id,reverses) REFERENCES hall_cash(membership_id,id),
 ADD CHECK(balance_before>=0 AND (
  (amount>0 AND reverses IS NULL AND refund_reason IS NULL AND refundable_before IS NULL)
  OR (amount<0 AND refundable_before IS NOT NULL AND refundable_before>=-amount AND reverses IS NOT NULL AND transfer_id IS NULL AND refund_reason IS NOT NULL
   AND refund_reason IN ('duplicate','wrong_amount','wrong_invoice'))));
CREATE INDEX refund_source ON hall_cash(reverses) WHERE reverses IS NOT NULL;
GRANT SELECT(reverses,refund_reason) ON hall_cash TO lefyi_app;

ALTER TABLE cash_close ADD COLUMN refunds bigint NOT NULL DEFAULT 0 CHECK(refunds>=0);
GRANT INSERT(refunds),SELECT(refunds) ON cash_close TO lefyi_app;
ALTER POLICY submit_close ON cash_close WITH CHECK (
 submitted_by=current_setting('app.principal',true) AND EXISTS(
 SELECT FROM branch_access a JOIN branch b ON b.id=a.branch_id
 WHERE a.branch_id=cash_close.branch_id AND a.role IN ('manager','staff') AND a.principal=submitted_by AND a.revoked_at IS NULL
 AND day<(statement_timestamp() AT TIME ZONE b.zone)::date
 AND (receipts,refunds)=(SELECT coalesce(sum(c.amount) FILTER(WHERE c.amount>0),0),
 coalesce(-sum(c.amount) FILTER(WHERE c.amount<0),0)
 FROM hall_cash c JOIN fixed_membership m ON m.id=c.membership_id
 WHERE m.branch_id=b.id AND c.transfer_id IS NULL AND (c.recorded_at AT TIME ZONE b.zone)::date=cash_close.day))
);

CREATE FUNCTION refund_cash(scope uuid,profile uuid,invoice uuid,source_id uuid,nonce uuid,trace uuid,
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
 AND c.transfer_id IS NULL AND c.amount>0;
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
