CREATE TABLE checkin_proof(
 student_id uuid PRIMARY KEY,
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 reservation_id uuid NOT NULL REFERENCES reservation,
 principal text NOT NULL,
 digest text NOT NULL UNIQUE,
 expires_at timestamptz NOT NULL,
 FOREIGN KEY(organization_id,branch_id,student_id) REFERENCES student_profile(organization_id,branch_id,id),
 FOREIGN KEY(principal,organization_id,branch_id) REFERENCES branch_access
);
ALTER TABLE checkin_proof ENABLE ROW LEVEL SECURITY;
CREATE FUNCTION issue_checkin(scope uuid, profile uuid, fingerprint text)
 RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 caller text:=current_setting('app.principal',true);
 slot public.reservation%ROWTYPE;
BEGIN
 SELECT r.* INTO slot FROM public.student_profile p JOIN public.branch_access a ON a.branch_id=p.branch_id AND a.principal=p.linked_principal
 JOIN public.fixed_membership m ON m.student_id=p.id JOIN public.reservation r ON r.membership_id=m.id
 WHERE p.id=profile AND p.branch_id=scope AND p.linked_principal=caller AND NOT p.archived
 AND a.role='student' AND a.revoked_at IS NULL AND r.status='reserved'
 AND r.starts<=clock_timestamp() AND r.ends>clock_timestamp()
 AND NOT EXISTS(SELECT FROM public.attendance_session v WHERE v.student_id=profile AND v.checked_out IS NULL)
 LIMIT 1;
 IF NOT FOUND THEN RETURN false; END IF;
 INSERT INTO public.checkin_proof(student_id,organization_id,branch_id,reservation_id,principal,digest,expires_at)
 VALUES(profile,slot.organization_id,scope,slot.id,caller,fingerprint,clock_timestamp()+interval '60 seconds')
 ON CONFLICT(student_id) DO UPDATE SET reservation_id=excluded.reservation_id,principal=excluded.principal,
 digest=excluded.digest,expires_at=excluded.expires_at;
 RETURN true;
END $$;

CREATE FUNCTION consume_checkin(scope uuid,profile uuid,slot uuid,fingerprint text)
 RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 DELETE FROM public.checkin_proof c USING public.branch_access a,public.student_profile p,public.branch_access learner
 WHERE c.branch_id=scope AND c.student_id=profile AND c.reservation_id=slot
 AND c.digest=fingerprint AND c.expires_at>clock_timestamp()
 AND a.principal=current_setting('app.principal',true) AND a.branch_id=scope AND a.role IN ('owner','manager','staff') AND a.revoked_at IS NULL
 AND p.id=profile AND p.linked_principal=c.principal AND NOT p.archived
 AND learner.branch_id=scope AND learner.principal=c.principal AND learner.role='student' AND learner.revoked_at IS NULL;
 RETURN FOUND;
END $$;
REVOKE ALL ON FUNCTION issue_checkin(uuid,uuid,text),consume_checkin(uuid,uuid,uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION issue_checkin(uuid,uuid,text),consume_checkin(uuid,uuid,uuid,text) TO lefyi_app;
ALTER TABLE attendance_session ADD COLUMN entry_method text NOT NULL DEFAULT 'manual' CHECK(entry_method IN ('manual','qr'));
GRANT INSERT(entry_method) ON attendance_session TO lefyi_app;
