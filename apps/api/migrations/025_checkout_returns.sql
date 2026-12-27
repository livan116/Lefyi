-- Held captures never entered the ledger. Return them without a cash entry.
ALTER TABLE sandbox_order DROP CONSTRAINT sandbox_order_state_check,
 ADD COLUMN returned_by text,
 ADD COLUMN returned_at timestamptz,
 ADD COLUMN return_request uuid UNIQUE,
 ADD CONSTRAINT sandbox_order_state_check CHECK(state IN ('pending','failed','captured','review','returned')),
 ADD CHECK ((state='returned' AND outcome IS NOT DISTINCT FROM 'captured' AND returned_by IS NOT NULL AND returned_at IS NOT NULL AND return_request IS NOT NULL)
 OR (state<>'returned' AND returned_by IS NULL AND returned_at IS NULL AND return_request IS NULL)),
 ADD FOREIGN KEY(returned_by,organization_id,branch_id) REFERENCES branch_access;

CREATE FUNCTION sandbox_return(scope uuid,profile uuid,invoice uuid,target uuid,trace uuid)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 caller text:=current_setting('app.principal',true);
 item public.sandbox_order%ROWTYPE;
BEGIN
 SELECT o.* INTO item FROM public.sandbox_order o JOIN public.branch_access a
 ON a.organization_id=o.organization_id AND a.branch_id=o.branch_id
 WHERE o.id=target AND o.branch_id=scope AND o.student_id=profile AND o.membership_id=invoice
 AND a.principal=caller AND a.revoked_at IS NULL AND a.role='owner'
 AND o.outcome='captured' AND o.state IN ('review','returned')
 FOR UPDATE OF o FOR SHARE OF a;
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF item.state='review' THEN
   UPDATE public.sandbox_order SET state='returned',returned_by=caller,
     returned_at=clock_timestamp(),return_request=trace WHERE id=target;
 END IF;
 RETURN item.amount;
END $$;
REVOKE ALL ON FUNCTION sandbox_return(uuid,uuid,uuid,uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION sandbox_return(uuid,uuid,uuid,uuid,uuid) TO lefyi_app;
