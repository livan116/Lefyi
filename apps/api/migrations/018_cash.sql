CREATE TABLE hall_cash (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 student_id uuid NOT NULL,
 membership_id uuid NOT NULL,
 actor text NOT NULL,
 request_key uuid NOT NULL,
 request_id uuid NOT NULL UNIQUE,
 amount integer NOT NULL CHECK(amount>0),
 balance_before integer NOT NULL CHECK(balance_before>=amount),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 FOREIGN KEY(organization_id,branch_id,membership_id,student_id)
 REFERENCES fixed_membership(organization_id,branch_id,id,student_id),
 FOREIGN KEY(actor,organization_id,branch_id) REFERENCES branch_access,
 UNIQUE(actor,request_key),
 UNIQUE(membership_id,balance_before)
);
ALTER TABLE hall_cash ENABLE ROW LEVEL SECURITY;
CREATE POLICY invoice_reader ON hall_cash FOR SELECT TO lefyi_app USING(
 EXISTS(SELECT FROM fixed_membership m WHERE m.id=membership_id)
);
GRANT SELECT(id,membership_id,amount,balance_before,recorded_at) ON hall_cash TO lefyi_app;

CREATE FUNCTION record_cash(scope uuid,profile uuid,invoice uuid,nonce uuid,trace uuid,paid integer,expected integer)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 caller text:=current_setting('app.principal',true);
 bill public.fixed_membership%ROWTYPE;
 prior public.hall_cash%ROWTYPE;
 receipt uuid;
BEGIN
 SELECT m.* INTO bill FROM public.fixed_membership m JOIN public.branch_access a
 ON a.branch_id=m.branch_id AND a.organization_id=m.organization_id
 WHERE m.id=invoice AND m.branch_id=scope AND m.student_id=profile AND m.price_paise>0
 AND a.principal=caller AND a.revoked_at IS NULL AND a.role IN ('owner','manager','staff')
 FOR UPDATE OF m FOR SHARE OF a;
 IF NOT FOUND THEN RETURN NULL; END IF;
 SELECT * INTO prior FROM public.hall_cash WHERE actor=caller AND request_key=nonce;
 IF FOUND THEN
   IF prior.membership_id=invoice AND prior.amount=paid AND prior.balance_before=expected THEN RETURN prior.id; END IF;
   RETURN NULL;
 END IF;
 IF paid<=0 OR paid>expected OR expected<>bill.price_paise-(SELECT coalesce(sum(amount),0) FROM public.hall_cash WHERE membership_id=invoice)
 THEN RETURN NULL; END IF;
 INSERT INTO public.hall_cash(organization_id,branch_id,student_id,membership_id,actor,request_key,request_id,amount,balance_before)
 VALUES(bill.organization_id,scope,profile,invoice,caller,nonce,trace,paid,expected)
 ON CONFLICT DO NOTHING RETURNING id INTO receipt;
 RETURN receipt;
END $$;
REVOKE ALL ON FUNCTION record_cash(uuid,uuid,uuid,uuid,uuid,integer,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION record_cash(uuid,uuid,uuid,uuid,uuid,integer,integer) TO lefyi_app;
