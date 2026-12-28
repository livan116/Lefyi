CREATE TABLE renewal_request (
 membership_id uuid PRIMARY KEY,
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 student_id uuid NOT NULL,
 requester text NOT NULL,
 requested_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 state text NOT NULL DEFAULT 'pending' CHECK(state IN ('pending','withdrawn','declined','approved')),
 resolved_by text,
 resolved_at timestamptz,
 CHECK ((state='pending')=(resolved_at IS NULL) AND (resolved_by IS NULL)=(resolved_at IS NULL)),
 FOREIGN KEY (organization_id,branch_id,membership_id,student_id)
 REFERENCES fixed_membership(organization_id,branch_id,id,student_id),
 FOREIGN KEY (requester,organization_id,branch_id) REFERENCES branch_access,
 FOREIGN KEY (resolved_by,organization_id,branch_id) REFERENCES branch_access
);
ALTER TABLE renewal_request ENABLE ROW LEVEL SECURITY;
CREATE POLICY read_request ON renewal_request FOR SELECT TO lefyi_app USING (
 EXISTS (SELECT FROM branch_access a JOIN student_profile p ON p.branch_id=a.branch_id
 WHERE a.branch_id=renewal_request.branch_id AND a.principal=current_setting('app.principal',true)
 AND a.revoked_at IS NULL AND p.id=renewal_request.student_id AND NOT p.archived
 AND (a.role='owner' OR (a.role='student' AND requester=a.principal AND p.linked_principal=a.principal)))
);
GRANT SELECT(membership_id,state) ON renewal_request TO lefyi_app;

-- One immutable request identity per source term. The profile lock is shared
-- with admissions so a withdrawal and an approval cannot both succeed.
CREATE FUNCTION change_renewal_request(scope uuid,profile uuid,term uuid,action text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 caller text:=current_setting('app.principal',true);
 bill public.fixed_membership%ROWTYPE;
 prior public.renewal_request%ROWTYPE;
BEGIN
 IF action IS NULL OR action NOT IN ('pending','withdrawn','declined') THEN RETURN 'denied'; END IF;
 PERFORM 1 FROM public.student_profile p JOIN public.branch_access a
 ON a.branch_id=p.branch_id AND a.organization_id=p.organization_id
 WHERE p.id=profile AND p.branch_id=scope AND NOT p.archived AND a.revoked_at IS NULL
 AND a.principal=caller AND ((action='declined' AND a.role='owner')
 OR (action<>'declined' AND a.role='student' AND p.linked_principal=caller))
 FOR UPDATE OF p FOR SHARE OF a;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 SELECT * INTO bill FROM public.fixed_membership WHERE id=term AND branch_id=scope AND student_id=profile FOR UPDATE;
 IF NOT FOUND THEN RETURN 'denied'; END IF;
 SELECT * INTO prior FROM public.renewal_request WHERE membership_id=term;
 IF FOUND THEN
   IF action<>'declined' AND prior.requester<>caller THEN RETURN 'denied'; END IF;
   IF prior.state=action THEN RETURN action; END IF;
   IF prior.state<>'pending' THEN RETURN 'conflict'; END IF;
   UPDATE public.renewal_request SET state=action,resolved_by=caller,resolved_at=clock_timestamp()
   WHERE membership_id=term;
   RETURN action;
 END IF;
 IF action<>'pending' OR bill.end_exclusive NOT BETWEEN (now() AT TIME ZONE bill.zone)::date+1
 AND (now() AT TIME ZONE bill.zone)::date+180
 OR now()>=((bill.end_exclusive-1+(bill.closes<bill.opens)::int+bill.closes) AT TIME ZONE bill.zone)
 OR EXISTS(SELECT FROM public.fixed_membership m WHERE m.student_id=profile AND m.branch_id=scope AND m.first_day>=bill.end_exclusive)
 OR bill.price_paise<>(SELECT coalesce(sum(amount),0) FROM public.hall_cash WHERE membership_id=term)
 THEN RETURN 'conflict'; END IF;
 INSERT INTO public.renewal_request(membership_id,organization_id,branch_id,student_id,requester)
 VALUES(term,bill.organization_id,scope,profile,caller);
 RETURN action;
END $$;
REVOKE ALL ON FUNCTION change_renewal_request(uuid,uuid,uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION change_renewal_request(uuid,uuid,uuid,text) TO lefyi_app;

CREATE FUNCTION resolve_renewal_request() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
 SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 UPDATE public.renewal_request SET state='approved',resolved_at=clock_timestamp(),resolved_by=NEW.actor
 WHERE membership_id=NEW.renews AND state='pending';
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION resolve_renewal_request() FROM PUBLIC;
CREATE TRIGGER resolve_request AFTER INSERT ON fixed_membership FOR EACH ROW
 WHEN (NEW.renews IS NOT NULL) EXECUTE FUNCTION resolve_renewal_request();
