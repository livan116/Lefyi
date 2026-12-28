CREATE TABLE reminder_preference (
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 recipient text NOT NULL,
 enabled boolean NOT NULL,
 changed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY (branch_id,recipient),
 FOREIGN KEY (recipient,organization_id,branch_id) REFERENCES branch_access
);
CREATE TABLE fee_reminder (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 student_id uuid NOT NULL,
 membership_id uuid NOT NULL,
 recipient text NOT NULL,
 sender text NOT NULL,
 request_key uuid NOT NULL,
 expected_paise int NOT NULL CHECK(expected_paise>0),
 day date NOT NULL,
 posted_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 read_at timestamptz,
 UNIQUE(branch_id,recipient,day),
 UNIQUE(sender,request_key),
 FOREIGN KEY (recipient,organization_id,branch_id) REFERENCES branch_access,
 FOREIGN KEY (sender,organization_id,branch_id) REFERENCES branch_access,
 FOREIGN KEY (organization_id,branch_id,membership_id,student_id)
   REFERENCES fixed_membership(organization_id,branch_id,id,student_id)
);
ALTER TABLE reminder_preference ENABLE ROW LEVEL SECURITY;
ALTER TABLE fee_reminder ENABLE ROW LEVEL SECURITY;
CREATE POLICY my_preferences ON reminder_preference TO lefyi_app USING (
 recipient=current_setting('app.principal',true) AND EXISTS (
 SELECT FROM branch_access a WHERE a.branch_id=reminder_preference.branch_id
 AND a.principal=recipient AND a.role='student' AND a.revoked_at IS NULL)
);
GRANT SELECT,INSERT(organization_id,branch_id,recipient,enabled),UPDATE(enabled,changed_at) ON reminder_preference TO lefyi_app;
CREATE POLICY my_reminders ON fee_reminder TO lefyi_app USING (
 recipient=current_setting('app.principal',true) AND EXISTS (
 SELECT FROM branch_access a JOIN student_profile p ON p.branch_id=a.branch_id
 WHERE a.branch_id=fee_reminder.branch_id AND a.principal=recipient AND a.role='student'
 AND a.revoked_at IS NULL AND p.id=fee_reminder.student_id AND p.linked_principal=recipient AND NOT p.archived)
);
GRANT SELECT(id,branch_id,membership_id,posted_at,read_at),UPDATE(read_at) ON fee_reminder TO lefyi_app;

-- The durable inbox row is the delivery. No external transport or free text.
CREATE FUNCTION post_fee_reminder(scope uuid,term uuid,nonce uuid,expected int)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 caller text:=current_setting('app.principal',true);
 bill public.fixed_membership%ROWTYPE;
 target text;
 prior public.fee_reminder%ROWTYPE;
 due int;
BEGIN
 SELECT m.* INTO bill FROM public.fixed_membership m JOIN public.branch_access a
 ON a.branch_id=m.branch_id AND a.organization_id=m.organization_id
 WHERE m.id=term AND m.branch_id=scope AND a.role='owner' AND a.principal=caller AND a.revoked_at IS NULL
 FOR UPDATE OF m FOR SHARE OF a;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 SELECT * INTO prior FROM public.fee_reminder WHERE sender=caller AND request_key=nonce;
 IF FOUND THEN
   IF prior.membership_id=term AND prior.expected_paise=expected THEN RETURN 'posted'; END IF;
   RETURN 'conflict';
 END IF;
 SELECT p.linked_principal INTO target FROM public.student_profile p
 JOIN public.reminder_preference r ON r.branch_id=p.branch_id AND r.recipient=p.linked_principal
 JOIN public.branch_access a ON a.branch_id=p.branch_id AND a.principal=p.linked_principal
 WHERE p.id=bill.student_id AND p.branch_id=scope AND NOT p.archived
 AND a.revoked_at IS NULL AND a.role='student' AND r.enabled
 FOR SHARE OF p,r,a;
 IF NOT FOUND THEN RETURN 'unavailable'; END IF;
 SELECT bill.price_paise-coalesce(sum(amount),0) INTO due FROM public.hall_cash WHERE membership_id=term;
 IF due<=0 OR due IS DISTINCT FROM expected OR
 EXISTS(SELECT FROM public.hall_transfer WHERE membership_id=term AND decision IS NULL) OR
 EXISTS(SELECT FROM public.sandbox_order WHERE membership_id=term AND state IN ('pending','review'))
 THEN RETURN 'conflict'; END IF;
 INSERT INTO public.fee_reminder(organization_id,branch_id,student_id,membership_id,recipient,sender,request_key,expected_paise,day)
 VALUES(bill.organization_id,scope,bill.student_id,term,target,caller,nonce,expected,(clock_timestamp() AT TIME ZONE bill.zone)::date)
 ON CONFLICT DO NOTHING;
 IF NOT FOUND THEN RETURN 'limited'; END IF;
 RETURN 'posted';
END $$;
REVOKE ALL ON FUNCTION post_fee_reminder(uuid,uuid,uuid,int) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION post_fee_reminder(uuid,uuid,uuid,int) TO lefyi_app;
