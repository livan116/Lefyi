CREATE TABLE fixed_membership (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 organization_id uuid NOT NULL,
 branch_id uuid NOT NULL,
 student_id uuid NOT NULL,
 seat_id uuid NOT NULL,
 seat_label text NOT NULL,
 plan_version text NOT NULL CHECK(plan_version='pilot-week-v1'),
 price_paise integer NOT NULL CHECK(price_paise=0),
 first_day date NOT NULL,
 end_exclusive date NOT NULL CHECK(end_exclusive=first_day+7),
 opens time NOT NULL,
 closes time NOT NULL CHECK(closes<>opens),
 zone text NOT NULL CHECK(zone='Asia/Kolkata'),
 actor text NOT NULL,
 request_key uuid NOT NULL,
 request_id uuid NOT NULL UNIQUE,
 created_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(organization_id,branch_id,student_id) REFERENCES student_profile(organization_id,branch_id,id),
 FOREIGN KEY(organization_id,branch_id,seat_id) REFERENCES seat(organization_id,branch_id,id),
 FOREIGN KEY(actor,organization_id,branch_id) REFERENCES branch_access,
 UNIQUE(organization_id,branch_id,actor,request_key),
 UNIQUE(organization_id,branch_id,seat_id,id),
 EXCLUDE USING gist(student_id WITH =,daterange(first_day,end_exclusive,'[)') WITH &&)
);
CREATE INDEX membership_history ON fixed_membership(organization_id,branch_id,student_id,first_day DESC);
ALTER TABLE fixed_membership ENABLE ROW LEVEL SECURITY;
CREATE POLICY view_fixed ON fixed_membership FOR SELECT TO lefyi_app USING(
 EXISTS (SELECT FROM student_profile p WHERE p.organization_id=fixed_membership.organization_id
 AND p.branch_id=fixed_membership.branch_id AND p.id=fixed_membership.student_id)
);
CREATE POLICY grant_fixed ON fixed_membership FOR INSERT TO lefyi_app WITH CHECK(
 actor=current_setting('app.principal',true)
 AND EXISTS(SELECT FROM branch_access a WHERE a.organization_id=fixed_membership.organization_id
 AND a.branch_id=fixed_membership.branch_id AND a.role='owner')
 AND EXISTS(SELECT FROM student_profile p WHERE p.id=fixed_membership.student_id AND NOT p.archived)
);
GRANT SELECT, INSERT ON fixed_membership TO lefyi_app;

ALTER TABLE reservation ADD COLUMN membership_id uuid,
 ADD CONSTRAINT reservation_membership FOREIGN KEY(organization_id,branch_id,seat_id,membership_id)
 REFERENCES fixed_membership(organization_id,branch_id,seat_id,id),
 ADD CONSTRAINT membership_status CHECK(membership_id IS NULL OR status='reserved');
ALTER TABLE reservation ALTER COLUMN expires_at DROP NOT NULL;
ALTER TABLE reservation ADD CONSTRAINT hold_expiry CHECK(status<>'hold' OR expires_at IS NOT NULL);
CREATE POLICY allocate_fixed ON reservation FOR INSERT TO lefyi_app WITH CHECK(
 actor=current_setting('app.principal',true) AND status='reserved' AND expires_at IS NULL AND membership_id IS NOT NULL
 AND EXISTS(SELECT FROM fixed_membership m JOIN branch_access a ON a.organization_id=m.organization_id AND a.branch_id=m.branch_id
 WHERE m.id=reservation.membership_id AND m.actor=reservation.actor AND a.role='owner')
);
GRANT INSERT(membership_id,status,expires_at) ON reservation TO lefyi_app;
