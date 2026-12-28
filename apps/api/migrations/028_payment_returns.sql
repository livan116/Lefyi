-- The original positive payment retains the unique provider/transfer ID.
-- A null return_method on a negative entry denotes a cash refund.
ALTER TABLE hall_cash ADD COLUMN return_method text, ADD COLUMN return_reference text,
 ADD CHECK (CASE WHEN return_method IS NULL THEN return_reference IS NULL
    WHEN return_method='manual_upi' THEN amount<0 AND return_reference IS NOT NULL AND return_reference ~ '^[0-9]{12}$'
    WHEN return_method='sandbox' THEN amount<0 AND return_reference IS NULL
    ELSE false END);
CREATE UNIQUE INDEX upi_return_reference ON hall_cash(organization_id,return_reference) WHERE return_reference IS NOT NULL;
GRANT SELECT(return_method) ON hall_cash TO lefyi_app;

ALTER POLICY submit_close ON cash_close WITH CHECK (
 submitted_by=current_setting('app.principal',true) AND EXISTS(
 SELECT FROM branch_access a JOIN branch b ON b.id=a.branch_id
 WHERE a.branch_id=cash_close.branch_id AND a.role IN ('manager','staff') AND a.principal=submitted_by AND a.revoked_at IS NULL
 AND day<(statement_timestamp() AT TIME ZONE b.zone)::date
 AND (receipts,refunds)=(SELECT coalesce(sum(c.amount) FILTER(WHERE c.amount>0),0),
 coalesce(-sum(c.amount) FILTER(WHERE c.amount<0),0)
 FROM hall_cash c JOIN fixed_membership m ON m.id=c.membership_id
 WHERE m.branch_id=b.id AND c.transfer_id IS NULL AND c.online_id IS NULL AND c.return_method IS NULL AND (c.recorded_at AT TIME ZONE b.zone)::date=cash_close.day))
);

DROP FUNCTION refund_cash(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,text);
CREATE FUNCTION refund_receipt(scope uuid,profile uuid,invoice uuid,source_id uuid,nonce uuid,trace uuid,
 returned integer,expected integer,reason text,method text,ref text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 caller text:=current_setting('app.principal',true);
 bill public.fixed_membership%ROWTYPE;
 prior public.hall_cash%ROWTYPE;
 available integer;
 due integer;
 reversal uuid;
BEGIN
 IF method IS NULL OR method NOT IN ('cash','manual_upi','sandbox') OR
   (method='manual_upi' AND (ref IS NULL OR ref !~ '^[0-9]{12}$')) OR
   (method<>'manual_upi' AND ref IS NOT NULL) THEN RETURN NULL; END IF;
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
    AND coalesce(prior.return_method,'cash')=method AND prior.return_reference IS NOT DISTINCT FROM ref
    AND prior.refund_reason=reason AND prior.refundable_before=expected THEN RETURN prior.id; END IF;
   RETURN NULL;
 END IF;
 SELECT c.amount+coalesce((SELECT sum(r.amount) FROM public.hall_cash r
   WHERE r.reverses=c.id),0)
 INTO available FROM public.hall_cash c WHERE c.id=source_id AND c.membership_id=invoice
 AND c.amount>0 AND method=CASE WHEN c.transfer_id IS NOT NULL THEN 'manual_upi'
   WHEN c.online_id IS NOT NULL THEN 'sandbox' ELSE 'cash' END;
 IF NOT FOUND OR expected IS DISTINCT FROM available OR returned<=0 OR returned>available THEN RETURN NULL; END IF;
 SELECT bill.price_paise-coalesce(sum(amount),0) INTO due FROM public.hall_cash WHERE membership_id=invoice;
 INSERT INTO public.hall_cash(organization_id,branch_id,student_id,membership_id,actor,request_key,
 request_id,amount,balance_before,reverses,refund_reason,refundable_before,return_method,return_reference)
 VALUES(bill.organization_id,scope,profile,invoice,caller,nonce,trace,-returned,due,source_id,reason,expected,nullif(method,'cash'),ref)
 ON CONFLICT DO NOTHING RETURNING id INTO reversal;
 RETURN reversal;
END $$;
REVOKE ALL ON FUNCTION refund_receipt(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,text,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION refund_receipt(uuid,uuid,uuid,uuid,uuid,uuid,integer,integer,text,text,text) TO lefyi_app;

CREATE OR REPLACE FUNCTION collection_report(scope uuid, first_day date, last_day date)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
 WITH authorized AS (
   SELECT b.id,b.organization_id,b.zone FROM public.branch b
   JOIN public.branch_access a ON a.branch_id=b.id AND a.organization_id=b.organization_id
   WHERE b.id=scope AND a.principal=current_setting('app.principal',true)
    AND a.role='owner' AND a.revoked_at IS NULL
    AND last_day-first_day BETWEEN 0 AND 91
 ), entries AS (
   SELECT (c.recorded_at AT TIME ZONE b.zone)::date AS day,
     CASE WHEN c.online_id IS NOT NULL OR c.return_method='sandbox' THEN 'Online simulator'
       WHEN a.principal='demo:owner' THEN 'Owner'
       WHEN a.principal='demo:founder' THEN 'Founder'
       WHEN a.principal='demo:staff' THEN 'Staff'
       WHEN a.principal='demo:recruit' THEN 'Recruit'
       ELSE initcap(a.role)||' '||left(a.report_code::text,8) END AS label,
     CASE WHEN c.online_id IS NULL AND c.return_method IS DISTINCT FROM 'sandbox' THEN a.report_code END AS code,
     c.amount,c.transfer_id,c.online_id,c.return_method
   FROM authorized b JOIN public.hall_cash c ON c.branch_id=b.id AND c.organization_id=b.organization_id
   LEFT JOIN public.hall_transfer t ON t.id=c.transfer_id AND t.branch_id=c.branch_id
   JOIN public.branch_access a ON a.branch_id=c.branch_id AND a.organization_id=c.organization_id
     AND a.principal=coalesce(t.reporter,c.actor)
   WHERE c.recorded_at>=first_day::timestamp AT TIME ZONE b.zone
     AND c.recorded_at<(last_day+1)::timestamp AT TIME ZONE b.zone
 ), daily AS (
   SELECT day,label,code,count(*) AS entries,
     coalesce(sum(amount) FILTER(WHERE amount>0 AND transfer_id IS NULL AND online_id IS NULL),0) AS "cashPaise",
     coalesce(-sum(amount) FILTER(WHERE amount<0 AND return_method IS NULL),0) AS "returnedPaise",
     coalesce(sum(amount) FILTER(WHERE transfer_id IS NOT NULL OR return_method='manual_upi'),0) AS "manualPaise",
     coalesce(sum(amount) FILTER(WHERE online_id IS NOT NULL OR return_method='sandbox'),0) AS "simulatedPaise"
   FROM entries GROUP BY day,label,code
 )
 SELECT jsonb_build_object('zone',zone,'from',first_day,'to',last_day,
   'rows',coalesce((SELECT jsonb_agg(d ORDER BY day DESC,label,code) FROM daily d),'[]'::jsonb))
 FROM authorized
$$;
REVOKE ALL ON FUNCTION collection_report(uuid,date,date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION collection_report(uuid,date,date) TO lefyi_app;
