-- A null seat is a floating entitlement. Existing fixed memberships keep
-- their inventory. Every actual booking uses the same exclusion constraint.
ALTER TABLE fixed_membership ALTER COLUMN seat_id DROP NOT NULL,
 ADD UNIQUE(organization_id,branch_id,id),
 ADD CHECK(seat_id IS NOT NULL OR seat_label='Floating');
ALTER TABLE reservation DROP CONSTRAINT reservation_membership,
 ADD CONSTRAINT reservation_membership FOREIGN KEY(organization_id,branch_id,membership_id)
 REFERENCES fixed_membership(organization_id,branch_id,id);
CREATE UNIQUE INDEX one_booking_per_session ON reservation(membership_id,starts)
 WHERE membership_id IS NOT NULL AND status='reserved';
CREATE FUNCTION enforce_membership_seat() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
 SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF NEW.membership_id IS NOT NULL AND NOT EXISTS (
   SELECT FROM public.fixed_membership m WHERE m.id=NEW.membership_id
    AND (m.seat_id=NEW.seat_id OR m.seat_id IS NULL)
 ) THEN RAISE EXCEPTION 'Seat mismatch' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION enforce_membership_seat() FROM PUBLIC;
CREATE TRIGGER match_seat BEFORE INSERT OR UPDATE ON reservation FOR EACH ROW EXECUTE FUNCTION enforce_membership_seat();
ALTER POLICY allocate_fixed ON reservation WITH CHECK(
 actor=current_setting('app.principal',true) AND status='reserved' AND expires_at IS NULL AND membership_id IS NOT NULL
 AND EXISTS(SELECT FROM fixed_membership m JOIN branch_access a ON a.organization_id=m.organization_id AND a.branch_id=m.branch_id
 WHERE m.id=reservation.membership_id AND m.seat_id=reservation.seat_id AND m.actor=reservation.actor AND a.role='owner')
);

-- Preserve the seat actually used in private attendance history.
ALTER TABLE attendance_session ADD COLUMN seat_used text;
UPDATE attendance_session v SET seat_used=s.label FROM reservation r JOIN seat s ON s.id=r.seat_id WHERE r.id=v.reservation_id;
ALTER TABLE attendance_session ALTER COLUMN seat_used SET NOT NULL;
CREATE FUNCTION snapshot_seat() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 SELECT s.label INTO NEW.seat_used FROM public.reservation r JOIN public.seat s ON s.id=r.seat_id WHERE r.id=NEW.reservation_id;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION snapshot_seat() FROM PUBLIC;
CREATE TRIGGER attendance_seat BEFORE INSERT ON attendance_session FOR EACH ROW EXECUTE FUNCTION snapshot_seat();

CREATE FUNCTION floating_session(scope uuid, member uuid, service_day date, chosen uuid, nonce uuid)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE
 caller text:=current_setting('app.principal',true);
 m public.fixed_membership%ROWTYPE;
 slot_start timestamptz;
 slot_end timestamptz;
 booked text;
 options jsonb;
 prior public.reservation%ROWTYPE;
BEGIN
 SELECT f.* INTO m FROM public.fixed_membership f
 JOIN public.student_profile p ON p.id=f.student_id
 JOIN public.branch_access a ON a.branch_id=f.branch_id AND a.organization_id=f.organization_id
 WHERE f.id=member AND f.branch_id=scope AND f.seat_id IS NULL AND NOT p.archived
 AND a.principal=caller AND a.revoked_at IS NULL
 AND (a.role IN ('owner','manager','staff') OR (a.role='student' AND p.linked_principal=caller))
 FOR SHARE OF a;
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF service_day<m.first_day OR service_day>=m.end_exclusive THEN RETURN '{"error":"date"}'; END IF;
 slot_start:=(service_day+m.opens) AT TIME ZONE m.zone;
 slot_end:=(service_day+(m.closes<m.opens)::int+m.closes) AT TIME ZONE m.zone;
 IF chosen IS NOT NULL THEN
   IF nonce IS NULL THEN RETURN NULL; END IF;
   SELECT * INTO prior FROM public.reservation WHERE branch_id=scope AND actor=caller AND request_key=nonce;
   IF FOUND THEN
     IF prior.membership_id IS DISTINCT FROM member OR prior.seat_id<>chosen OR prior.starts<>slot_start THEN
       RETURN '{"error":"taken"}';
     END IF;
   ELSE
     IF slot_end<=clock_timestamp() THEN RETURN '{"error":"date"}'; END IF;
     PERFORM 1 FROM public.seat WHERE id=chosen AND branch_id=scope;
     IF NOT FOUND THEN RETURN NULL; END IF;
     UPDATE public.reservation SET status='expired',updated_at=now()
       WHERE seat_id=chosen AND status='hold' AND expires_at<=clock_timestamp();
     INSERT INTO public.reservation(organization_id,branch_id,seat_id,actor,request_key,starts,ends,status,expires_at,membership_id)
       VALUES(m.organization_id,scope,chosen,caller,nonce,slot_start,slot_end,'reserved',NULL,member)
       ON CONFLICT DO NOTHING;
     IF NOT FOUND THEN RETURN '{"error":"taken"}'; END IF;
   END IF;
 END IF;
 SELECT s.label INTO booked FROM public.reservation r JOIN public.seat s ON s.id=r.seat_id
 WHERE r.membership_id=member AND r.starts=slot_start AND r.status='reserved';
 IF booked IS NULL AND slot_end>clock_timestamp() THEN
   SELECT jsonb_agg(row_to_json(t) ORDER BY t.label) INTO options FROM
     (SELECT s.id,s.label FROM public.seat s WHERE s.branch_id=scope AND NOT EXISTS(
       SELECT FROM public.reservation r WHERE r.seat_id=s.id AND r.status IN ('reserved','hold','blocked')
       AND (r.status<>'hold' OR r.expires_at>clock_timestamp())
       AND tstzrange(r.starts,r.ends,'[)') && tstzrange(slot_start,slot_end,'[)')
     ) ORDER BY s.label LIMIT 100) t;
 END IF;
 RETURN jsonb_build_object('booked',booked,'items',coalesce(options,'[]'::jsonb));
END $$;
REVOKE ALL ON FUNCTION floating_session(uuid,uuid,date,uuid,uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION floating_session(uuid,uuid,date,uuid,uuid) TO lefyi_app;
