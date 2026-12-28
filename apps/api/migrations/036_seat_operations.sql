ALTER TABLE reservation
 ADD COLUMN maintenance_reason text CHECK(maintenance_reason IN ('repair','cleaning','safety','equipment')),
 ADD COLUMN released_by text,
 ADD COLUMN released_at timestamptz,
 ADD FOREIGN KEY(released_by,organization_id,branch_id) REFERENCES branch_access,
 ADD CHECK(maintenance_reason IS NULL OR (status IN ('blocked','released') AND membership_id IS NULL AND expires_at IS NULL)),
 ADD CHECK(released_at IS NULL OR (released_by IS NOT NULL AND status='released'));
GRANT INSERT(maintenance_reason) ON reservation TO lefyi_app;
CREATE POLICY owner_maintenance ON reservation FOR INSERT TO lefyi_app WITH CHECK(
 status='blocked' AND maintenance_reason IS NOT NULL AND membership_id IS NULL AND starts>now()
 AND actor=current_setting('app.principal',true)
 AND EXISTS(SELECT FROM branch_access a WHERE a.branch_id=reservation.branch_id
 AND a.organization_id=reservation.organization_id AND a.principal=actor AND a.role='owner' AND a.revoked_at IS NULL)
);
CREATE FUNCTION release_capacity(scope uuid,resource uuid,target uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 caller text:=current_setting('app.principal',true);
 item public.reservation%ROWTYPE;
BEGIN
 SELECT r.* INTO item FROM public.reservation r JOIN public.branch_access a
 ON a.branch_id=r.branch_id AND a.organization_id=r.organization_id
 WHERE r.id=target AND r.branch_id=scope AND r.seat_id=resource AND r.membership_id IS NULL
 AND a.principal=caller AND a.revoked_at IS NULL AND
 (a.role='owner' OR (a.role IN ('manager','staff') AND r.actor=caller AND r.maintenance_reason IS NULL))
 FOR UPDATE OF r FOR SHARE OF a;
 IF NOT FOUND THEN RETURN false; END IF;
 IF item.status='released' THEN RETURN item.released_by IS NOT DISTINCT FROM caller; END IF;
 IF item.ends<=clock_timestamp() OR NOT ((item.status='hold' AND item.expires_at>clock_timestamp())
 OR (item.status='blocked' AND item.maintenance_reason IS NOT NULL)) THEN RETURN false; END IF;
 UPDATE public.reservation SET status='released',updated_at=clock_timestamp(),released_by=caller,released_at=clock_timestamp()
 WHERE id=item.id;
 RETURN true;
END $$;
REVOKE ALL ON FUNCTION release_capacity(uuid,uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION release_capacity(uuid,uuid,uuid) TO lefyi_app;
