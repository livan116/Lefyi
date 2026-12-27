ALTER TABLE fixed_membership ADD UNIQUE(organization_id,branch_id,id,student_id);
ALTER TABLE reservation ADD UNIQUE(organization_id,branch_id,membership_id,id);
CREATE TABLE attendance_session(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 student_id uuid NOT NULL,
 membership_id uuid NOT NULL,
 reservation_id uuid NOT NULL,
 checked_in timestamptz NOT NULL DEFAULT statement_timestamp(),
 scheduled_end timestamptz NOT NULL CHECK(scheduled_end>checked_in),
 checkin_actor text NOT NULL,
 checkin_key uuid NOT NULL,
 checkin_request uuid NOT NULL,
 checked_out timestamptz,
 checkout_actor text,
 checkout_key uuid,
 checkout_request uuid,
 FOREIGN KEY (organization_id,branch_id,membership_id,student_id) REFERENCES fixed_membership(organization_id,branch_id,id,student_id),
 FOREIGN KEY (organization_id,branch_id,membership_id,reservation_id) REFERENCES reservation(organization_id,branch_id,membership_id,id),
 FOREIGN KEY (checkin_actor,organization_id,branch_id) REFERENCES branch_access,
 FOREIGN KEY (checkout_actor,organization_id,branch_id) REFERENCES branch_access,
 UNIQUE (organization_id,branch_id,checkin_actor,checkin_key),
 UNIQUE (organization_id,branch_id,checkout_actor,checkout_key),
 CHECK ((checked_out IS NULL AND checkout_actor IS NULL AND checkout_key IS NULL AND checkout_request IS NULL)
 OR (checked_out IS NOT NULL AND checked_out>=checked_in AND checkout_actor IS NOT NULL AND checkout_key IS NOT NULL AND checkout_request IS NOT NULL))
);
CREATE UNIQUE INDEX single_open_visit ON attendance_session(organization_id,branch_id,student_id) WHERE checked_out IS NULL;
CREATE INDEX student_visit_history ON attendance_session(organization_id,branch_id,student_id,checked_in DESC);
ALTER TABLE attendance_session ENABLE ROW LEVEL SECURITY;
CREATE POLICY read_visit ON attendance_session FOR SELECT TO lefyi_app USING(
 EXISTS(SELECT FROM student_profile p WHERE p.id=attendance_session.student_id AND p.branch_id=attendance_session.branch_id AND p.organization_id=attendance_session.organization_id)
);
CREATE POLICY start_visit ON attendance_session FOR INSERT TO lefyi_app WITH CHECK(
 checkin_actor=current_setting('app.principal',true)
 AND EXISTS(SELECT FROM reservation r WHERE r.id=attendance_session.reservation_id AND r.status='reserved'
 AND r.starts<=checked_in AND checked_in<r.ends AND r.ends=scheduled_end)
 AND EXISTS(SELECT FROM student_profile p WHERE p.id=attendance_session.student_id AND NOT p.archived)
);
CREATE POLICY end_visit ON attendance_session FOR UPDATE TO lefyi_app USING(
 checked_out IS NULL AND EXISTS(SELECT FROM branch_access a WHERE a.branch_id=attendance_session.branch_id AND a.organization_id=attendance_session.organization_id AND a.role IN ('owner','manager','staff'))
) WITH CHECK(checkout_actor=current_setting('app.principal',true) AND checked_out IS NOT NULL);
GRANT SELECT ON attendance_session TO lefyi_app;
GRANT INSERT(organization_id,branch_id,student_id,membership_id,reservation_id,scheduled_end,checkin_actor,checkin_key,checkin_request) ON attendance_session TO lefyi_app;
GRANT UPDATE(checked_out,checkout_actor,checkout_key,checkout_request) ON attendance_session TO lefyi_app;
